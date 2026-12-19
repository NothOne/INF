import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/cookie_vault.dart';
import '../../core/native.dart';
import '../../core/session.dart';
import '../../core/sso_recover.dart';
import '../../core/weibo_com_session.dart';
import '../../core/widgets/web_view.dart';

export '../../core/sso_recover.dart'
    show hasPassportAutoLoginCookie, isSilentLoginRejectedUrl, nextCrossdomainUrl;

/// Recovers a dropped login without asking for the password.
///
/// Strategy order (fastest & most reliable first):
/// 1. **Client `gsid` refresh** (Android client-login sessions): exchanges `gsid` via
///    `api.weibo.cn/2/account/login` for a brand-new 4-domain cookie table in pure HTTP.
/// 2. **HTTP SSO gateway** (Web/QR/HarmonyOS sessions): walks `passport.weibo.com/sso/login.php`
///    in pure Dart HTTP so cross-domain `Set-Cookie` headers (`ALC` with `domain=login.sina.com.cn`,
///    which Chromium silently drops) are captured into [CookieVault].
/// 3. **1-pixel WebView fallback**: walks the same gateway inside a hidden WebView in case an
///    SSO hop requires JavaScript execution, then imports all domains back into [CookieVault].
class SilentLogin {
  SilentLogin._();
  static final SilentLogin instance = SilentLogin._();

  /// Whether the fallback WebView has to be on screen right now.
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

  static const entryPoints = SsoRecover.entryPoints;

  Future<bool> recover() async {
    if (_running || _attempted) return false;
    final session = Session.instance;
    if (session.state == SessionState.loggedIn) return false;

    // Lock synchronously before any await so `initState` and `_onSession` can never race.
    _running = true;
    try {
      if (!await _hasAnyTicket(session)) return false;

      _attempted = true;
      _skipped.clear();
      // Keep cached pages on screen instead of flashing the logged-out page while recovering.
      session.markChecking();
      final staleSub = session.hasSignedInCookie ? session.cookies['SUB'] : null;

      // 1. Android client session: renew all 4 domains directly with long-lived `gsid`.
      if (session.hasClientCredential) {
        if (await session.refreshClientSession(force: true) &&
            await session.refresh() == SessionState.loggedIn) {
          return true;
        }
      }

      // 2. Pure-Dart HTTP SSO gateway: captures cross-domain `ALC`/`ALF` that Chromium drops.
      final httpResult = await SsoRecover.run(
        session.vaultCookies,
        userAgent: Session.loginUserAgent,
        staleSub: staleSub,
      );
      if (httpResult.gotFreshSub) {
        await session.applyRecoveredCookies(httpResult.vault);
        if (await session.refresh() == SessionState.loggedIn) return true;
      }

      // 3. Fallback: 1-pixel WebView SSO gateway (for JS-only redirects or tickets only in WebView).
      await session.ensureWebViewSynced();
      if (staleSub != null) {
        await _expireStaleSub();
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
      _web?.loadRequest(Uri.parse('about:blank')).ignore();
      visible.value = false;
      _running = false;
      if (session.state == SessionState.checking) session.markLoggedOut();
    }
  }

  Future<bool> _hasAnyTicket(Session session) async {
    if (session.hasAnyRecoverableTicket) return true;
    final (weiboCookie, _) = await WeiboComSession.instance.cookie();
    if (WeiboComSession.hasAuth(weiboCookie)) return true;
    final passportCookie = await Native.getCookies('https://passport.weibo.com/') ?? '';
    if (hasPassportAutoLoginCookie(passportCookie)) return true;
    final sinaCookie = await Native.getCookies('https://login.sina.com.cn/') ?? '';
    return hasPassportAutoLoginCookie(sinaCookie);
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
      final raw = await Native.getCookies('https://m.weibo.cn/') ?? '';
      final sub = CookieVault.parseHeader(raw)['SUB'];
      if (CookieVault.isSignedInSub(sub) && (staleSub == null || sub != staleSub)) {
        await session.captureFromWebView();
        if (await session.refresh() == SessionState.loggedIn) return true;
      }
      if (_entryRejected && ++rejectedPolls >= 2) return false;
    }
    return false;
  }
}

/// Where [SilentLogin]'s fallback WebView lives. A WebView only follows its page while laid out, so
/// it is put one pixel into the corner during the fallback attempt and takes no room otherwise.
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
