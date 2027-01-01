import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_all_linux/webview_all_linux.dart' as wl;
import 'package:webview_all_windows/webview_all_windows.dart' as ww;
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_flutter_android/webview_flutter_android.dart' as wfa;
import 'package:webview_platform_interface/webview_platform_interface.dart' as wpi;

import '../native.dart';
import '../session.dart';

/// The small WebView vocabulary the app uses, behind one controller that picks Android/HarmonyOS/
/// Apple (`webview_flutter`), Linux (`webview_all_linux` / WebKitGTK), or Windows
/// (`webview_all_windows` / WebView2) at runtime.
///
/// The two plugins have separate platform interfaces, so pages cannot hand a controller from one
/// to the other. Keeping the callback shapes close to `webview_flutter` keeps the page code that
/// already exists (login, captcha, web page, silent SSO) intact on Android and HarmonyOS while
/// Linux gets its own backend.

enum InfJavaScriptMode { disabled, unrestricted }

class InfJavaScriptMessage {
  const InfJavaScriptMessage(this.message);

  final String message;
}

class InfNavigationRequest {
  const InfNavigationRequest({required this.url, required this.isMainFrame});

  final String url;
  final bool isMainFrame;
}

enum InfNavigationDecision { navigate, prevent }

class InfWebResourceError {
  const InfWebResourceError({
    required this.description,
    required this.errorCode,
    this.isForMainFrame,
    this.url,
  });

  final String description;
  final int errorCode;
  final bool? isForMainFrame;
  final String? url;
}

class InfHttpError {
  const InfHttpError({this.url});

  final String? url;
}

class InfSslAuthError {
  InfSslAuthError(this._cancel, {this.url});

  /// Only Android reports which URL the bad certificate belongs to.
  final String? url;
  final Future<void> Function() _cancel;

  Future<void> cancel() => _cancel();
}

class InfNavigationDelegate {
  InfNavigationDelegate({
    this.onProgress,
    this.onPageStarted,
    this.onPageFinished,
    this.onNavigationRequest,
    this.onWebResourceError,
    this.onUrlChange,
    this.onHttpError,
    this.onSslAuthError,
  });

  final void Function(int progress)? onProgress;
  final void Function(String url)? onPageStarted;
  final void Function(String url)? onPageFinished;
  final FutureOr<InfNavigationDecision> Function(InfNavigationRequest request)? onNavigationRequest;
  final void Function(InfWebResourceError error)? onWebResourceError;
  final void Function(String url)? onUrlChange;
  final void Function(InfHttpError error)? onHttpError;
  final void Function(InfSslAuthError error)? onSslAuthError;
}

class InfWebViewController {
  InfWebViewController._mobile(this._mobile)
      : _linux = null,
        _windows = null;

  InfWebViewController._linux(this._linux)
      : _mobile = null,
        _windows = null;

  InfWebViewController._windows(this._windows)
      : _mobile = null,
        _linux = null;

  /// Desktop builds get mobile Chrome as the WebView UA: m.weibo.cn's pages and passport's login
  /// chain are written for phones, and desktop WebKitGTK / WebView2 UAs change page behaviour.
  factory InfWebViewController() {
    if (Native.isLinux) {
      final controller = wl.LinuxWebViewController(const wpi.PlatformWebViewControllerCreationParams());
      final wrapper = InfWebViewController._linux(controller);
      wrapper._serial(() => controller.setUserAgent(Session.loginUserAgent)).ignore();
      return wrapper;
    }
    if (Native.isWindows) {
      final controller = ww.WindowsWebViewController(const wpi.PlatformWebViewControllerCreationParams());
      final wrapper = InfWebViewController._windows(controller);
      wrapper._serial(() => controller.setUserAgent(Session.loginUserAgent)).ignore();
      return wrapper;
    }
    return InfWebViewController._mobile(wf.WebViewController());
  }

  final wf.WebViewController? _mobile;
  final wl.LinuxWebViewController? _linux;
  final ww.WindowsWebViewController? _windows;

