import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'client_login_api.dart';
import 'cookie_vault.dart';
import 'failure.dart';
import 'native.dart';
import 'page_cache.dart';
import 'prefs.dart';
import 'sso_recover.dart';

enum SessionState { checking, loggedOut, loggedIn, unreachable }

/// Result of [Session.switchAccount].
enum AccountSwitchOutcome {
  /// Target account is active and verified signed in.
  switched,

  /// Target account was already active and signed in.
  alreadyActive,

  /// Target account was activated, but its cookies/tickets expired and require interactive login.
  needsReauth,

  /// Target account was activated, but the network could not be reached to verify the session.
  unreachable,

  /// Target UID does not exist in the saved multi-account vault.
  notFound,
}

class WeiboConfig {
  final bool login;
  final String? uid;
  final String? st;
  const WeiboConfig({required this.login, this.uid, this.st});
}

/// Owns the persistent multi-account [CookieVault], optional long-lived client `gsid` credentials,
/// and the single piece of auth state every screen listens to.
///
/// The local vault (`app_support/session_vault.json`) is the single source of truth; WebView's
/// `CookieManager` is only read when importing a WebView/QR login and written when syncing fresh
/// cookies back for in-app WebViews.
class Session extends ChangeNotifier {
  Session._() {
    final client = ClientLoginApi.instance;
    client.readAid = () => _vault.clientAid;
    client.writeAid = (aid) {
      if (aid.isEmpty || aid == _vault.clientAid) return;
      _vault = _vault.copyWith(clientAid: aid);
      _storage.save(_vault);
    };
    client.readOrCreateDid = () {
      final existing = _vault.clientDid;
      if (existing != null && existing.isNotEmpty) return existing;
      final created = _randomHex(32);
      _vault = _vault.copyWith(clientDid: created);
      _storage.save(_vault);
      return created;
    };
    client.readValidator = () => _vault.clientValidator;
    client.writeValidator = (validator) {
      if (validator.isEmpty || validator == _vault.clientValidator) return;
      _vault = _vault.copyWith(clientValidator: validator);
      _storage.save(_vault);
    };
    client.readCurrentUid = () => uid ?? _vault.uid;
  }

  static final Session instance = Session._();

  static const loginUrl =
      'https://passport.weibo.com/sso/signin?entry=wapsso&source=wapssowb&url=https%3A%2F%2Fm.weibo.cn%2F';

  /// The login chain is given a normal mobile Chrome UA: Sina's older SSO endpoint refuses the
  /// `; wv` that WebView's own UA carries.
  static const loginUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/126.0.0.0 Mobile Safari/537.36';

  static const _gsidRefreshIntervalMs = 6 * 60 * 60 * 1000;
  static const _webHeartbeatIntervalMs = 6 * 60 * 60 * 1000;
  static const _clientRefreshCooldownMs = 60 * 1000;
  static const _fatalGsidErrnos = {50113002, -100, 21327, 21315};

  static final _random = Random();

  final VaultStorage _storage = VaultStorage();
  VaultData _vault = VaultData();
  bool _webViewDirty = false;
  Future<bool>? _clientRefreshInFlight;
  int _lastClientRefreshFailMs = 0;
  Future<AccountSwitchOutcome>? _switchInFlight;
  bool _switchingAccount = false;
  final Set<String> _profileSyncing = {};

  /// Effective `m.weibo.cn` auth cookie map, synced from [_vault].
  final Map<String, String> cookies = {};
  String? uid;
  String? st;
  String? _activeUid;
  String _userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  SessionState state = SessionState.checking;
  String? unreachableMessage;

  int _revision = 0;
  int get revision => _revision;

  final List<VoidCallback> _onAccountReset = [];

  /// Registers a callback run when the signed-in account signs out or switches to another uid,
  /// so higher-layer stores drop account-scoped memory without [Session] importing them.
  void registerAccountReset(VoidCallback callback) {
    if (!_onAccountReset.contains(callback)) _onAccountReset.add(callback);
  }

  /// Removes a callback previously registered via [registerAccountReset].
  void unregisterAccountReset(VoidCallback callback) {
    _onAccountReset.remove(callback);
  }

  void _notifyAccountReset() {
    for (final callback in List<VoidCallback>.of(_onAccountReset)) {
      callback();
    }
  }

  String get userAgent => _userAgent;
  String? get xsrf => cookies['XSRF-TOKEN'];

  String get cookieHeader => CookieVault.joinHeader(cookies);

