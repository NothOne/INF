import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/native.dart';
import '../../core/session.dart';
import '../../core/weibo_com_session.dart';
import '../../core/widgets/web_view.dart';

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
/// (no auto-login ticket on that host) or fell back to an interactive sign-in page — so waiting out
/// the rest of the 10-second polling budget cannot produce a SUB.
bool isSilentLoginRejectedUrl(String? rawUrl) {
  final uri = Uri.tryParse(rawUrl ?? '');
  if (uri == null) return false;
  if (uri.queryParameters['retcode'] == '6102') return true;
  if (uri.host == 'passport.weibo.com' && uri.path == '/sso/signin') return true;
  if (uri.host == 'login.sina.com.cn' && uri.path == '/signup/signin.php') return true;
  return false;
}

/// Puts a lost login back without asking for the password.
///
/// Weibo invalidates or deletes `.weibo.cn`'s SUB/SUBP roughly every 7 days while leaving
/// `.passport.weibo.com`'s `ALC`/`SRT`, `.weibo.com`'s year-long `SUB`, and `.weibo.cn`'s 30-day
/// `ALF` behind. A browser hitting `m.weibo.cn` is 302'd through the SSO gateway to mint a fresh
/// `.weibo.cn` SUB; API calls only get `login: false`, so this walks the same gateway hop in a
/// one-pixel WebView.
///
/// One attempt per logout episode: if the ticket itself expired or an SMS second check is asked,
/// this stops and drops the app cleanly back to the logged-out screen. Once signed in again,
/// [reset] re-arms it for the next time.
class SilentLogin {
  SilentLogin._();
  static final SilentLogin instance = SilentLogin._();

  /// Whether the WebView has to be on screen right now. True only while [recover] runs.
  final ValueNotifier<bool> visible = ValueNotifier<bool>(false);

  WebViewController? _web;
  bool _running = false;
  bool _attempted = false;
  bool _entryRejected = false;
  final Set<String> _skipped = {};

  bool get running => _running;
  WebViewController? get controller => _web;

  /// Re-arms silent recovery after the session becomes signed in again, so a long-lived process
  /// can still self-heal the next time Weibo drops the `.weibo.cn` SUB.
  void reset() => _attempted = false;

  /// `passport.weibo.com/sso/login.php` with `m.weibo.cn`'s gateway parameters is primary: modern
  /// QR/passport sign-in writes `ALC`/`SRT` on `.passport.weibo.com` and `SUB`/`ALF` on `.weibo.com`
  /// while often leaving `.sina.com.cn` completely empty (e.g. when `login.sina.com.cn/sso/v2/crossdomain`
  /// returns 403). `login.sina.com.cn/sso/login.php` stays as fallback for older sessions that hold
  /// their SSO ticket on `.sina.com.cn`.
  static const entryPoints = [
    'https://passport.weibo.com/sso/login.php?url=https%3A%2F%2Fm.weibo.cn%2F&gateway=1&service=sinawap&entry=sinawap&useticket=1&returntype=META',
    'https://login.sina.com.cn/sso/login.php?url=https%3A%2F%2Fm.weibo.cn%2F&gateway=1&service=sinawap&entry=sinawap&useticket=1&returntype=META',
  ];

  Future<bool> recover() async {
    if (_running || _attempted) return false;
    final session = Session.instance;
    if (session.state == SessionState.loggedIn) return false;
    if (!await _hasAnyTicket(session)) return false;

    _running = true;
    _attempted = true;
    _skipped.clear();
    // Keep cached pages on screen instead of flashing the logged-out page while recovering.
    session.markChecking();
    final staleSub = session.hasSignedInCookie ? session.cookies['SUB'] : null;
    try {
      if (staleSub != null) {
        // The server already rejected this `.weibo.cn` SUB (`api/config` answered `login: false`),
        // so expire only `.weibo.cn`'s SUB/SUBP (keeping ALF and `.weibo.com`) before asking
        // passport to mint a fresh one.
        await _expireStaleSub();
        await session.reloadCookies();
      }
      final web = _web ??= _create();
      visible.value = true;
      await WidgetsBinding.instance.endOfFrame;
      await _acceptThirdPartyCookies(web);
      for (final entry in entryPoints) {
        _entryRejected = false;
        await web.loadRequest(Uri.parse(entry));
        if (await _waitForSub(session, staleSub: staleSub)) return true;
      }
      return false;
    } finally {
      // The page has nothing left to do, and should not keep running scripts while detached.
      _web?.loadRequest(Uri.parse('about:blank')).ignore();
      visible.value = false;
      _running = false;
      if (session.state == SessionState.checking) session.markLoggedOut();
    }
  }

