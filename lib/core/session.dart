import 'package:flutter/foundation.dart';

import 'api.dart';
import 'failure.dart';
import 'native.dart';
import 'page_cache.dart';
import 'prefs.dart';

enum SessionState { checking, loggedOut, loggedIn, unreachable }

class WeiboConfig {
  final bool login;
  final String? uid;
  final String? st;
  const WeiboConfig({required this.login, this.uid, this.st});
}

/// Owns the cookie jar shared with the login WebView, and the one bit of state every screen cares
/// about: whether the user is signed in.
class Session extends ChangeNotifier {
  Session._();
  static final Session instance = Session._();

  static const loginUrl =
      'https://passport.weibo.com/sso/signin?entry=wapsso&source=wapssowb&url=https%3A%2F%2Fm.weibo.cn%2F';

  /// The login chain is given a normal mobile Chrome UA: Sina's older SSO endpoint refuses the
  /// `; wv` that WebView's own UA carries.
  static const loginUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/126.0.0.0 Mobile Safari/537.36';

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

  void _notifyAccountReset() {
    for (final callback in List<VoidCallback>.of(_onAccountReset)) {
      callback();
    }
  }

  String get userAgent => _userAgent;
  String? get xsrf => cookies['XSRF-TOKEN'];

  String get cookieHeader => cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  /// Whose cached pages to show: the signed-in account, or while the check is still running, the
  /// account that was signed in last time.
  String? get cacheScope => uid ?? (state == SessionState.checking ? Prefs.instance.lastUid : null);

  /// m.weibo.cn only trusts a signed-in SUB on `.weibo.cn`; the visitor system
  /// also sets one there (prefix `_2AkM`), so presence alone is not enough.
  bool get hasSignedInCookie {
    final sub = cookies['SUB'];
    return sub != null && sub.isNotEmpty && !sub.startsWith('_2AkM');
  }

  /// Weibo's auto-login ticket. It outlives the SUB: on 2026-11-28 Weibo deleted only `.weibo.cn`'s
  /// SUB/SUBP and left ALF (and SSOLoginState) behind, which is what passport needs to mint a new
  /// one without a password.
  bool get hasAutoLoginCookie => isLiveAutoLoginCookie(cookies['ALF']);

  /// Whether an `ALF` cookie value is present and has not passed its expiry timestamp.
  /// Weibo stores ALF as a Unix epoch in seconds (typically 30 days ahead).
  static bool isLiveAutoLoginCookie(String? alf, {DateTime? now}) {
    if (alf == null || alf.isEmpty) return false;
    final expiresAt = int.tryParse(alf);
    if (expiresAt == null) return true;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return expiresAt > current;
  }

  /// Holds the UI in [SessionState.checking] (keeping cached pages visible) while silent re-login
  /// is trying to mint a fresh `.weibo.cn` SUB.
  void markChecking() {
    if (state == SessionState.checking) return;
    state = SessionState.checking;
    notifyListeners();
  }

  /// Drops back to [SessionState.loggedOut] when silent re-login could not recover the session.
  void markLoggedOut() {
    if (state == SessionState.loggedOut) return;
    uid = null;
    state = SessionState.loggedOut;
    notifyListeners();
  }

  Future<void> init() async {
    // Do not block startup on WebView's user-agent query (it can take seconds).
    Native.userAgent().then((agent) {
      if (agent != null && agent.isNotEmpty) _userAgent = agent;
    }).catchError((_) {});
    await reloadCookies();
  }

  /// Mirrors exactly what the WebView would send to m.weibo.cn. Cookies on
  /// weibo.com / sina.com.cn / passport hosts are not accepted by m.weibo.cn,
  /// so they must not be mixed in.
  Future<void> reloadCookies() async {
    // The first CookieManager call starts Chromium and can take seconds on a cold start. Reading
    // a timeout as an empty jar would send the next request without SUB and sign the user out.
    final header = await Native.getCookies('https://m.weibo.cn/') ??
        await Native.getCookies('https://m.weibo.cn/', const Duration(seconds: 8));
    if (header == null) return;
    cookies
      ..clear()
      ..addAll(_parseCookieHeader(header));
    _revision++;
    notifyListeners();
  }

