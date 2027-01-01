import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Domain-keyed cookie table: canonical domain (e.g. `.weibo.cn`, `.weibo.com`,
/// `.passport.weibo.com`, `passport.weibo.cn`, `.sina.com.cn`) -> `{cookieName: cookieValue}`.
typedef CookieTable = Map<String, Map<String, String>>;

/// Persistent multi-domain cookie jar & session credential vault.
///
/// Replaces WebView's `CookieManager` as the single source of truth for HTTP sessions:
/// - Keeps `.weibo.cn`, `.weibo.com`, `.passport.weibo.com`, `passport.weibo.cn`, and
///   `.sina.com.cn` cookies cleanly separated and immediately available on cold start without
///   waiting for Chromium to spin up.
/// - Absorbs `Set-Cookie` responses across Weibo domains while blocking visitor / unauthenticated
///   responses from polluting a signed-in session.
/// - Supports cross-domain SSO cookie capture (e.g. `passport.weibo.com` rotating `ALC` with
///   `domain=login.sina.com.cn`, which Chromium silently drops).
/// - Persists client `gsid` credentials and heartbeat timestamps alongside the cookie table.
class CookieVault {
  static const weiboCn = '.weibo.cn';
  static const weiboCom = '.weibo.com';
  static const passportCn = 'passport.weibo.cn';
  static const passportCom = '.passport.weibo.com';
  static const sinaComCn = '.sina.com.cn';
  static const sinaCn = '.sina.cn';

  /// Domains read from native `CookieManager` when importing a WebView login session.
  static const List<(String url, String domain)> webViewDomains = [
    ('https://m.weibo.cn/', weiboCn),
    ('https://weibo.com/', weiboCom),
    ('https://passport.weibo.cn/', passportCn),
    ('https://passport.weibo.com/', passportCom),
    ('https://login.sina.com.cn/', sinaComCn),
  ];

  static bool isWeiboHost(String host) {
    final h = host.toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    return h == 'weibo.cn' ||
        h.endsWith('.weibo.cn') ||
        h == 'weibo.com' ||
        h.endsWith('.weibo.com') ||
        h == 'sina.cn' ||
        h.endsWith('.sina.cn') ||
        h == 'sina.com.cn' ||
        h.endsWith('.sina.com.cn');
  }

  static bool isPassportOrSsoHost(String host) {
    final h = host.toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    return h == 'passport.weibo.com' ||
        h == 'passport.weibo.cn' ||
        h == 'login.sina.com.cn' ||
        h == 'passport.sina.cn';
  }

  /// m.weibo.cn and weibo.com also issue visitor SUB cookies prefixed with `_2AkM`.
  static bool isSignedInSub(String? sub) =>
      sub != null && sub.isNotEmpty && !sub.startsWith('_2AkM');

  static bool headerHasSignedInSub(String? cookieHeader) {
    if (cookieHeader == null || cookieHeader.isEmpty) return false;
    final sub = parseHeader(cookieHeader)['SUB'];
    return isSignedInSub(sub);
  }

  /// Whether an `ALF` cookie value is present and has not passed its Unix epoch expiry.
  static bool isLiveAlf(String? alf, {DateTime? now}) {
    if (alf == null || alf.isEmpty) return false;
    final expiresAt = int.tryParse(alf);
    if (expiresAt == null) return true;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return expiresAt > current;
  }

  static Map<String, String> parseHeader(String header) {
    final result = <String, String>{};
    for (final part in header.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final index = trimmed.indexOf('=');
      if (index <= 0) continue;
      final name = trimmed.substring(0, index).trim();
      final value = trimmed.substring(index + 1).trim();
      if (name.isNotEmpty) result[name] = value;
    }
    return result;
  }

  static String joinHeader(Map<String, String> cookies) =>
      cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  static CookieTable clone(CookieTable source) => {
        for (final entry in source.entries)
          if (entry.value.isNotEmpty) entry.key: Map<String, String>.from(entry.value),
      };

  /// Whether [domain] applies to [host]. Leading-dot domains match the bare domain and any
  /// subdomain; host-only domains match exact host (case-insensitive).
  static bool domainMatches(String domain, String host) {
    final d = domain.trim().toLowerCase();
    final h = host.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    if (d.isEmpty || h.isEmpty) return false;
    if (d.startsWith('.')) {
      final bare = d.substring(1);
      return h == bare || h.endsWith(d);
    }
    return h == d;
  }

  /// Registrable domain for Weibo/Sina hosts (handles `.com.cn`).
  static String registrableDomain(String host) {
    final h = host.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    if (h == 'sina.com.cn' || h.endsWith('.sina.com.cn')) return 'sina.com.cn';
    final parts = h.split('.');
    if (parts.length <= 2) return h;
    return '${parts[parts.length - 2]}.${parts[parts.length - 1]}';
  }

  /// Absorbs HTTP `Set-Cookie` headers into [table] without mutating the input map.
  ///
  /// - When [hadAuthCookie] is false and the response is not from a passport/SSO host, the headers
  ///   are ignored so visitor-fallback requests cannot pollute a signed-in vault.
  /// - Never lets a visitor `_2AkM` SUB overwrite an existing signed-in SUB on that domain.
  /// - When [allowCrossDomain] is true (SSO gateway hops), cross-domain Weibo/Sina `Domain=`
  ///   attributes are honored, and rotated `ALC`/`ALF` tickets are mirrored across both
  ///   `.passport.weibo.com` and `.sina.com.cn` so Chromium's domain restriction cannot silently
  ///   starve future silent logins.
  static ({CookieTable table, bool changed}) absorbSetCookies(
    CookieTable table,
    Uri url,
    List<String> setCookies, {
    required bool hadAuthCookie,
    bool allowCrossDomain = false,
  }) {
    if (setCookies.isEmpty) return (table: table, changed: false);
    final reqHost = url.host.toLowerCase();
    if (!isWeiboHost(reqHost)) return (table: table, changed: false);
    if (!hadAuthCookie && !isPassportOrSsoHost(reqHost)) {
      return (table: table, changed: false);
    }

    final next = clone(table);
    var changed = false;

    void apply(String targetDomain, String name, String value, bool expired) {
      final existingDomain = next[targetDomain];
      final existingVal = existingDomain?[name];
      if (expired) {
        if (existingDomain != null && existingDomain.containsKey(name)) {
          existingDomain.remove(name);
          if (existingDomain.isEmpty) next.remove(targetDomain);
          changed = true;
        }
        return;
      }
      // Never downgrade an existing signed-in SUB to a visitor `_2AkM` SUB.
      if (name == 'SUB' && !isSignedInSub(value) && isSignedInSub(existingVal)) {
        return;
      }
      // Similarly, ignore `MLOGIN=0` while a signed-in SUB is still present on this domain.
      if (name == 'MLOGIN' && value == '0' && isSignedInSub(existingDomain?['SUB'])) {
        return;
      }
      if (existingVal == value) return;
      (next[targetDomain] ??= <String, String>{})[name] = value;
      changed = true;
    }

    for (final raw in setCookies) {
      final parts = raw.split(';');
      if (parts.isEmpty) continue;
      final pair = parts.first.trim();
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final name = pair.substring(0, eq).trim();
      final value = pair.substring(eq + 1).trim();
      if (name.isEmpty) continue;

      String? domainAttr;
      var expired = value.isEmpty || value == 'deleted';
      for (final rawAttr in parts.skip(1)) {
        final attr = rawAttr.trim();
        final lower = attr.toLowerCase();
        if (lower.startsWith('domain=')) {
          final d = attr.substring(7).trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
          if (d.isNotEmpty) domainAttr = '.$d';
        } else if (lower.startsWith('max-age=')) {
          final secs = int.tryParse(attr.substring(8).trim());
          if (secs != null && secs <= 0) expired = true;
        } else if (lower.startsWith('expires=') && lower.contains('1970')) {
          expired = true;
        }
      }

      String targetDomain;
      if (domainAttr != null) {
        if (!isWeiboHost(domainAttr)) continue;
        if (!allowCrossDomain && registrableDomain(domainAttr) != registrableDomain(reqHost)) {
          continue;
        }
        targetDomain = domainAttr;
      } else {
        targetDomain = (reqHost == 'weibo.cn' || reqHost == 'weibo.com') ? '.$reqHost' : reqHost;
      }

      apply(targetDomain, name, value, expired);
      // When a response deletes a cookie without an explicit `Domain=` attribute (e.g.
      // `MLOGIN=deleted; Max-Age=0; path=/` on `m.weibo.cn`), clear matching buckets within the
      // same registrable domain so an older parent-domain copy cannot linger.
      if (expired && domainAttr == null) {
        final reg = registrableDomain(reqHost);
        for (final bucket in next.keys.toList()) {
          if (bucket != targetDomain &&
              registrableDomain(bucket) == reg &&
              domainMatches(bucket, reqHost)) {
            apply(bucket, name, value, true);
          }
        }
      }

      // On SSO gateway hops, `passport.weibo.com/sso/login.php` rotates `ALC` with
      // `domain=login.sina.com.cn` and `ALF` with `domain=.sina.com.cn`. Mirroring both tickets
      // onto `.passport.weibo.com` and `.sina.com.cn` keeps both gateways permanently renewable.
      if (allowCrossDomain && !expired && (name == 'ALC' || name == 'ALF') && isPassportOrSsoHost(reqHost)) {
        if (targetDomain == '.login.sina.com.cn' || targetDomain == sinaComCn || targetDomain == 'login.sina.com.cn') {
          apply(passportCom, name, value, false);
          apply(sinaComCn, name, value, false);
        } else if (targetDomain == passportCom || targetDomain == 'passport.weibo.com') {
          apply(passportCom, name, value, false);
          apply(sinaComCn, name, value, false);
        }
      }
    }

    return (table: changed ? next : table, changed: changed);
  }

  /// Cookies matching [host], ordered from broadest parent domain to most specific host.
  static Map<String, String> cookiesFor(CookieTable table, String host) {
    if (table.isEmpty) return const {};
    final matched = table.keys.where((d) => domainMatches(d, host)).toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    final merged = <String, String>{};
    for (final domain in matched) {
      merged.addAll(table[domain]!);
    }
    return merged;
  }

  static String headerFor(CookieTable table, String host) => joinHeader(cookiesFor(table, host));

  /// Effective auth cookies for `m.weibo.cn` (or another mobile Weibo host): starts with
  /// host-matching cookies and falls back ONLY for `SUB`/`SUBP` from another Weibo domain carrying
  /// a signed-in `SUB` if this host lacks one. Unrelated cookies (e.g. `WBPSESS`) never cross over.
  static Map<String, String> authCookiesFor(CookieTable table, String host) {
    if (table.isEmpty) return const {};
    final merged = Map<String, String>.from(cookiesFor(table, host));
    if (!isSignedInSub(merged['SUB'])) {
      final source = _findSignedInDomain(table, excludingHost: host);
      if (source != null) {
        final sub = source['SUB'];
        final subp = source['SUBP'];
        if (isSignedInSub(sub)) merged['SUB'] = sub!;
        if (subp != null && subp.isNotEmpty) merged['SUBP'] = subp;
      }
    }
    return merged;
  }

  static String authHeaderFor(CookieTable table, String host) => joinHeader(authCookiesFor(table, host));

  /// Effective auth cookies for `weibo.com` / `api.weibo.com`: preserves the target host's own
  /// cookies (such as `.weibo.com`'s `XSRF-TOKEN` and `WBPSESS`) and fills only missing/visitor
  /// `SUB` / `SUBP` / `ALF` from another signed-in Weibo domain.
  static Map<String, String> desktopAuthCookiesFor(CookieTable table, String host) {
    if (table.isEmpty) return const {};
    final merged = Map<String, String>.from(cookiesFor(table, host));
    if (!isSignedInSub(merged['SUB'])) {
      final source = _findSignedInDomain(table, excludingHost: host);
      if (source != null) {
        for (final key in const ['SUB', 'SUBP', 'ALF']) {
          final val = source[key];
          if (val == null || val.isEmpty) continue;
          if (key == 'SUB' && !isSignedInSub(val)) continue;
          if (key == 'SUB' || !merged.containsKey(key) || merged[key]!.isEmpty) {
            merged[key] = val;
          }
        }
      }
    }
    return merged;
  }

  static String desktopAuthHeaderFor(CookieTable table, String host) =>
      joinHeader(desktopAuthCookiesFor(table, host));

  static Map<String, String>? _findSignedInDomain(CookieTable table, {required String excludingHost}) {
    const preferredOrder = [weiboCn, passportCn, weiboCom, sinaCn, sinaComCn, passportCom];
    for (final domain in preferredOrder) {
      if (domainMatches(domain, excludingHost)) continue;
      final map = table[domain];
      if (map != null && isSignedInSub(map['SUB'])) return map;
    }
    for (final entry in table.entries) {
      if (!isWeiboHost(entry.key) || domainMatches(entry.key, excludingHost)) continue;
      if (isSignedInSub(entry.value['SUB'])) return entry.value;
    }
    return null;
  }

  static String? cookieValue(CookieTable table, String host, String name) => cookiesFor(table, host)[name];

  static bool hasSignedInCookie(CookieTable table, {String host = 'm.weibo.cn'}) =>
      isSignedInSub(authCookiesFor(table, host)['SUB']);

  /// Whether any domain in [table] still holds a ticket that SSO silent login can exchange for
  /// a fresh `.weibo.cn` SUB (`ALF`, signed-in `.weibo.com` SUB, or passport `ALC`/`SRT`).
  static bool hasAutoLoginTicket(CookieTable table, {DateTime? now}) {
    if (isLiveAlf(cookieValue(table, 'm.weibo.cn', 'ALF'), now: now)) return true;
    if (isLiveAlf(cookieValue(table, 'weibo.com', 'ALF'), now: now)) return true;
    if (isSignedInSub(cookieValue(table, 'weibo.com', 'SUB'))) return true;
    for (final host in const ['passport.weibo.com', 'login.sina.com.cn']) {
      final cookies = cookiesFor(table, host);
      if ((cookies['ALC']?.isNotEmpty ?? false) || (cookies['SRT']?.isNotEmpty ?? false)) {
        return true;
      }
    }
    return false;
  }

  /// Merges [incoming] domain cookies on top of [base] without mutating either.
  static CookieTable mergeTables(CookieTable base, CookieTable incoming) {
    final out = clone(base);
    for (final entry in incoming.entries) {
      if (entry.value.isEmpty) continue;
      final dst = out[entry.key] ??= <String, String>{};
      for (final kv in entry.value.entries) {
        if (kv.key == 'SUB' && !isSignedInSub(kv.value) && isSignedInSub(dst['SUB'])) {
          continue;
        }
        dst[kv.key] = kv.value;
      }
    }
    return out;
  }

  /// Produces `(url, Set-Cookie header)` pairs suitable for pushing [table] back into native
  /// WebView `CookieManager`.
  static List<(String url, String setCookie)> toWebViewInstructions(CookieTable table) {
    final instructions = <(String, String)>[];
    for (final entry in table.entries) {
      final rawDomain = entry.key.trim().toLowerCase();
      final cleanHost = rawDomain.replaceFirst(RegExp(r'^\.+'), '');
      if (cleanHost.isEmpty || !isWeiboHost(cleanHost)) continue;
      final url = 'https://$cleanHost/';
      final domainAttr = rawDomain.startsWith('.') ? '; Domain=$rawDomain' : '';
      for (final kv in entry.value.entries) {
        if (kv.key.isEmpty || kv.value.isEmpty) continue;
        instructions.add((url, '${kv.key}=${kv.value}$domainAttr; Path=/; Secure'));
      }
    }
    return instructions;
  }
}

CookieTable _parseCookieTableJson(dynamic raw) {
  final cookies = <String, Map<String, String>>{};
  if (raw is! Map) return cookies;
  for (final entry in raw.entries) {
    final domain = entry.key.toString();
    final val = entry.value;
    if (val is Map) {
      final inner = <String, String>{};
      for (final kv in val.entries) {
        final k = kv.key.toString();
        final v = kv.value?.toString() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) inner[k] = v;
      }
      if (inner.isNotEmpty) cookies[domain] = inner;
    }
  }
  return cookies;
}