  /// Multi-domain cookie table snapshot (read-only view for SSO recovery / diagnostics).
  CookieTable get vaultCookies => _vault.cookies;

  /// All saved accounts ordered with the active account first, then by most recent use.
  List<AccountSummary> get accounts => _vault.summaries;

  /// Summary for the currently active account, or `null` if no account is active.
  AccountSummary? get activeAccount => _vault.activeAccount?.toSummary(active: true);

  /// Whether more than one Weibo account is currently saved locally.
  bool get hasMultipleAccounts => _vault.accounts.length > 1;

  /// Whether an interactive account switch is currently in progress.
  bool get switchingAccount => _switchingAccount;

  /// Whether [targetUid] is already present in the saved multi-account vault.
  bool hasAccount(String targetUid) =>
      targetUid.isNotEmpty && _vault.accounts.containsKey(targetUid);

  /// Whether a long-lived client `gsid` credential is available for silent 6-hour renewal.
  bool get hasClientCredential => _vault.hasClientCredential;

  /// Effective `weibo.com` Cookie header from the vault, synchronous for image/video headers.
  String get weiboComCookieHeader => CookieVault.desktopAuthHeaderFor(_vault.cookies, 'weibo.com');

  /// Whose cached pages to show: the signed-in account, or while the check is still running, the
  /// account that was signed in last time.
  String? get cacheScope => uid ?? (state == SessionState.checking ? Prefs.instance.lastUid : null);

  /// m.weibo.cn only trusts a signed-in SUB on `.weibo.cn`; the visitor system
  /// also sets one there (prefix `_2AkM`), so presence alone is not enough.
  bool get hasSignedInCookie => CookieVault.isSignedInSub(cookies['SUB']);

  /// Weibo's auto-login ticket (`ALF`), valid until its Unix epoch expiry.
  bool get hasAutoLoginCookie => isLiveAutoLoginCookie(cookies['ALF']);

  /// Whether an `ALF` cookie value is present and has not passed its expiry timestamp.
  /// Weibo stores ALF as a Unix epoch in seconds (typically 30 days ahead).
  static bool isLiveAutoLoginCookie(String? alf, {DateTime? now}) =>
      CookieVault.isLiveAlf(alf, now: now);

  /// Whether the vault or `m.weibo.cn` holds any credential/ticket that can mint a fresh SUB.
  bool get hasAnyRecoverableTicket =>
      hasClientCredential || hasAutoLoginCookie || CookieVault.hasAutoLoginTicket(_vault.cookies);

  /// Holds the UI in [SessionState.checking] (keeping cached pages visible) while silent re-login
  /// is trying to mint a fresh `.weibo.cn` SUB.
  void markChecking() {
    if (state == SessionState.checking) return;
    state = SessionState.checking;
    notifyListeners();
  }

  /// Marks WebView `CookieManager` as out of sync with the active vault so the next in-app WebView
  /// re-injects the active account's cookies (e.g. if an "add account" flow was cancelled).
  void markWebViewDirty() {
    _webViewDirty = true;
  }

  /// Resets in-memory session state without touching disk or native CookieManager (tests only).
  @visibleForTesting
  void resetForTest() {
    _vault = VaultData();
    cookies.clear();
    uid = null;
    _activeUid = null;
    st = null;
    _webViewDirty = false;
    _switchingAccount = false;
    _switchInFlight = null;
    _clientRefreshInFlight = null;
    _lastClientRefreshFailMs = 0;
    _profileSyncing.clear();
    state = SessionState.loggedOut;
    _revision++;
  }

  /// Seeds in-memory vault state for unit tests without touching disk or native channels.
  @visibleForTesting
  void seedVaultForTest(VaultData data, {SessionState? nextState}) {
    _vault = data;
    uid = data.activeUid;
    _activeUid = data.activeUid;
    _syncMobileCookies();
    if (nextState != null) {
      state = nextState;
    } else if (uid != null && hasSignedInCookie) {
      state = SessionState.loggedIn;
    } else {
      state = SessionState.loggedOut;
    }
    notifyListeners();
  }

  /// Drops back to [SessionState.loggedOut] when silent re-login could not recover the session.
  void markLoggedOut() {
    if (state == SessionState.loggedOut) return;
    uid = null;
    state = SessionState.loggedOut;
    notifyListeners();
  }

  void _syncMobileCookies() {
    final effective = CookieVault.authCookiesFor(_vault.cookies, 'm.weibo.cn');
    cookies
      ..clear()
      ..addAll(effective);
    _revision++;
  }

