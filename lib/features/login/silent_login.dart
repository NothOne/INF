import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/session.dart';
import '../../core/weibo_com_session.dart';
import '../../core/widgets/web_view.dart';

/// Puts a lost login back without asking for the password.
///
/// Weibo sometimes deletes only `.weibo.cn`'s SUB/SUBP and leaves ALF behind (measured on
/// 2026-11-28, see「登录」in `DEVLOG.md`). A browser silently signs in again in that case; INF used
/// to hand the reader to the login page instead. This walks the same hop in a one-pixel WebView:
/// passport recognises ALF, or the year-long SSO cookie on `.weibo.com`, and writes a new SUB into
/// the CookieManager that the rest of the app already reads.
///
/// No retries: one failed attempt (an SMS second check, no network, a ticket that expired too)
/// leaves the screen on the logged-out state it was already showing.
class SilentLogin {
  SilentLogin._();
  static final SilentLogin instance = SilentLogin._();

  /// Whether the WebView has to be on screen right now. True only while [recover] runs.
  final ValueNotifier<bool> visible = ValueNotifier<bool>(false);

  WebViewController? _web;
  bool _running = false;
  bool _attempted = false;

  WebViewController? get controller => _web;

  /// passport's SSO entry, then login.sina.com.cn's older auto-login. Both read the same ticket in
  /// the cookie jar; whichever the account's state agrees with is the one that writes the SUB.
  static const _entryPoints = [
    Session.loginUrl,
    'https://login.sina.com.cn/sso/login.php?url=https%3A%2F%2Fm.weibo.cn%2F',
  ];

  Future<bool> recover() async {
    if (_running || _attempted) return false;
    final session = Session.instance;
    if (session.hasSignedInCookie) return false;
    if (!session.hasAutoLoginCookie) {
      // `.weibo.com`'s SSO cookie is a second ticket, valid for a year and in its own jar.
      final (cookie, _) = await WeiboComSession.instance.cookie();
      if (!WeiboComSession.hasAuth(cookie)) return false;
    }

    _running = true;
    _attempted = true;
    try {
      final web = _web ??= _create();
      visible.value = true;
      await WidgetsBinding.instance.endOfFrame;
      await _acceptThirdPartyCookies(web);
      for (final entry in _entryPoints) {
        await web.loadRequest(Uri.parse(entry));
        if (await _waitForSub(session)) return true;
      }
      return false;
    } finally {
      // The page has nothing left to do, and should not keep running scripts while detached.
      _web?.loadRequest(Uri.parse('about:blank')).ignore();
      visible.value = false;
      _running = false;
    }
  }

  WebViewController _create() => WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(const Color(0x00000000))
    ..setUserAgent(Session.loginUserAgent);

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

  /// CookieManager lags the last redirect, so the jar is read until a signed-in SUB shows up or this
  /// entry point's half of the budget is spent.
  Future<bool> _waitForSub(Session session) async {
    for (var attempt = 0; attempt < 10; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await session.reloadCookies();
      if (!session.hasSignedInCookie) continue;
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