  Future<bool> _hasAnyTicket(Session session) async {
    if (session.hasAutoLoginCookie) return true;
    final (weiboCookie, _) = await WeiboComSession.instance.cookie();
    if (WeiboComSession.hasAuth(weiboCookie)) return true;
    final passportCookie = await Native.getCookies('https://passport.weibo.com/') ?? '';
    return hasPassportAutoLoginCookie(passportCookie);
  }

  Future<void> _expireStaleSub() async {
    for (final name in const ['SUB', 'SUBP']) {
      await Native.setCookie('$name=; Max-Age=0; Path=/; Secure');
      await Native.setCookie('$name=; Max-Age=0; Path=/; Domain=.weibo.cn; Secure');
    }
  }

  WebViewController _create() {
    late final WebViewController web;
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..setUserAgent(Session.loginUserAgent)
      ..setNavigationDelegate(NavigationDelegate(
        onUrlChange: (change) {
          if (isSilentLoginRejectedUrl(change.url)) _entryRejected = true;
        },
        onPageFinished: (url) {
          if (isSilentLoginRejectedUrl(url)) _entryRejected = true;
          if (Native.isOhos) _skipFailedCrossdomain(web, url);
        },
        onHttpError: Native.isOhos ? null : (error) => _skipFailedCrossdomain(web, error.request?.uri.toString()),
        onWebResourceError: (error) {
          if (error.isForMainFrame ?? true) _skipFailedCrossdomain(web, error.url);
        },
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri == null) return NavigationDecision.prevent;
          if (uri.scheme == 'http' || uri.scheme == 'https') return NavigationDecision.navigate;
          return NavigationDecision.prevent;
        },
      ));
    return web;
  }

  void _skipFailedCrossdomain(WebViewController web, String? failedUrl) {
    final resolved = nextCrossdomainUrl(failedUrl);
    if (resolved == null || !_skipped.add(failedUrl!)) return;
    web.loadRequest(Uri.parse(resolved)).ignore();
  }

  /// The crossdomain hops set cookies on several registrable domains, and Android WebView keeps
  /// third-party cookies off by default — without this the hops write nothing.
  Future<void> _acceptThirdPartyCookies(WebViewController web) async {
    final platform = web.platform;
    if (platform is! AndroidWebViewController) return;
    try {
      await AndroidWebViewCookieManager(const PlatformWebViewCookieManagerCreationParams())
          .setAcceptThirdPartyCookies(platform, true);
    } catch (_) {}
  }

  /// CookieManager lags the last redirect, so the jar is read until a fresh signed-in SUB shows up,
  /// the gateway explicitly rejects the attempt, or this entry point's budget (10s) is spent.
  Future<bool> _waitForSub(Session session, {String? staleSub}) async {
    var rejectedPolls = 0;
    for (var attempt = 0; attempt < 20; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await session.reloadCookies();
      if (session.hasSignedInCookie && (staleSub == null || session.cookies['SUB'] != staleSub)) {
        if (await session.refresh() == SessionState.loggedIn) return true;
      }
      if (_entryRejected && ++rejectedPolls >= 2) return false;
    }
    return false;
  }
}

/// Where [SilentLogin]'s WebView lives. A WebView only follows its page while it is laid out, so it
/// is put one pixel into the corner during the attempt and takes no room at any other time.
class SilentLoginHost extends StatelessWidget {
  const SilentLoginHost({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: SilentLogin.instance.visible,
      builder: (context, visible, _) {
        final web = SilentLogin.instance.controller;
        if (!visible || web == null) return const SizedBox.shrink();
        return Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: IgnorePointer(child: InfWebView(controller: web)),
        );
      },
    );
  }
}