  /// Updates cached nickname and avatar for a saved account so account switcher UIs can render
  /// saved accounts offline immediately.
  void rememberAccountProfile({
    required String uid,
    String? screenName,
    String? avatarUrl,
  }) {
    if (uid.isEmpty || !_vault.accounts.containsKey(uid)) return;
    final next = _vault.updateAccountProfile(
      uid,
      screenName: screenName,
      avatarUrl: avatarUrl,
    );
    if (identical(next, _vault)) return;
    _vault = next;
    _storage.save(_vault);
    notifyListeners();
  }

  void _syncProfileIfMissing(String targetUid) {
    final account = _vault.accounts[targetUid];
    if (account == null) return;
    if ((account.screenName?.isNotEmpty ?? false) && (account.avatarUrl?.isNotEmpty ?? false)) {
      return;
    }
    if (!_profileSyncing.add(targetUid)) return;
    WeiboApi.instance.userProfile(targetUid).then((profile) {
      if (profile == null) return;
      rememberAccountProfile(
        uid: profile.user.id.isNotEmpty ? profile.user.id : targetUid,
        screenName: profile.user.screenName,
        avatarUrl: profile.user.avatarUrl,
      );
    }).catchError((_) {}).whenComplete(() => _profileSyncing.remove(targetUid));
  }

  /// Returns `(Cookie header, XSRF-TOKEN)` for `weibo.com` / `api.weibo.com` directly from the
  /// in-memory vault, generating and remembering a paired `XSRF-TOKEN` when `.weibo.com` has none.
  (String, String) weiboComCookiePair() {
    var header = weiboComCookieHeader;
    final xsrfMatch = RegExp(r'(?:^|;\s*)XSRF-TOKEN=([^;]+)').firstMatch(header)?.group(1);
    if (xsrfMatch != null && xsrfMatch.isNotEmpty) return (header, xsrfMatch);
    final made = List.generate(24, (_) => _random.nextInt(36).toRadixString(36)).join();
    if (header.isNotEmpty) {
      final updated = CookieVault.clone(_vault.cookies);
      (updated[CookieVault.weiboCom] ??= <String, String>{})['XSRF-TOKEN'] = made;
      _vault = _vault.copyWith(cookies: updated);
      _storage.save(_vault);
      header = CookieVault.desktopAuthHeaderFor(_vault.cookies, 'weibo.com');
    } else {
      header = 'XSRF-TOKEN=$made';
    }
    return (header, made);
  }

  Future<void> init() async {
    // Do not block startup on WebView's user-agent query (it can take seconds).
    Native.userAgent().then((agent) {
      if (agent != null && agent.isNotEmpty) _userAgent = agent;
    }).catchError((_) {});

    final loaded = await _storage.load();
    if (loaded != null) {
      _vault = loaded;
      _activeUid = _vault.activeUid;
      _syncMobileCookies();
      // If an older upgrade saved an empty vault while WebView still holds cookies, import once.
      if (_vault.accounts.isEmpty && !hasSignedInCookie && !hasAnyRecoverableTicket) {
        await captureFromWebView();
      } else {
        notifyListeners();
      }
      return;
    }

    // First launch after upgrade from WebView-only CookieManager: migrate all 5 domains once.
    await captureFromWebView();
  }

  Future<CookieTable> _readWebViewCookieTable() async {
    final imported = <String, Map<String, String>>{};
    for (final (url, domain) in CookieVault.webViewDomains) {
      String? header;
      if (domain == CookieVault.weiboCn) {
        // First CookieManager call can start Chromium and take seconds on cold start.
        header = await Native.getCookies(url) ??
            await Native.getCookies(url, const Duration(seconds: 8));
        if (header == null) return const {};
      } else {
        header = await Native.getCookies(url);
      }
      if (header == null || header.isEmpty) continue;
      final parsed = CookieVault.parseHeader(header);
      if (parsed.isNotEmpty) imported[domain] = parsed;
    }
    return imported;
  }

  /// Reads all Weibo/Sina domains from native WebView `CookieManager` and merges them into the
  /// persistent [CookieVault]. Used after interactive WebView / QR login or initial migration.
  Future<void> captureFromWebView() async {
    final imported = await _readWebViewCookieTable();
    if (imported.isEmpty) return;

    final merged = CookieVault.mergeTables(_vault.cookies, imported);
    final now = DateTime.now().millisecondsSinceEpoch;
    _vault = _vault.copyWith(cookies: merged, savedAtMs: now);
    _storage.save(_vault);
    _syncMobileCookies();
    _webViewDirty = false;
    notifyListeners();
  }