  /// Desktop WebView calls are channel round-trips and must reach the plugin in the order the
  /// cascade issued them; the futures themselves are not awaited by callers.
  Future<void> _queue = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> setJavaScriptMode(InfJavaScriptMode mode) {
    final mobile = _mobile;
    if (mobile != null) {
      return mobile.setJavaScriptMode(
        mode == InfJavaScriptMode.unrestricted ? wf.JavaScriptMode.unrestricted : wf.JavaScriptMode.disabled,
      );
    }
    final jsMode =
        mode == InfJavaScriptMode.unrestricted ? wpi.JavaScriptMode.unrestricted : wpi.JavaScriptMode.disabled;
    final windows = _windows;
    if (windows != null) return _serial(() => windows.setJavaScriptMode(jsMode));
    return _serial(() => _linux!.setJavaScriptMode(jsMode));
  }

  Future<void> setBackgroundColor(Color color) {
    final mobile = _mobile;
    if (mobile != null) return mobile.setBackgroundColor(color);
    final windows = _windows;
    if (windows != null) return _serial(() => windows.setBackgroundColor(color));
    return _serial(() => _linux!.setBackgroundColor(color));
  }

  Future<void> setUserAgent(String userAgent) {
    final mobile = _mobile;
    if (mobile != null) return mobile.setUserAgent(userAgent);
    final windows = _windows;
    if (windows != null) return _serial(() => windows.setUserAgent(userAgent));
    return _serial(() => _linux!.setUserAgent(userAgent));
  }

