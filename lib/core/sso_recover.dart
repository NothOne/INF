import 'package:dio/dio.dart';

import 'cookie_vault.dart';

/// Resolves the next SSO crossdomain hop when a `*/crossdomain` step answers 403 or fails to load.
///
/// Each hop carries its own ticket for the next domain in `cdurl`, and a healthy hop only 302s
/// there with `&url=`; forwarding manually lets the `.weibo.cn` hop still run.
String? nextCrossdomainUrl(String? failedUrl) {
  final uri = Uri.tryParse(failedUrl ?? '');
  if (uri == null || !uri.path.endsWith('/crossdomain')) return null;
  final next = uri.queryParameters['cdurl'];
  if (next == null || next.isEmpty) return null;
  final target = uri.queryParameters['url'];
  final sep = next.contains('?') ? '&' : '?';
  final resolved = target == null ? next : '$next${sep}url=${Uri.encodeQueryComponent(target)}';
  return Uri.tryParse(resolved)?.scheme == 'https' ? resolved : null;
}

/// Whether `passport.weibo.com` holds an auto-login ticket (`ALC` or `SRT`) that its SSO gateway
/// can exchange for a fresh `.weibo.cn` SUB even if `.weibo.cn`'s `ALF` has already expired.
bool hasPassportAutoLoginCookie(String cookie) =>
    RegExp(r'(?:^|;\s*)(?:ALC|SRT)=[^;\s]+').hasMatch(cookie);

/// Whether an SSO gateway attempt has already definitively failed — either it returned `retcode=6102`
/// (no auto-login ticket on that host) or fell back to an interactive sign-in page.
bool isSilentLoginRejectedUrl(String? rawUrl) {
  final uri = Uri.tryParse(rawUrl ?? '');
  if (uri == null) return false;
  if (uri.queryParameters['retcode'] == '6102') return true;
  if (uri.host == 'passport.weibo.com' && uri.path == '/sso/signin') return true;
  if (uri.host == 'login.sina.com.cn' && uri.path == '/signup/signin.php') return true;
  return false;
}

/// Extracts the next redirect target from a single HTTP SSO hop:
/// 1. 3xx `Location` header
/// 2. 403 on `*/crossdomain` -> `cdurl`
/// 3. HTML `<meta http-equiv="refresh" content="0;url=...">`
/// 4. JS `location.replace("...")` / `location.href = "..."` (used by `returntype=META`)
String? extractSsoNextUrl({
  required Uri requestUri,
  required int statusCode,
  String? locationHeader,
  String? body,
}) {
  if (statusCode >= 300 && statusCode < 400 && locationHeader != null && locationHeader.isNotEmpty) {
    final resolved = requestUri.resolve(locationHeader.trim());
    if (resolved.scheme == 'https') return resolved.toString();
  }
  if (statusCode == 403) {
    final hop = nextCrossdomainUrl(requestUri.toString());
    if (hop != null) return hop;
  }
  if (body == null || body.isEmpty) return null;
  final metaMatch = RegExp(
    r'''<meta[^>]+http-equiv=["']?refresh["']?[^>]+content=["'][^"']*url=([^"'>\s]+)''',
    caseSensitive: false,
  ).firstMatch(body);
  if (metaMatch != null) {
    final raw = metaMatch.group(1)!.replaceAll('&amp;', '&');
    final resolved = requestUri.resolve(raw);
    if (resolved.scheme == 'https') return resolved.toString();
  }
  final jsMatch = RegExp(
    r'''location\.replace\(\s*['"]([^'"]+)['"]\s*\)''',
    caseSensitive: false,
  ).firstMatch(body);
  if (jsMatch != null) {
    final raw = jsMatch.group(1)!.replaceAll(r'\/', '/').replaceAll('&amp;', '&');
    final resolved = requestUri.resolve(raw);
    if (resolved.scheme == 'https') return resolved.toString();
  }
  return null;
}

/// Walks Weibo's SSO gateway (`passport.weibo.com/sso/login.php` and `login.sina.com.cn/sso/login.php`)
/// in pure HTTP so cross-domain `Set-Cookie` headers (such as `passport.weibo.com` rotating `ALC`
/// with `domain=login.sina.com.cn`, which Chromium drops) are captured into [CookieVault].
class SsoRecover {
  static const entryPoints = [
    'https://passport.weibo.com/sso/login.php?url=https%3A%2F%2Fm.weibo.cn%2F&gateway=1&service=sinawap&entry=sinawap&useticket=1&returntype=META',
    'https://login.sina.com.cn/sso/login.php?url=https%3A%2F%2Fm.weibo.cn%2F&gateway=1&service=sinawap&entry=sinawap&useticket=1&returntype=META',
  ];