  /// Completes a WebView or QR login by reading fresh cookies from native `CookieManager`,
  /// validating them against `m.weibo.cn/api/config`, and committing the account into the
  /// multi-account vault without ever clobbering another saved account.
  ///
  /// When [isolateFromActive] is true (e.g. "add another account"), failure or cancellation leaves
  /// the previously active account completely untouched.
  Future<bool> completeWebViewLogin({bool isolateFromActive = false}) async {
    final imported = await _readWebViewCookieTable();
    if (imported.isEmpty) return false;

    final candidateSub = CookieVault.authCookiesFor(imported, 'm.weibo.cn')['SUB'];
    if (!CookieVault.isSignedInSub(candidateSub)) return false;

    final previousVault = _vault;
    final previousUid = _activeUid;
    final previousState = state;
    final previousSt = st;

    // Isolate candidate cookies while probing `api/config` so Set-Cookie responses cannot touch
    // the previously active account's stored cookie jar.
    _vault = VaultData(
      cookies: CookieVault.clone(imported),
      clientAid: previousVault.clientAid,
      clientDid: previousVault.clientDid,
      clientValidator: previousVault.clientValidator,
    );
    _syncMobileCookies();

    WeiboConfig? cfg;
    try {
      cfg = await WeiboApi.instance.config();
    } catch (_) {
      cfg = null;
    }

    if (cfg == null || !cfg.login || cfg.uid == null || cfg.uid!.isEmpty) {
      _vault = previousVault;
      _activeUid = previousUid;
      st = previousSt;
      state = previousState;
      _syncMobileCookies();
      if (isolateFromActive) _webViewDirty = true;
      return false;
    }

    final resolvedUid = cfg.uid!;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = previousVault.accounts[resolvedUid];
    final finalCookies = existing != null && !isolateFromActive
        ? CookieVault.mergeTables(existing.cookies, _vault.cookies)
        : CookieVault.clone(_vault.cookies);

    _vault = previousVault.upsertAccount(
      AccountVault(
        uid: resolvedUid,
        screenName: existing?.screenName,
        avatarUrl: existing?.avatarUrl,
        cookies: finalCookies,
        gsid: existing?.gsid,
        gsidAtMs: existing?.gsidAtMs ?? 0,
        savedAtMs: now,
        heartbeatAtMs: now,
        lastUsedAtMs: now,
      ),
      activate: true,
    );
    _storage.save(_vault);

    uid = resolvedUid;
    _activeUid = resolvedUid;
    if (cfg.st != null) st = cfg.st;
    state = SessionState.loggedIn;
    unreachableMessage = null;
    _lastClientRefreshFailMs = 0;
    _syncMobileCookies();
    _webViewDirty = false;
    await Prefs.instance.setLastUid(resolvedUid);
    if (previousUid != null && previousUid != resolvedUid) {
      _notifyAccountReset();
    }
    notifyListeners();
    _syncProfileIfMissing(resolvedUid);
    return true;
  }

  /// Pushes the active account's domain cookies into native WebView `CookieManager` so in-app
  /// `WebPage` and captcha dialogs share the exact signed-in session.
  Future<void> injectIntoWebView({bool clearAuthFirst = false}) async {
    if (clearAuthFirst) {
      await Native.clearAuthCookies();
    }
    final instructions = CookieVault.toWebViewInstructions(_vault.cookies);
    if (instructions.isEmpty) {
      _webViewDirty = false;
      return;
    }
    for (final (url, setCookie) in instructions) {
      await Native.setCookie(setCookie, url: url);
    }
    _webViewDirty = false;
  }

  /// Ensures WebView has received the latest vault cookies before an in-app WebView opens.
  Future<void> ensureWebViewSynced() async {
    if (!_webViewDirty) return;
    await injectIntoWebView(clearAuthFirst: true);
  }

  /// Replaces the active account's cookie table (e.g. after HTTP SSO recovery) and persists it.
  Future<void> applyRecoveredCookies(CookieTable nextTable, {bool syncWebView = true}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _vault = _vault.copyWith(cookies: CookieVault.clone(nextTable), savedAtMs: now);
    _storage.save(_vault);
    _syncMobileCookies();
    _webViewDirty = true;
    notifyListeners();
    if (syncWebView) injectIntoWebView().ignore();
  }

  /// Legacy compatibility helper: imports cookies from WebView `CookieManager` into the vault.
  Future<void> reloadCookies() => captureFromWebView();