  Future<void> setNavigationDelegate(InfNavigationDelegate delegate) {
    final mobile = _mobile;
    if (mobile != null) {
      final navigation = wf.NavigationDelegate(
        onProgress: delegate.onProgress,
        onPageStarted: delegate.onPageStarted,
        onPageFinished: delegate.onPageFinished,
        onUrlChange: delegate.onUrlChange == null
            ? null
            : (change) {
                final url = change.url;
                if (url != null) delegate.onUrlChange!(url);
              },
        onNavigationRequest: delegate.onNavigationRequest == null
            ? null
            : (request) async {
                final decision = await delegate.onNavigationRequest!(
                  InfNavigationRequest(url: request.url, isMainFrame: request.isMainFrame),
                );
                return decision == InfNavigationDecision.prevent
                    ? wf.NavigationDecision.prevent
                    : wf.NavigationDecision.navigate;
              },
        onWebResourceError: delegate.onWebResourceError == null
            ? null
            : (error) => delegate.onWebResourceError!(
                  InfWebResourceError(
                    description: error.description,
                    errorCode: error.errorCode,
                    isForMainFrame: error.isForMainFrame,
                    url: error.url,
                  ),
                ),
        onHttpError: delegate.onHttpError == null
            ? null
            : (error) => delegate.onHttpError!(InfHttpError(url: error.request?.uri.toString())),
        // HarmonyOS does not implement this callback and throws when one is set; pages pass null
        // there. Linux's WebKitGTK port has no per-error URL, hence null in the Linux branch.
        onSslAuthError: delegate.onSslAuthError == null
            ? null
            : (error) {
                final platform = error.platform;
                final url = platform is wfa.AndroidSslAuthError ? platform.url : null;
                delegate.onSslAuthError!(InfSslAuthError(error.cancel, url: url));
              },
      );
      return mobile.setNavigationDelegate(navigation);
    }

    final windows = _windows;
    if (windows != null) {
      final navigation = ww.WindowsNavigationDelegate(const wpi.PlatformNavigationDelegateCreationParams());
      return _serial(() async {
        if (delegate.onProgress != null) await navigation.setOnProgress(delegate.onProgress!);
        if (delegate.onPageStarted != null) await navigation.setOnPageStarted(delegate.onPageStarted!);
        if (delegate.onPageFinished != null) await navigation.setOnPageFinished(delegate.onPageFinished!);
        if (delegate.onUrlChange != null) {
          await navigation.setOnUrlChange((change) {
            final url = change.url;
            if (url != null) delegate.onUrlChange!(url);
          });
        }
        if (delegate.onWebResourceError != null) {
          await navigation.setOnWebResourceError(
            (error) => delegate.onWebResourceError!(
              InfWebResourceError(
                description: error.description,
                errorCode: error.errorCode,
                isForMainFrame: error.isForMainFrame,
                url: error.url,
              ),
            ),
          );
        }
        if (delegate.onHttpError != null) {
          await navigation.setOnHttpError(
            (error) => delegate.onHttpError!(InfHttpError(url: error.request?.uri.toString())),
          );
        }
        if (delegate.onSslAuthError != null) {
          await navigation.setOnSSlAuthError(
            (error) => delegate.onSslAuthError!(InfSslAuthError(error.cancel)),
          );
        }
        if (delegate.onNavigationRequest != null) {
          await navigation.setOnNavigationRequest((request) async {
            final decision = await delegate.onNavigationRequest!(
              InfNavigationRequest(url: request.url, isMainFrame: request.isMainFrame),
            );
            return decision == InfNavigationDecision.prevent
                ? wpi.NavigationDecision.prevent
                : wpi.NavigationDecision.navigate;
          });
        }
        await windows.setPlatformNavigationDelegate(navigation);
      });
    }

    final navigation = wl.LinuxNavigationDelegate(const wpi.PlatformNavigationDelegateCreationParams());
    return _serial(() async {
      if (delegate.onProgress != null) await navigation.setOnProgress(delegate.onProgress!);
      if (delegate.onPageStarted != null) await navigation.setOnPageStarted(delegate.onPageStarted!);
      if (delegate.onPageFinished != null) await navigation.setOnPageFinished(delegate.onPageFinished!);
      if (delegate.onUrlChange != null) {
        await navigation.setOnUrlChange((change) {
          final url = change.url;
          if (url != null) delegate.onUrlChange!(url);
        });
      }
      if (delegate.onWebResourceError != null) {
        await navigation.setOnWebResourceError(
          (error) => delegate.onWebResourceError!(
            InfWebResourceError(
              description: error.description,
              errorCode: error.errorCode,
              isForMainFrame: error.isForMainFrame,
              url: error.url,
            ),
          ),
        );
      }
      if (delegate.onHttpError != null) {
        await navigation.setOnHttpError((error) => delegate.onHttpError!(InfHttpError(url: error.request?.uri.toString())));
      }
      if (delegate.onSslAuthError != null) {
        await navigation.setOnSSlAuthError(
          (error) => delegate.onSslAuthError!(InfSslAuthError(error.cancel)),
        );
      }
      if (delegate.onNavigationRequest != null) {
        await navigation.setOnNavigationRequest((request) async {
          final decision = await delegate.onNavigationRequest!(
            InfNavigationRequest(url: request.url, isMainFrame: request.isMainFrame),
          );
          return decision == InfNavigationDecision.prevent
              ? wpi.NavigationDecision.prevent
              : wpi.NavigationDecision.navigate;
        });
      }
      await _linux!.setPlatformNavigationDelegate(navigation);
    });
  }

  Future<void> loadRequest(Uri uri) {
    final mobile = _mobile;
    if (mobile != null) return mobile.loadRequest(uri);
    final windows = _windows;
    if (windows != null) return _serial(() => windows.loadRequest(wpi.LoadRequestParams(uri: uri)));
    return _serial(() => _linux!.loadRequest(wpi.LoadRequestParams(uri: uri)));
  }

  Future<void> loadHtmlString(String html, {String? baseUrl}) {
    final mobile = _mobile;
    if (mobile != null) return mobile.loadHtmlString(html, baseUrl: baseUrl);
    final windows = _windows;
    if (windows != null) return _serial(() => windows.loadHtmlString(html, baseUrl: baseUrl));
    return _serial(() => _linux!.loadHtmlString(html, baseUrl: baseUrl));
  }

  Future<void> runJavaScript(String javaScript) {
    final mobile = _mobile;
    if (mobile != null) return mobile.runJavaScript(javaScript);
    final windows = _windows;
    if (windows != null) return _serial(() => windows.runJavaScript(javaScript));
    return _serial(() => _linux!.runJavaScript(javaScript));
  }

  Future<String?> getTitle() {
    final mobile = _mobile;
    if (mobile != null) return mobile.getTitle();
    final windows = _windows;
    if (windows != null) return _serial(windows.getTitle);
    return _serial(_linux!.getTitle);
  }