  /// Takes in the cookies m.weibo.cn sets on an API response, as the WebView would. Without this
  /// the jar read at startup goes stale: XSRF-TOKEN rotates every 20 minutes, and a write whose
  /// X-XSRF-TOKEN header (the fresh `st`) differs from the cookie is refused.
  void absorbSetCookies(List<String> headers) {
    for (final header in headers) {
      final pair = header.split(';').first.trim();
      final index = pair.indexOf('=');
      if (index <= 0) continue;
      final name = pair.substring(0, index);
      final value = pair.substring(index + 1);
      final attributes = header.toLowerCase();
      final expired = value.isEmpty ||
          value == 'deleted' ||
          RegExp(r';\s*max-age=(-\d+|0)\b').hasMatch(attributes) ||
          attributes.contains('expires=thu, 01-jan-1970');
      if (expired) {
        cookies.remove(name);
      } else {
        cookies[name] = value;
      }
      Native.setCookie(header);
    }
  }

  Map<String, String> _parseCookieHeader(String header) {
    final result = <String, String>{};
    for (final part in header.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final index = trimmed.indexOf('=');
      if (index <= 0) continue;
      result[trimmed.substring(0, index)] = trimmed.substring(index + 1);
    }
    return result;
  }

  Future<SessionState> refresh() async {
    state = SessionState.checking;
    notifyListeners();
    await reloadCookies();

    try {
      final config = await WeiboApi.instance.config();
      if (config.st != null) st = config.st;
      if (config.login && config.uid != null && config.uid!.isNotEmpty) {
        final previousUid = _activeUid;
        uid = config.uid;
        _activeUid = uid;
        state = SessionState.loggedIn;
        Prefs.instance.setLastUid(uid);
        if (previousUid != null && previousUid != uid) {
          _notifyAccountReset();
        }
      } else {
        uid = null;
        state = SessionState.loggedOut;
      }
      unreachableMessage = null;
    } on LoginRequiredException catch (error) {
      uid = null;
      if (error.unparsable && hasSignedInCookie) {
        unreachableMessage = '微博暂时没有正常响应，请稍后重试';
        state = SessionState.unreachable;
      } else {
        state = SessionState.loggedOut;
      }
    } catch (error) {
      uid = null;
      unreachableMessage = Failure.from(error).message;
      state = SessionState.unreachable;
    }
    notifyListeners();
    return state;
  }

  bool _confirmingLogout = false;

  /// One endpoint answering -100 is not taken as the end of the session on its own word: while
  /// signed in, `api/config` has to agree first.
  Future<void> onLoginRequired() async {
    if (state == SessionState.loggedOut || _confirmingLogout) return;
    if (state == SessionState.loggedIn) {
      _confirmingLogout = true;
      try {
        final config = await WeiboApi.instance.config();
        if (config.login) return;
      } on LoginRequiredException catch (error) {
        if (error.unparsable) return;
      } catch (_) {
        return;
      } finally {
        _confirmingLogout = false;
      }
      if (state != SessionState.loggedIn) return;
    }
    state = SessionState.loggedOut;
    uid = null;
    notifyListeners();
  }

  Future<void> logout() async {
    await Native.clearCookies();
    await Prefs.instance.setLastUid(null);
    await PageCache.instance.clear();
    cookies.clear();
    uid = null;
    _activeUid = null;
    st = null;
    state = SessionState.loggedOut;
    _revision++;
    _notifyAccountReset();
    notifyListeners();
  }

  Future<void> setCookieForDebug(String rawCookie) async {
    for (final part in rawCookie.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      await Native.setCookie(trimmed);
    }
    await reloadCookies();
  }
}