  /// Absorbs `Set-Cookie` headers from a Weibo HTTP response into the persistent vault.
  ///
  /// Visitor / unauthenticated responses ([hadAuthCookie] == false on non-passport hosts) are
  /// ignored so they never pollute or clear a signed-in session.
  void absorbSetCookies(
    List<String> headers, {
    Uri? url,
    bool hadAuthCookie = true,
    bool allowCrossDomain = false,
  }) {
    if (headers.isEmpty) return;
    final targetUri = url ?? Uri.parse('https://m.weibo.cn/');
    final result = CookieVault.absorbSetCookies(
      _vault.cookies,
      targetUri,
      headers,
      hadAuthCookie: hadAuthCookie,
      allowCrossDomain: allowCrossDomain,
    );
    if (!result.changed) return;
    _vault = _vault.copyWith(
      cookies: result.table,
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _storage.save(_vault);
    _syncMobileCookies();
    _webViewDirty = true;
  }

  /// Persists a completed Android client login (`gsid` + 4-domain cookie table), validates it
  /// against `m.weibo.cn/api/config`, and activates the account while keeping any previously
  /// saved accounts intact in the multi-account vault.
  Future<void> finishClientLogin(ClientLoginResult initial) async {
    if (initial.uid.isEmpty || initial.gsid.isEmpty) {
      throw ApiException('登录失败：缺少客户端会话凭证');
    }
    var effectiveGsid = initial.gsid;
    var effectiveCookies = CookieVault.clone(initial.cookies);
    if (effectiveCookies.isEmpty && initial.cookie.isNotEmpty) {
      effectiveCookies[CookieVault.weiboCn] = CookieVault.parseHeader(initial.cookie);
    }

    // Temporarily isolate the new account's cookies while verifying against `api/config`.
    final previousVault = _vault;
    final previousUid = _activeUid;
    _vault = VaultData(
      cookies: effectiveCookies,
      clientAid: previousVault.clientAid,
      clientDid: previousVault.clientDid,
      clientValidator: previousVault.clientValidator,
    );
    _syncMobileCookies();

    WeiboConfig? cfg;
    try {
      cfg = await WeiboApi.instance.config();
    } catch (_) {
      cfg = null;
    }

    // If full cookie header wasn't accepted, try refreshing once via gsid.
    if (cfg == null || !cfg.login) {
      try {
        final refreshed = await ClientLoginApi.instance.refresh(initial.uid, effectiveGsid);
        if (refreshed.cookies.isNotEmpty) {
          effectiveCookies = CookieVault.clone(refreshed.cookies);
          if (refreshed.gsid.isNotEmpty) effectiveGsid = refreshed.gsid;
          _vault = VaultData(
            cookies: effectiveCookies,
            clientAid: previousVault.clientAid,
            clientDid: previousVault.clientDid,
            clientValidator: previousVault.clientValidator,
          );
          _syncMobileCookies();
          cfg = await WeiboApi.instance.config();
        }
      } catch (_) {}
    }

    if (cfg == null || !cfg.login) {
      _vault = previousVault;
      _syncMobileCookies();
      throw ApiException('登录成功，但会话验证未通过，请重试或换用扫码登录');
    }

    final resolvedUid = (cfg.uid != null && cfg.uid!.isNotEmpty) ? cfg.uid! : initial.uid;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = previousVault.accounts[resolvedUid];
    final verifiedCookies = CookieVault.clone(_vault.cookies);

    _vault = previousVault.upsertAccount(
      AccountVault(
        uid: resolvedUid,
        screenName: existing?.screenName,
        avatarUrl: existing?.avatarUrl,
        cookies: verifiedCookies,
        gsid: effectiveGsid,
        gsidAtMs: now,
        savedAtMs: now,
        heartbeatAtMs: existing?.heartbeatAtMs ?? 0,
        lastUsedAtMs: now,
      ),
      activate: true,
    );
    _storage.save(_vault);

    uid = resolvedUid;
    _activeUid = resolvedUid;
    if (cfg.st != null) st = cfg.st;
    state = SessionState.loggedIn;
    unreachableMessage = null;
    _lastClientRefreshFailMs = 0;
    _syncMobileCookies();
    _webViewDirty = true;
    await Prefs.instance.setLastUid(resolvedUid);
    final switched = previousUid != null && previousUid != resolvedUid;
    if (switched) {
      _notifyAccountReset();
    }
    notifyListeners();
    injectIntoWebView(clearAuthFirst: switched).ignore();
    _syncProfileIfMissing(resolvedUid);
  }

  /// Switches the active session to another saved account identified by [targetUid].
  ///
  /// Serialized across concurrent callers. Clears per-account in-memory stores, re-syncs WebView
  /// cookies, proactively refreshes stale `gsid` / pure-Dart SSO tickets if needed, and notifies
  /// all listeners.
  Future<AccountSwitchOutcome> switchAccount(String targetUid) {
    final inFlight = _switchInFlight;
    if (inFlight != null) return inFlight;
    final future = _doSwitchAccount(targetUid);
    _switchInFlight = future;
    future.whenComplete(() {
      if (identical(_switchInFlight, future)) _switchInFlight = null;
    });
    return future;
  }

  Future<AccountSwitchOutcome> _doSwitchAccount(String targetUid) async {
    if (targetUid.isEmpty || !_vault.accounts.containsKey(targetUid)) {
      return AccountSwitchOutcome.notFound;
    }
    if (targetUid == uid && state == SessionState.loggedIn) {
      return AccountSwitchOutcome.alreadyActive;
    }

    _switchingAccount = true;
    final previousUid = _activeUid;
    final now = DateTime.now().millisecondsSinceEpoch;
    _vault = _vault.activateAccount(targetUid, nowMs: now);
    _storage.save(_vault);

    _clientRefreshInFlight = null;
    _lastClientRefreshFailMs = 0;
    st = null;
    uid = targetUid;
    _activeUid = targetUid;
    unreachableMessage = null;
    state = SessionState.checking;
    _syncMobileCookies();
    _webViewDirty = true;

    try {
      await Prefs.instance.setLastUid(targetUid);
    } catch (_) {}

    if (previousUid != targetUid) {
      _notifyAccountReset();
    }
    notifyListeners();

    try {
      // Replace WebView cookies immediately so in-app WebViews never carry the previous account.
      await injectIntoWebView(clearAuthFirst: true);

      // Proactively refresh stale client `gsid` before probing `api/config`.
      await maintainIfDue(beforeRefresh: true);
      var nextState = await refresh();

      // If cookies expired while the account was dormant, attempt pure-Dart recovery (gsid or
      // HTTP SSO) before reporting `needsReauth`.
      if (nextState == SessionState.loggedOut && hasAnyRecoverableTicket) {
        var recovered = false;
        if (hasClientCredential) {
          recovered = await refreshClientSession(force: true);
        }
        if (!recovered && CookieVault.hasAutoLoginTicket(_vault.cookies)) {
          final sso = await SsoRecover.run(_vault.cookies, userAgent: userAgent);
          if (sso.gotFreshSub) {
            await applyRecoveredCookies(sso.vault, syncWebView: true);
            recovered = true;
          }
        }
        if (recovered) {
          nextState = await refresh();
        }
      }

      if (nextState == SessionState.loggedIn) {
        maintainIfDue(beforeRefresh: false).ignore();
        _syncProfileIfMissing(targetUid);
        return AccountSwitchOutcome.switched;
      }
      if (nextState == SessionState.unreachable) {
        return AccountSwitchOutcome.unreachable;
      }
      return AccountSwitchOutcome.needsReauth;
    } finally {
      _switchingAccount = false;
      notifyListeners();
    }
  }

  /// Removes [targetUid] from the saved accounts and deletes its per-account [PageCache] scope.
  ///
  /// - If [targetUid] is not currently active, removes it silently without disturbing the active
  ///   session and returns `null`.
  /// - If [targetUid] is active and [switchToNext] is true with another saved account remaining,
  ///   switches to the most recently used remaining account and returns its [AccountSwitchOutcome].
  /// - Otherwise clears the active session and transitions to [SessionState.loggedOut].
  Future<AccountSwitchOutcome?> removeAccount(
    String targetUid, {
    bool switchToNext = true,
  }) async {
    if (targetUid.isEmpty || !_vault.accounts.containsKey(targetUid)) return null;
    final wasActive = targetUid == _vault.activeUid || targetUid == uid;

    _vault = _vault.removeAccount(targetUid);
    _storage.save(_vault);
    await PageCache.instance.clearScope(targetUid);

    if (!wasActive) {
      notifyListeners();
      return null;
    }

    if (switchToNext && _vault.accounts.isNotEmpty) {
      final remaining = _vault.summaries;
      if (remaining.isNotEmpty) {
        return switchAccount(remaining.first.uid);
      }
    }

    await _clearActiveSessionState();
    return null;
  }

  Future<void> _clearActiveSessionState() async {
    try {
      await Native.clearCookies();
    } catch (_) {}
    try {
      await Prefs.instance.setLastUid(null);
    } catch (_) {}
    cookies.clear();
    uid = null;
    _activeUid = null;
    st = null;
    _webViewDirty = false;
    _clientRefreshInFlight = null;
    _lastClientRefreshFailMs = 0;
    state = SessionState.loggedOut;
    _revision++;
    _notifyAccountReset();
    notifyListeners();
  }

  /// Exchanges the saved `gsid` for a brand-new 4-domain cookie table. Serialized across callers.
  Future<bool> refreshClientSession({bool force = false}) {
    final inFlight = _clientRefreshInFlight;
    if (inFlight != null) return inFlight;
    final future = _doRefreshClientSession(force: force);
    _clientRefreshInFlight = future;
    future.whenComplete(() {
      if (identical(_clientRefreshInFlight, future)) _clientRefreshInFlight = null;
    });
    return future;
  }

  Future<bool> _doRefreshClientSession({required bool force}) async {
    final gsid = _vault.gsid;
    final targetUid = _vault.uid ?? uid;
    if (gsid == null || gsid.isEmpty || targetUid == null || targetUid.isEmpty) return false;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _vault.gsidAtMs < _gsidRefreshIntervalMs && hasSignedInCookie) {
      return true;
    }
    if (!force && now - _lastClientRefreshFailMs < _clientRefreshCooldownMs) {
      return false;
    }

    try {
      final result = await ClientLoginApi.instance.refresh(targetUid, gsid);
      // Guard against account switching while the network request was in flight.
      if (_vault.activeUid != targetUid && uid != targetUid) return false;
      if (result.cookies.isEmpty && result.cookie.isEmpty) {
        _lastClientRefreshFailMs = DateTime.now().millisecondsSinceEpoch;
        return false;
      }
      final nextCookies = result.cookies.isNotEmpty
          ? CookieVault.clone(result.cookies)
          : {CookieVault.weiboCn: CookieVault.parseHeader(result.cookie)};
      final refreshedNow = DateTime.now().millisecondsSinceEpoch;
      _lastClientRefreshFailMs = 0;
      _vault = _vault.copyWith(
        uid: result.uid.isNotEmpty ? result.uid : targetUid,
        gsid: result.gsid.isNotEmpty ? result.gsid : gsid,
        gsidAtMs: refreshedNow,
        savedAtMs: refreshedNow,
        cookies: nextCookies,
      );
      _storage.save(_vault);
      st = null;
      _syncMobileCookies();
      _webViewDirty = true;
      notifyListeners();
      injectIntoWebView().ignore();
      return true;
    } on ApiException catch (error) {
      if (_vault.activeUid != targetUid && uid != targetUid) return false;
      _lastClientRefreshFailMs = DateTime.now().millisecondsSinceEpoch;
      if (error.code != null && _fatalGsidErrnos.contains(error.code)) {
        _vault = _vault.copyWith(clearGsid: true, gsidAtMs: 0);
        _storage.save(_vault);
      }
      return false;
    } catch (_) {
      _lastClientRefreshFailMs = DateTime.now().millisecondsSinceEpoch;
      return false;
    }
  }