Map<String, Map<String, String>> _encodeCookieTableJson(CookieTable table) => {
      for (final entry in table.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };

String? _jsonStr(Map<String, dynamic> json, String key) {
  final v = json[key];
  return v is String && v.isNotEmpty ? v : null;
}

int _jsonInt(Map<String, dynamic> json, String key) => (json[key] as num?)?.toInt() ?? 0;

/// Public, credential-free snapshot of a saved account for account switcher UIs.
class AccountSummary {
  final String uid;
  final String screenName;
  final String avatarUrl;
  final bool active;
  final bool hasClientCredential;
  final bool hasRecoverableTicket;
  final int lastUsedAtMs;

  const AccountSummary({
    required this.uid,
    required this.screenName,
    required this.avatarUrl,
    required this.active,
    required this.hasClientCredential,
    required this.hasRecoverableTicket,
    required this.lastUsedAtMs,
  });

  String get displayName => screenName.isNotEmpty ? screenName : uid;
}

/// Persisted per-account credentials and multi-domain cookie jar inside [VaultData].
class AccountVault {
  final String uid;
  final String? screenName;
  final String? avatarUrl;
  final CookieTable cookies;
  final String? gsid;
  final int gsidAtMs;
  final int savedAtMs;
  final int heartbeatAtMs;
  final int lastUsedAtMs;

  const AccountVault({
    required this.uid,
    this.screenName,
    this.avatarUrl,
    this.cookies = const {},
    this.gsid,
    this.gsidAtMs = 0,
    this.savedAtMs = 0,
    this.heartbeatAtMs = 0,
    this.lastUsedAtMs = 0,
  });

  bool get hasClientCredential => uid.isNotEmpty && (gsid?.isNotEmpty ?? false);

  bool get hasSignedInCookie =>
      CookieVault.isSignedInSub(CookieVault.authCookiesFor(cookies, 'm.weibo.cn')['SUB']);

  bool get hasRecoverableTicket =>
      hasClientCredential || hasSignedInCookie || CookieVault.hasAutoLoginTicket(cookies);

  AccountSummary toSummary({required bool active}) => AccountSummary(
        uid: uid,
        screenName: screenName ?? '',
        avatarUrl: avatarUrl ?? '',
        active: active,
        hasClientCredential: hasClientCredential,
        hasRecoverableTicket: hasRecoverableTicket,
        lastUsedAtMs: lastUsedAtMs,
      );

  AccountVault copyWith({
    String? screenName,
    String? avatarUrl,
    CookieTable? cookies,
    String? gsid,
    bool clearGsid = false,
    int? gsidAtMs,
    int? savedAtMs,
    int? heartbeatAtMs,
    int? lastUsedAtMs,
  }) =>
      AccountVault(
        uid: uid,
        screenName: screenName ?? this.screenName,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        cookies: cookies ?? this.cookies,
        gsid: clearGsid ? null : (gsid ?? this.gsid),
        gsidAtMs: gsidAtMs ?? this.gsidAtMs,
        savedAtMs: savedAtMs ?? this.savedAtMs,
        heartbeatAtMs: heartbeatAtMs ?? this.heartbeatAtMs,
        lastUsedAtMs: lastUsedAtMs ?? this.lastUsedAtMs,
      );

  Map<String, dynamic> toJson() => {
        'uid': uid,
        if (screenName != null && screenName!.isNotEmpty) 'screenName': screenName,
        if (avatarUrl != null && avatarUrl!.isNotEmpty) 'avatarUrl': avatarUrl,
        'cookies': _encodeCookieTableJson(cookies),
        if (gsid != null && gsid!.isNotEmpty) 'gsid': gsid,
        if (gsidAtMs > 0) 'gsidAtMs': gsidAtMs,
        if (savedAtMs > 0) 'savedAtMs': savedAtMs,
        if (heartbeatAtMs > 0) 'heartbeatAtMs': heartbeatAtMs,
        if (lastUsedAtMs > 0) 'lastUsedAtMs': lastUsedAtMs,
      };

  factory AccountVault.fromJson(Map<String, dynamic> json, {String? fallbackUid}) {
    final uid = _jsonStr(json, 'uid') ?? fallbackUid ?? '';
    return AccountVault(
      uid: uid,
      screenName: _jsonStr(json, 'screenName'),
      avatarUrl: _jsonStr(json, 'avatarUrl'),
      cookies: _parseCookieTableJson(json['cookies']),
      gsid: _jsonStr(json, 'gsid'),
      gsidAtMs: _jsonInt(json, 'gsidAtMs'),
      savedAtMs: _jsonInt(json, 'savedAtMs'),
      heartbeatAtMs: _jsonInt(json, 'heartbeatAtMs'),
      lastUsedAtMs: _jsonInt(json, 'lastUsedAtMs'),
    );
  }
}

/// On-disk multi-account snapshot persisted in `app_support/session_vault.json`.
///
/// v2 stores each signed-in Weibo account under [accounts] keyed by `uid`, with [activeUid]
/// pointing to the currently active account and [pendingCookies] holding cookies before a UID is
/// identified (e.g. during first-launch migration from native CookieManager). Older v1 files are
/// migrated transparently on read.
class VaultData {
  final String? activeUid;
  final Map<String, AccountVault> accounts;
  final CookieTable pendingCookies;
  final int pendingSavedAtMs;
  final int pendingHeartbeatAtMs;
  final String? clientAid;
  final String? clientDid;
  final String? clientValidator;

  const VaultData._({
    this.activeUid,
    this.accounts = const {},
    this.pendingCookies = const {},
    this.pendingSavedAtMs = 0,
    this.pendingHeartbeatAtMs = 0,
    this.clientAid,
    this.clientDid,
    this.clientValidator,
  });

  /// Constructs either a multi-account vault directly (when [accounts] or [activeUid] is passed)
  /// or a single-account vault (backward-compatible with v1 call sites and tests).
  factory VaultData({
    String? activeUid,
    Map<String, AccountVault>? accounts,
    CookieTable cookies = const {},
    String? uid,
    String? screenName,
    String? avatarUrl,
    String? gsid,
    int gsidAtMs = 0,
    int savedAtMs = 0,
    int heartbeatAtMs = 0,
    int lastUsedAtMs = 0,
    String? clientAid,
    String? clientDid,
    String? clientValidator,
  }) {
    if (accounts != null) {
      final resolvedActive =
          (activeUid != null && accounts.containsKey(activeUid)) ? activeUid : null;
      return VaultData._(
        activeUid: resolvedActive,
        accounts: Map<String, AccountVault>.unmodifiable(accounts),
        pendingCookies: cookies,
        pendingSavedAtMs: savedAtMs,
        pendingHeartbeatAtMs: heartbeatAtMs,
        clientAid: clientAid,
        clientDid: clientDid,
        clientValidator: clientValidator,
      );
    }
    final resolvedUid = (uid != null && uid.isNotEmpty)
        ? uid
        : (activeUid != null && activeUid.isNotEmpty ? activeUid : null);
    if (resolvedUid != null) {
      final account = AccountVault(
        uid: resolvedUid,
        screenName: screenName,
        avatarUrl: avatarUrl,
        cookies: cookies,
        gsid: gsid,
        gsidAtMs: gsidAtMs,
        savedAtMs: savedAtMs,
        heartbeatAtMs: heartbeatAtMs,
        lastUsedAtMs: lastUsedAtMs > 0 ? lastUsedAtMs : savedAtMs,
      );
      return VaultData._(
        activeUid: resolvedUid,
        accounts: Map<String, AccountVault>.unmodifiable({resolvedUid: account}),
        clientAid: clientAid,
        clientDid: clientDid,
        clientValidator: clientValidator,
      );
    }
    return VaultData._(
      pendingCookies: cookies,
      pendingSavedAtMs: savedAtMs,
      pendingHeartbeatAtMs: heartbeatAtMs,
      clientAid: clientAid,
      clientDid: clientDid,
      clientValidator: clientValidator,
    );
  }

  AccountVault? get activeAccount => activeUid != null ? accounts[activeUid!] : null;

  /// Effective cookie table for the active account, or [pendingCookies] if no account is active.
  CookieTable get cookies => activeAccount?.cookies ?? pendingCookies;

  String? get uid => activeUid;
  String? get gsid => activeAccount?.gsid;
  int get gsidAtMs => activeAccount?.gsidAtMs ?? 0;
  int get savedAtMs => activeAccount?.savedAtMs ?? pendingSavedAtMs;
  int get heartbeatAtMs => activeAccount?.heartbeatAtMs ?? pendingHeartbeatAtMs;

  bool get hasClientCredential => activeAccount?.hasClientCredential ?? false;

  /// Saved accounts ordered with the active account first, then most recently used.
  List<AccountSummary> get summaries {
    final list = [
      for (final account in accounts.values)
        account.toSummary(active: account.uid == activeUid),
    ];
    list.sort((a, b) {
      if (a.active != b.active) return a.active ? -1 : 1;
      final byUsed = b.lastUsedAtMs.compareTo(a.lastUsedAtMs);
      if (byUsed != 0) return byUsed;
      return a.uid.compareTo(b.uid);
    });
    return List<AccountSummary>.unmodifiable(list);
  }

  /// Inserts or updates [account] in [accounts], optionally switching [activeUid] to it.
  VaultData upsertAccount(AccountVault account, {bool activate = false}) {
    if (account.uid.isEmpty) return this;
    final nextAccounts = Map<String, AccountVault>.of(accounts);
    final existing = nextAccounts[account.uid];
    nextAccounts[account.uid] = AccountVault(
      uid: account.uid,
      screenName: (account.screenName?.isNotEmpty ?? false) ? account.screenName : existing?.screenName,
      avatarUrl: (account.avatarUrl?.isNotEmpty ?? false) ? account.avatarUrl : existing?.avatarUrl,
      cookies: account.cookies,
      gsid: account.gsid,
      gsidAtMs: account.gsidAtMs,
      savedAtMs: account.savedAtMs,
      heartbeatAtMs: account.heartbeatAtMs,
      lastUsedAtMs: account.lastUsedAtMs > 0 ? account.lastUsedAtMs : (existing?.lastUsedAtMs ?? 0),
    );
    return VaultData._(
      activeUid: activate ? account.uid : activeUid,
      accounts: Map<String, AccountVault>.unmodifiable(nextAccounts),
      pendingCookies: activate ? const {} : pendingCookies,
      pendingSavedAtMs: activate ? 0 : pendingSavedAtMs,
      pendingHeartbeatAtMs: activate ? 0 : pendingHeartbeatAtMs,
      clientAid: clientAid,
      clientDid: clientDid,
      clientValidator: clientValidator,
    );
  }

  /// Switches [activeUid] to an existing saved account and refreshes its `lastUsedAtMs`.
  VaultData activateAccount(String targetUid, {int? nowMs}) {
    final target = accounts[targetUid];
    if (target == null) return this;
    final stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final nextAccounts = Map<String, AccountVault>.of(accounts)
      ..[targetUid] = target.copyWith(lastUsedAtMs: stamp);
    return VaultData._(
      activeUid: targetUid,
      accounts: Map<String, AccountVault>.unmodifiable(nextAccounts),
      clientAid: clientAid,
      clientDid: clientDid,
      clientValidator: clientValidator,
    );
  }

  /// Updates cached display metadata (`screenName` / `avatarUrl`) for [targetUid] if saved.
  VaultData updateAccountProfile(String targetUid, {String? screenName, String? avatarUrl}) {
    final existing = accounts[targetUid];
    if (existing == null) return this;
    final nextName = (screenName != null && screenName.isNotEmpty) ? screenName : existing.screenName;
    final nextAvatar = (avatarUrl != null && avatarUrl.isNotEmpty) ? avatarUrl : existing.avatarUrl;
    if (nextName == existing.screenName && nextAvatar == existing.avatarUrl) return this;
    final nextAccounts = Map<String, AccountVault>.of(accounts)
      ..[targetUid] = existing.copyWith(screenName: nextName, avatarUrl: nextAvatar);
    return VaultData._(
      activeUid: activeUid,
      accounts: Map<String, AccountVault>.unmodifiable(nextAccounts),
      pendingCookies: pendingCookies,
      pendingSavedAtMs: pendingSavedAtMs,
      pendingHeartbeatAtMs: pendingHeartbeatAtMs,
      clientAid: clientAid,
      clientDid: clientDid,
      clientValidator: clientValidator,
    );
  }

  /// Removes [targetUid] from [accounts]. If it was active, clears [activeUid] (callers decide
  /// whether to switch to another remaining account).
  VaultData removeAccount(String targetUid) {
    if (!accounts.containsKey(targetUid)) return this;
    final nextAccounts = Map<String, AccountVault>.of(accounts)..remove(targetUid);
    final wasActive = activeUid == targetUid;
    return VaultData._(
      activeUid: wasActive ? null : activeUid,
      accounts: Map<String, AccountVault>.unmodifiable(nextAccounts),
      pendingCookies: wasActive ? const {} : pendingCookies,
      pendingSavedAtMs: wasActive ? 0 : pendingSavedAtMs,
      pendingHeartbeatAtMs: wasActive ? 0 : pendingHeartbeatAtMs,
      clientAid: clientAid,
      clientDid: clientDid,
      clientValidator: clientValidator,
    );
  }

  /// Clears active selection and pending cookies while preserving all other saved accounts and
  /// device-level client metadata.
  VaultData deactivateActive() => VaultData._(
        activeUid: null,
        accounts: accounts,
        clientAid: clientAid,
        clientDid: clientDid,
        clientValidator: clientValidator,
      );

  /// Clears every saved account while keeping device-level `clientAid` / `clientDid`.
  VaultData clearAllAccounts() => VaultData._(
        clientAid: clientAid,
        clientDid: clientDid,
      );

  /// Updates the active account (or promotes [pendingCookies] into [uid] when newly identified),
  /// plus optional device-level client metadata.
  VaultData copyWith({
    CookieTable? cookies,
    String? uid,
    bool clearUid = false,
    String? gsid,
    bool clearGsid = false,
    int? gsidAtMs,
    int? savedAtMs,
    int? heartbeatAtMs,
    int? lastUsedAtMs,
    String? screenName,
    String? avatarUrl,
    String? clientAid,
    String? clientDid,
    String? clientValidator,
    bool clearValidator = false,
  }) {
    final nextAid = clientAid ?? this.clientAid;
    final nextDid = clientDid ?? this.clientDid;
    final nextValidator = clearValidator ? null : (clientValidator ?? this.clientValidator);

    final targetUid = clearUid ? null : (uid ?? activeUid);
    if (targetUid == null || targetUid.isEmpty) {
      return VaultData._(
        activeUid: null,
        accounts: accounts,
        pendingCookies: cookies ?? pendingCookies,
        pendingSavedAtMs: savedAtMs ?? pendingSavedAtMs,
        pendingHeartbeatAtMs: heartbeatAtMs ?? pendingHeartbeatAtMs,
        clientAid: nextAid,
        clientDid: nextDid,
        clientValidator: nextValidator,
      );
    }

    final existing = accounts[targetUid];
    final baseCookies = existing?.cookies ?? (activeUid == null ? pendingCookies : const {});
    final baseSavedAt = existing?.savedAtMs ?? pendingSavedAtMs;
    final baseHeartbeatAt = existing?.heartbeatAtMs ?? pendingHeartbeatAtMs;
    final updated = AccountVault(
      uid: targetUid,
      screenName: (screenName?.isNotEmpty ?? false) ? screenName : existing?.screenName,
      avatarUrl: (avatarUrl?.isNotEmpty ?? false) ? avatarUrl : existing?.avatarUrl,
      cookies: cookies ?? baseCookies,
      gsid: clearGsid ? null : (gsid ?? existing?.gsid),
      gsidAtMs: gsidAtMs ?? existing?.gsidAtMs ?? 0,
      savedAtMs: savedAtMs ?? baseSavedAt,
      heartbeatAtMs: heartbeatAtMs ?? baseHeartbeatAt,
      lastUsedAtMs: lastUsedAtMs ?? existing?.lastUsedAtMs ?? savedAtMs ?? baseSavedAt,
    );
    final nextAccounts = Map<String, AccountVault>.of(accounts)..[targetUid] = updated;
    return VaultData._(
      activeUid: targetUid,
      accounts: Map<String, AccountVault>.unmodifiable(nextAccounts),
      clientAid: nextAid,
      clientDid: nextDid,
      clientValidator: nextValidator,
    );
  }

  Map<String, dynamic> toJson() => {
        'v': 2,
        if (activeUid != null && activeUid!.isNotEmpty) 'activeUid': activeUid,
        if (accounts.isNotEmpty)
          'accounts': {
            for (final entry in accounts.entries) entry.key: entry.value.toJson(),
          },
        if (pendingCookies.isNotEmpty) 'pendingCookies': _encodeCookieTableJson(pendingCookies),
        if (pendingSavedAtMs > 0) 'pendingSavedAtMs': pendingSavedAtMs,
        if (pendingHeartbeatAtMs > 0) 'pendingHeartbeatAtMs': pendingHeartbeatAtMs,
        if (clientAid != null && clientAid!.isNotEmpty) 'clientAid': clientAid,
        if (clientDid != null && clientDid!.isNotEmpty) 'clientDid': clientDid,
        if (clientValidator != null && clientValidator!.isNotEmpty) 'clientValidator': clientValidator,
      };

  factory VaultData.fromJson(Map<String, dynamic> json) {
    final clientAid = _jsonStr(json, 'clientAid');
    final clientDid = _jsonStr(json, 'clientDid');
    final clientValidator = _jsonStr(json, 'clientValidator');

    // v2 multi-account schema.
    if (json['v'] == 2 || json['accounts'] is Map) {
      final rawAccounts = json['accounts'];
      final accounts = <String, AccountVault>{};
      if (rawAccounts is Map) {
        for (final entry in rawAccounts.entries) {
          final key = entry.key.toString();
          final value = entry.value;
          if (key.isEmpty || value is! Map) continue;
          final parsed = AccountVault.fromJson(
            Map<String, dynamic>.from(value),
            fallbackUid: key,
          );
          if (parsed.uid.isNotEmpty) accounts[parsed.uid] = parsed;
        }
      }
      final rawActive = _jsonStr(json, 'activeUid');
      final activeUid = (rawActive != null && accounts.containsKey(rawActive)) ? rawActive : null;
      return VaultData._(
        activeUid: activeUid,
        accounts: Map<String, AccountVault>.unmodifiable(accounts),
        pendingCookies: _parseCookieTableJson(json['pendingCookies']),
        pendingSavedAtMs: _jsonInt(json, 'pendingSavedAtMs'),
        pendingHeartbeatAtMs: _jsonInt(json, 'pendingHeartbeatAtMs'),
        clientAid: clientAid,
        clientDid: clientDid,
        clientValidator: clientValidator,
      );
    }

    // Transparent v1 -> v2 migration.
    final cookies = _parseCookieTableJson(json['cookies']);
    final uid = _jsonStr(json, 'uid');
    final gsid = _jsonStr(json, 'gsid');
    final gsidAtMs = _jsonInt(json, 'gsidAtMs');
    final savedAtMs = _jsonInt(json, 'savedAtMs');
    final heartbeatAtMs = _jsonInt(json, 'heartbeatAtMs');
    return VaultData(
      cookies: cookies,
      uid: uid,
      gsid: gsid,
      gsidAtMs: gsidAtMs,
      savedAtMs: savedAtMs,
      heartbeatAtMs: heartbeatAtMs,
      lastUsedAtMs: savedAtMs,
      clientAid: clientAid,
      clientDid: clientDid,
      clientValidator: clientValidator,
    );
  }
}

/// Atomic disk persistence for [VaultData] inside `app_support/session_vault.json`.
class VaultStorage {
  VaultStorage({Future<Directory> Function()? directoryProvider})
      : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;
  File? _file;
  Future<void> _writes = Future<void>.value();

  Future<File?> _resolveFile() async {
    if (_file != null) return _file;
    try {
      final dir = await _directoryProvider();
      await dir.create(recursive: true);
      await _restrict(dir, '700');
      _file = File('${dir.path}/session_vault.json');
      return _file;
    } catch (_) {
      return null;
    }
  }

  Future<VaultData?> load() async {
    final file = await _resolveFile();
    if (file == null) return null;
    try {
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      if (text.trim().isEmpty) return null;
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return VaultData.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  void save(VaultData data) {
    final text = jsonEncode(data.toJson());
    _writes = _writes.then((_) async {
      final file = await _resolveFile();
      if (file == null) return;
      try {
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(file.path);
        await _restrict(file, '600');
      } catch (_) {}
    });
  }

  /// Desktop home directories are usually world-readable; the vault holds the account cookies,
  /// so keep it private like Android's per-app sandbox. Android/OHOS already isolate the directory.
  Future<void> _restrict(FileSystemEntity entity, String mode) async {
    if (!Platform.isLinux && !Platform.isMacOS) return;
    try {
      await Process.run('chmod', [mode, entity.path]);
    } catch (_) {}
  }

  Future<void> flush() => _writes;
}