  static Future<({CookieTable vault, bool gotFreshSub})> run(
    CookieTable initialVault, {
    required String userAgent,
    String? staleSub,
    Dio? dio,
  }) async {
    final client = dio ??
        Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ));
    var vault = CookieVault.clone(initialVault);
    if (staleSub != null && staleSub.isNotEmpty) {
      // Remove the rejected `.weibo.cn` SUB/SUBP while keeping ALF, `.weibo.com`, and passport tickets.
      for (final domain in const [CookieVault.weiboCn, 'm.weibo.cn']) {
        vault[domain]?.remove('SUB');
        vault[domain]?.remove('SUBP');
      }
    }

    for (final entry in entryPoints) {
      var currentUrl = entry;
      final visited = <String>{};
      for (var hop = 0; hop < 12; hop++) {
        if (!visited.add(currentUrl)) break;
        if (isSilentLoginRejectedUrl(currentUrl)) break;
        final uri = Uri.tryParse(currentUrl);
        if (uri == null || uri.scheme != 'https' || !CookieVault.isWeiboHost(uri.host)) break;

        final cookieHeader = CookieVault.headerFor(vault, uri.host);
        Response<String> response;
        try {
          response = await client.get<String>(
            currentUrl,
            options: Options(headers: {
              'User-Agent': userAgent,
              if (cookieHeader.isNotEmpty) 'Cookie': cookieHeader,
            }),
          );
        } catch (_) {
          break;
        }

        final setCookies = response.headers.map['set-cookie'] ?? const <String>[];
        if (setCookies.isNotEmpty) {
          final absorbed = CookieVault.absorbSetCookies(
            vault,
            uri,
            setCookies,
            hadAuthCookie: true,
            allowCrossDomain: true,
          );
          vault = absorbed.table;
        }

        final currentSub = CookieVault.cookieValue(vault, 'm.weibo.cn', 'SUB');
        if (CookieVault.isSignedInSub(currentSub) && currentSub != staleSub) {
          return (vault: vault, gotFreshSub: true);
        }

        final nextUrl = extractSsoNextUrl(
          requestUri: uri,
          statusCode: response.statusCode ?? 0,
          locationHeader: response.headers.value('location'),
          body: response.data,
        );
        if (nextUrl == null) break;
        currentUrl = nextUrl;
      }
    }
    return (vault: vault, gotFreshSub: false);
  }

  /// Periodic browser-like heartbeat for web sessions (no `gsid`): visits `m.weibo.cn` and
  /// `weibo.com` with the current session cookies so rolling `SUB`/`ALF`/`XSRF-TOKEN` `Set-Cookie`
  /// headers are collected into [CookieVault].
  static Future<({CookieTable vault, bool changed})> webHeartbeat(
    CookieTable initialVault, {
    required String userAgent,
    Dio? dio,
  }) async {
    final client = dio ??
        Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          followRedirects: false,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ));
    var vault = initialVault;
    var anyChanged = false;
    final targets = <(String url, String host)>[
      ('https://m.weibo.cn/', 'm.weibo.cn'),
      if (CookieVault.isSignedInSub(CookieVault.cookieValue(vault, 'weibo.com', 'SUB')))
        ('https://weibo.com/', 'weibo.com'),
    ];
    for (final (url, host) in targets) {
      final header = host == 'weibo.com'
          ? CookieVault.desktopAuthHeaderFor(vault, host)
          : CookieVault.authHeaderFor(vault, host);
      if (!CookieVault.headerHasSignedInSub(header)) continue;
      try {
        final response = await client.get<String>(
          url,
          options: Options(headers: {'User-Agent': userAgent, 'Cookie': header}),
        );
        final setCookies = response.headers.map['set-cookie'] ?? const <String>[];
        if (setCookies.isNotEmpty) {
          final absorbed = CookieVault.absorbSetCookies(
            vault,
            Uri.parse(url),
            setCookies,
            hadAuthCookie: true,
          );
          if (absorbed.changed) {
            vault = absorbed.table;
            anyChanged = true;
          }
        }
      } catch (_) {}
    }
    return (vault: vault, changed: anyChanged);
  }
}