  /// Periodic background maintenance called at startup and on foreground resume:
  /// - Client sessions (`gsid`): silently rotates all 4 domain cookies every 6 hours.
  /// - Web/QR sessions: visits `m.weibo.cn` (+ `weibo.com`) every 6 hours to absorb rolling cookies.
  Future<void> maintainIfDue({required bool beforeRefresh}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (hasClientCredential) {
      final stale = !hasSignedInCookie || (now - _vault.gsidAtMs >= _gsidRefreshIntervalMs);
      if (stale) {
        await refreshClientSession(force: !hasSignedInCookie);
      }
      return;
    }
    if (beforeRefresh || state != SessionState.loggedIn || !hasSignedInCookie) return;
    if (now - _vault.heartbeatAtMs < _webHeartbeatIntervalMs) return;

    final targetUid = _vault.activeUid;
    final res = await SsoRecover.webHeartbeat(_vault.cookies, userAgent: userAgent);
    if (_vault.activeUid != targetUid) return;
    final doneAt = DateTime.now().millisecondsSinceEpoch;
    _vault = _vault.copyWith(
      cookies: res.changed ? res.vault : _vault.cookies,
      savedAtMs: res.changed ? doneAt : _vault.savedAtMs,
      heartbeatAtMs: doneAt,
    );
    _storage.save(_vault);
    if (res.changed) {
      _syncMobileCookies();
      _webViewDirty = true;
      notifyListeners();
    }
  }

