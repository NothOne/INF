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

/// Puts a lost login back without asking for the password.
///
/// Weibo periodically invalidates or deletes `.weibo.cn`'s SUB/SUBP (roughly weekly) while leaving
/// `ALF` (30 days) and `.weibo.com`'s year-long SSO cookie behind. A browser silently signs in
/// again in that case; this walks the same SSO hop in a one-pixel WebView so passport writes a
/// fresh `.weibo.cn` SUB into the shared CookieManager.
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
  final Set<String> _skipped = {};

  bool get running => _running;
  WebViewController? get controller => _web;

  /// Re-arms silent recovery after the session becomes signed in again, so a long-lived process
  /// can still self-heal the next time Weibo drops the `.weibo.cn` SUB.
  void reset() => _attempted = false;

  /// `login.sina.com.cn/sso/login.php` is a pure redirect chain (fastest when the SSO ticket is
  /// valid); `passport.weibo.com/sso/signin` is the fallback that runs the JS auto-login flow.
  static const _entryPoints = [
    'https://login.sina.com.cn/sso/login.php?url=https%3A%2F%2Fm.weibo.cn%2F',
    Session.loginUrl,
  ];

  Future<bool> recover() async {
    if (_running || _attempted) return false;
    final session = Session.instance;
    if (session.state == SessionState.loggedIn) return false;
    if (!session.hasAutoLoginCookie) {
      // `.weibo.com`'s SSO cookie is a second ticket, valid for a year and in its own jar.
      final (cookie, _) = await WeiboComSession.instance.cookie();
      if (!WeiboComSession.hasAuth(cookie)) return false;
    }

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
      for (final entry in _entryPoints) {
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
        onPageFinished: (url) {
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

  /// CookieManager lags the last redirect, so the jar is read until a fresh signed-in SUB shows up
  /// or this entry point's budget (10s) is spent.
  Future<bool> _waitForSub(Session session, {String? staleSub}) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await session.reloadCookies();
      if (!session.hasSignedInCookie) continue;
      if (staleSub != null && session.cookies['SUB'] == staleSub) continue;
      if (await session.refresh() == SessionState.loggedIn) return true;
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