  Future<String?> currentUrl() {
    final mobile = _mobile;
    if (mobile != null) return mobile.currentUrl();
    final windows = _windows;
    if (windows != null) return _serial(windows.currentUrl);
    return _serial(_linux!.currentUrl);
  }

  Future<bool> canGoBack() {
    final mobile = _mobile;
    if (mobile != null) return mobile.canGoBack();
    final windows = _windows;
    if (windows != null) return _serial(windows.canGoBack);
    return _serial(_linux!.canGoBack);
  }

  Future<void> goBack() {
    final mobile = _mobile;
    if (mobile != null) return mobile.goBack();
    final windows = _windows;
    if (windows != null) return _serial(windows.goBack);
    return _serial(_linux!.goBack);
  }

  Future<void> reload() {
    final mobile = _mobile;
    if (mobile != null) return mobile.reload();
    final windows = _windows;
    if (windows != null) return _serial(windows.reload);
    return _serial(_linux!.reload);
  }

  Future<void> addJavaScriptChannel(String name, {required void Function(InfJavaScriptMessage) onMessageReceived}) {
    final mobile = _mobile;
    if (mobile != null) {
      return mobile.addJavaScriptChannel(
        name,
        onMessageReceived: (message) => onMessageReceived(InfJavaScriptMessage(message.message)),
      );
    }
    final params = wpi.JavaScriptChannelParams(
      name: name,
      onMessageReceived: (message) => onMessageReceived(InfJavaScriptMessage(message.message)),
    );
    final windows = _windows;
    if (windows != null) return _serial(() => windows.addJavaScriptChannel(params));
    return _serial(() => _linux!.addJavaScriptChannel(params));
  }

  /// Android WebView defaults third-party cookies off, while the passport SSO chain writes
  /// cookies on several domains in one hop. Linux patches the WebKitGTK cookie policy to the
  /// same effect in `third_party/webview_all_linux`; here it is a no-op.
  Future<void> enableThirdPartyCookies() async {
    final mobile = _mobile;
    if (mobile == null) return;
    try {
      final platform = mobile.platform;
      if (platform is wfa.AndroidWebViewController) {
        await wfa.AndroidWebViewCookieManager(const wf.PlatformWebViewCookieManagerCreationParams())
            .setAcceptThirdPartyCookies(platform, true);
      }
    } catch (_) {}
  }
}

/// WebView host. Accepts either an [InfWebViewController] or a raw `webview_flutter` controller
/// (the client-login verification view still constructs its own and is Android-only).
class InfWebView extends StatelessWidget {
  const InfWebView({super.key, required this.controller});

  final Object controller;

  @override
  Widget build(BuildContext context) {
    final value = controller;
    if (value is InfWebViewController) {
      final linux = value._linux;
      if (linux != null) {
        return wl.LinuxWebViewWidget(wpi.PlatformWebViewWidgetCreationParams(controller: linux)).build(context);
      }
      final windows = value._windows;
      if (windows != null) {
        return ww.WindowsWebViewWidget(wpi.PlatformWebViewWidgetCreationParams(controller: windows)).build(context);
      }
      return _MobileWebView(controller: value._mobile!);
    }
    if (value is wf.WebViewController) return _MobileWebView(controller: value);
    throw ArgumentError.value(value, 'controller', 'Unsupported WebView controller');
  }
}

/// Android 10+ on this app is drawn by Flutter from the native view; earlier releases and the
/// HarmonyOS port keep the plugin's default widget. Mirrors the old `InfWebView` exactly.
class _MobileWebView extends StatelessWidget {
  const _MobileWebView({required this.controller});

  final wf.WebViewController controller;

  @override
  Widget build(BuildContext context) {
    final platform = controller.platform;
    if (platform is! wfa.AndroidWebViewController || (Native.sdkInt ?? 29) < 29) {
      return wf.WebViewWidget(controller: controller);
    }
    return wf.WebViewWidget.fromPlatformCreationParams(
      params: wfa.AndroidWebViewWidgetCreationParams(
        controller: platform,
        displayWithHybridComposition: true,
      ),
    );
  }
}