  Future<SessionState> refresh() async {
    state = SessionState.checking;
    notifyListeners();

    final expectedActive = _vault.activeUid;
    try {
      final config = await WeiboApi.instance.config();
      if (_vault.activeUid != expectedActive) return state;
      if (config.st != null) st = config.st;
      if (config.login && config.uid != null && config.uid!.isNotEmpty) {
        final previousUid = _activeUid;
        final resolvedUid = config.uid!;
        uid = resolvedUid;
        _activeUid = resolvedUid;
        state = SessionState.loggedIn;
        Prefs.instance.setLastUid(resolvedUid);
        final now = DateTime.now().millisecondsSinceEpoch;
        if (_vault.uid != resolvedUid || !_vault.accounts.containsKey(resolvedUid)) {
          _vault = _vault.copyWith(uid: resolvedUid, savedAtMs: now, lastUsedAtMs: now);
          _storage.save(_vault);
        }
        if (previousUid != null && previousUid != resolvedUid) {
          _notifyAccountReset();
        }
        _syncProfileIfMissing(resolvedUid);
      } else {
        uid = null;
        state = SessionState.loggedOut;
      }
      unreachableMessage = null;
    } on LoginRequiredException catch (error) {
      if (_vault.activeUid != expectedActive) return state;
      uid = null;
      if (error.unparsable && hasSignedInCookie) {
        unreachableMessage = '微博暂时没有正常响应，请稍后重试';
        state = SessionState.unreachable;
      } else {
        state = SessionState.loggedOut;
      }
    } catch (error) {
      if (_vault.activeUid != expectedActive) return state;
      uid = null;
      unreachableMessage = Failure.from(error).message;
      state = SessionState.unreachable;
    }
    notifyListeners();
    return state;
  }

  bool _confirmingLogout = false;

  /// One endpoint answering -100 is not taken as the end of the session on its own word: while
  /// signed in, `api/config` has to agree first — and client sessions try a `gsid` refresh before
  /// dropping to logged-out.
  Future<void> onLoginRequired() async {
    if (state == SessionState.loggedOut || _confirmingLogout || _switchingAccount) return;
    if (state == SessionState.loggedIn) {
      _confirmingLogout = true;
      final expectedUid = uid;
      try {
        final config = await WeiboApi.instance.config();
        if (uid != expectedUid) return;
        if (config.login) return;
        if (hasClientCredential && await refreshClientSession(force: true)) {
          final recheck = await WeiboApi.instance.config();
          if (uid != expectedUid) return;
          if (recheck.login) {
            if (recheck.st != null) st = recheck.st;
            return;
          }
        }
      } on LoginRequiredException catch (error) {
        if (error.unparsable) return;
      } catch (_) {
        return;
      } finally {
        _confirmingLogout = false;
      }
      if (state != SessionState.loggedIn || uid != expectedUid) return;
    }
    state = SessionState.loggedOut;
    uid = null;
    notifyListeners();
  }

  /// Signs out the active account (removing it from the vault) — or every saved account when
  /// [allAccounts] is true.
  Future<void> logout({bool allAccounts = false}) async {
    if (allAccounts) {
      await PageCache.instance.clear();
      _vault = _vault.clearAllAccounts();
      _storage.save(_vault);
      await _clearActiveSessionState();
      return;
    }

    final currentUid = uid ?? _vault.activeUid;
    if (currentUid != null && _vault.accounts.containsKey(currentUid)) {
      await removeAccount(currentUid, switchToNext: false);
      return;
    }

    // No identified account in vault (e.g. pending cookies only): clear active session & cache.
    await PageCache.instance.clear();
    _vault = _vault.deactivateActive();
    _storage.save(_vault);
    await _clearActiveSessionState();
  }

  Future<void> setCookieForDebug(String rawCookie) async {
    final parsed = CookieVault.parseHeader(rawCookie);
    if (parsed.isNotEmpty) {
      final merged = CookieVault.mergeTables(_vault.cookies, {CookieVault.weiboCn: parsed});
      _vault = _vault.copyWith(cookies: merged, savedAtMs: DateTime.now().millisecondsSinceEpoch);
      _storage.save(_vault);
      _syncMobileCookies();
      notifyListeners();
    }
    for (final part in rawCookie.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      await Native.setCookie(trimmed);
    }
  }

  static String _randomHex(int length) {
    final rng = Random.secure();
    const chars = '0123456789abcdef';
    return List.generate(length, (_) => chars[rng.nextInt(16)]).join();
  }
}
