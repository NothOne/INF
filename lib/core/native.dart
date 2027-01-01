import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_all_linux/webview_all_linux.dart';
import 'package:webview_all_windows/webview_all_windows.dart';
import 'package:webview_platform_interface/webview_platform_interface.dart';

/// Outcome of handing a downloaded APK to the system package installer.
enum ApkInstallResult { started, permissionRequired, unsupported, failed }

/// Bridge to the tiny native layer in MainActivity (on HarmonyOS, `NativePlugin.ets`): the WebView
/// cookie store, its user agent, and the display's peak refresh rate.
class Native {
  static const MethodChannel _channel = MethodChannel('app.inf.flutter/native');

  /// Linux's WebKitGTK cookie jar lives in the webview_all plugin instead of a method channel.
  static LinuxWebViewCookieManager? _linuxCookieManager;
  static LinuxWebViewCookieManager get _linuxCookies =>
      _linuxCookieManager ??= LinuxWebViewCookieManager(const PlatformWebViewCookieManagerCreationParams());

  /// Windows' WebView2 cookie jar lives in the webview_all_windows plugin as well.
  static WindowsWebViewCookieManager? _windowsCookieManager;
  static WindowsWebViewCookieManager get _windowsCookies =>
      _windowsCookieManager ??= WindowsWebViewCookieManager(const PlatformWebViewCookieManagerCreationParams());

  /// HarmonyOS NEXT, under the OpenHarmony Flutter fork. Compared by name so the stock SDK, whose
  /// `Platform` has no `isOhos`, still builds this file.
  static final bool isOhos = Platform.operatingSystem == 'ohos';

  /// Linux desktop, but not the Linux host that runs `flutter test`: unit tests mock the native
  /// MethodChannel and expect the Android/HarmonyOS code path. `FLUTTER_TEST` is set by the test
  /// runner and never in a packaged app.
  static final bool isLinux = Platform.isLinux && !Platform.environment.containsKey('FLUTTER_TEST');

  /// Windows desktop, excluding `flutter test` on a Windows host for the same reason as [isLinux].
  static final bool isWindows = Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');

  /// iOS / macOS app runtime, excluding `flutter test` on a macOS host for the same reason as
  /// [isLinux].
  static final bool isIOS = Platform.isIOS && !Platform.environment.containsKey('FLUTTER_TEST');
  static final bool isMacOS = Platform.isMacOS && !Platform.environment.containsKey('FLUTTER_TEST');
  static bool get isApple => isIOS || isMacOS;

  /// True on Android devices (not HarmonyOS, Linux, Windows, or Apple platforms).
  static bool get isAndroid => Platform.isAndroid && !isOhos;

  /// Gives the Linux WebView a private WebKitGTK data/cache directory under the app's own support
  /// directory, and needs to run before the first cookie or page access (Session reads cookies on
  /// startup). The vendored plugin also makes the cookie jar persistent and accepts cross-domain
  /// cookies on this environment.
  static Future<void> initLinuxWebView() async {
    if (!isLinux) return;
    try {
      final support = await getApplicationSupportDirectory();
      final cache = await getApplicationCacheDirectory();
      await LinuxWebViewController.ensureEnvironment(
        userDataPath: '${support.path}/webview',
        cachePath: '${cache.path}/webview',
      );
    } catch (_) {}
  }

  /// Gives the Windows WebView2 runtime a private user data directory under the app's support
  /// directory before the first cookie or WebView access.
  static Future<void> initWindowsWebView() async {
    if (!isWindows) return;
    try {
      final support = await getApplicationSupportDirectory();
      await WindowsWebViewController.ensureEnvironment(
        userDataPath: '${support.path}${Platform.pathSeparator}webview',
      );
    } catch (_) {}
  }

  /// The system share panel, for platforms share_plus does not cover. One of [text] or [path].
  static Future<void> share({String? text, String? path, String? mime}) =>
      _call('share', {'text': text, 'path': path, 'mime': mime});

  /// Null when the cookie store did not answer in [timeout], which is not the same as no cookies.
  static Future<String?> getCookies([
    String url = 'https://m.weibo.cn/',
    Duration timeout = const Duration(seconds: 2),
  ]) async {
    if (isLinux || isWindows) {
      try {
        final cookies = isLinux
            ? await _linuxCookies.getCookies(Uri.parse(url)).timeout(timeout)
            : await _windowsCookies.getCookies(Uri.parse(url)).timeout(timeout);
        return cookies.map((cookie) => '${cookie.name}=${cookie.value}').join('; ');
      } catch (_) {
        return null;
      }
    }
    try {
      final value = await _channel
          .invokeMethod<String>('getCookies', {'url': url})
          .timeout(timeout, onTimeout: () => null);
      return value;
    } catch (_) {
      return null;
    }
  }

  static Future<void> setCookie(String value, {String url = 'https://m.weibo.cn/'}) async {
    if (isLinux || isWindows) {
      try {
        final cookie = _cookieFromSetCookie(value, Uri.parse(url));
        if (isLinux) {
          await _linuxCookies.setCookie(cookie).timeout(const Duration(seconds: 2));
        } else {
          await _windowsCookies.setCookie(cookie).timeout(const Duration(seconds: 2));
        }
      } catch (_) {}
      return;
    }
    try {
      await _channel
          .invokeMethod<bool>('setCookie', {'url': url, 'value': value})
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  static Future<void> clearCookies() async {
    if (isLinux || isWindows) {
      try {
        if (isLinux) {
          await _linuxCookies.clearCookies().timeout(const Duration(seconds: 2));
        } else {
          await _windowsCookies.clearCookies().timeout(const Duration(seconds: 2));
        }
      } catch (_) {}
      return;
    }
    try {
      await _channel.invokeMethod<bool>('clearCookies').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  /// Remove only the signed-in session cookies, keeping visitor/SSO cookies
  /// required by the Sina crossdomain login chain.
  static Future<void> clearAuthCookies() async {
    if (isLinux || isWindows) {
      const hosts = <String, String>{
        'm.weibo.cn': '.weibo.cn',
        'weibo.com': '.weibo.com',
        'passport.weibo.com': '.passport.weibo.com',
        'passport.weibo.cn': '.weibo.cn',
        'login.sina.com.cn': '.sina.com.cn',
        'passport.sina.cn': '.sina.cn',
      };
      const names = ['SUB', 'SUBP', 'ALF', 'ALC', 'SRF', 'SRT', 'SSOLoginState', 'MLOGIN', 'SCF'];
      final expired = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      for (final entry in hosts.entries) {
        for (final name in names) {
          for (final domain in <String>{entry.key, entry.value}) {
            try {
              if (isLinux) {
                await _linuxCookies.setCookie(
                  WebViewCookie(name: name, value: '', domain: domain, path: '/', expires: expired, isSecure: true),
                );
              } else {
                await _windowsCookies.deleteCookie(name: name, domain: domain, path: '/');
              }
            } catch (_) {}
          }
        }
      }
      return;
    }
    try {
      await _channel.invokeMethod<bool>('clearAuthCookies').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  static Future<String?> userAgent() async {
    // Desktop builds keep Session's mobile Chrome UA for HTTP; the WebView gets it from the controller.
    if (isLinux || isWindows) return null;
    try {
      return await _channel
          .invokeMethod<String>('userAgent')
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// The link the app was last opened with (`inf://open?url=…`), once; null when there is none.
  static Future<String?> takeLink() async {
    if (isLinux) return null;
    try {
      return await _channel.invokeMethod<String>('takeLink').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// Hands [url] to the system browser, or to the app that handles it. [package] picks that app
  /// over others claiming the scheme (Android; anything else is asked as without it). False when
  /// nothing on the device can open it.
  static Future<bool> openUrl(String url, {String? package}) async {
    if (isLinux) return _openOnLinux(url);
    try {
      return await _channel.invokeMethod<bool>('openUrl', {'url': url, 'package': package}).timeout(
            const Duration(seconds: 3),
            onTimeout: () => false,
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens Android's 「默认打开」 page for this app (or app details before Android 12).
  static Future<bool> openDefaultLinkSettings() async {
    if (!isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openDefaultLinkSettings').timeout(
            const Duration(seconds: 3),
            onTimeout: () => false,
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isPipAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isPipAvailable').timeout(
            const Duration(seconds: 2),
            onTimeout: () => false,
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> enterPip({double aspectRatio = 16 / 9}) async {
    try {
      return await _channel.invokeMethod<bool>('enterPip', {'aspectRatio': aspectRatio}).timeout(
            const Duration(seconds: 2),
            onTimeout: () => false,
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// [remux] copies a QuickTime clip (a live photo's) into an MP4 first, which galleries expect.
  static Future<String?> saveVideoToGallery(String path, String name, {bool remux = false}) async {
    if (isLinux) return _saveToPictures(path, name);
    try {
      return await _channel.invokeMethod<String>('saveVideo', {'path': path, 'name': name, 'remux': remux}).timeout(
            const Duration(seconds: 60),
          );
    } catch (_) {
      return null;
    }
  }

  /// Saves a live photo as one Motion Photo JPEG with the clip embedded.
  static Future<String?> saveMotionPhoto(String image, String video, String name) async {
    if (isLinux) return _saveToPictures(image, name);
    try {
      return await _channel.invokeMethod<String>('saveMotionPhoto', {
        'image': image,
        'video': video,
        'name': name,
      }).timeout(const Duration(seconds: 60));
    } catch (_) {
      return null;
    }
  }

  static Future<String?> saveImageToGallery(String path, String name, {String mime = 'image/jpeg'}) async {
    if (isLinux) return _saveToPictures(path, name);
    try {
      return await _channel.invokeMethod<String>('saveImage', {
        'path': path,
        'name': name,
        'mime': mime,
      }).timeout(const Duration(seconds: 60));
    } catch (_) {
      return null;
    }
  }

  /// False only when the native side could not be reached; a disabled system haptics switch still
  /// counts as handled.
  static Future<bool> haptic(String kind) async {
    if (isLinux) return true;
    try {
      await _channel.invokeMethod<bool>('haptic', {'kind': kind});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Null when unknown; callers that save data should treat that as metered.
  static Future<bool?> isMeteredNetwork() async {
    if (isLinux) return false;
    try {
      return await _channel
          .invokeMethod<bool>('isMetered')
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// This window's brightness, 0–1, falling back to the system level when the window follows it.
  static Future<double?> brightness() => _number('brightness');

  /// [value] below 0 hands brightness back to the system.
  static Future<void> setBrightness(double value) => _call('setBrightness', {'value': value});

  /// Media volume, 0–1.
  static Future<double?> volume() => _number('volume');

  static Future<void> setVolume(double value) => _call('setVolume', {'value': value});

  static Future<void> keepScreenOn(bool on) => _call('keepScreenOn', {'on': on});

  /// The device's city, coarsely, for the city picker: null when permission was refused, location is
  /// off, or no fix came in [timeout]. Never asks for a street — the caller only needs the city.
  static Future<({double lat, double lon})?> currentLocation({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      final value = await _channel
          .invokeMethod<Map<Object?, Object?>>('currentLocation')
          .timeout(timeout, onTimeout: () => null);
      final lat = value?['lat'];
      final lon = value?['lon'];
      return lat is num && lon is num ? (lat: lat.toDouble(), lon: lon.toDouble()) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<double?> _number(String method) async {
    try {
      return await _channel.invokeMethod<double>(method).timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _call(String method, Map<String, Object?> arguments) async {
    try {
      await _channel.invokeMethod<bool>(method, arguments).timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  /// Android's API level, read once by [init]; null on HarmonyOS or when the channel failed.
  static int? sdkInt;

  static Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      sdkInt = await _channel.invokeMethod<int>('sdkInt').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  static Future<void> requestPeakRefreshRate() async {
    try {
      await _channel.invokeMethod<double>('peakRefreshRate').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  static bool get _supportsHdr => isAndroid || isOhos || isApple;

  /// Whether this device/display supports HDR rendering (Android 8+ `display.isHdr`, HarmonyOS
  /// `display.hdrFormats`, iOS EDR headroom, macOS XDR/EDR screen). Linux and Windows currently
  /// report false.
  static Future<bool> isHdrSupported() async {
    if (!_supportsHdr) return false;
    try {
      return await _channel
              .invokeMethod<bool>('isHdrSupported')
              .timeout(const Duration(seconds: 2), onTimeout: () => false) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Whether the cached file at [path] carries an HDR Gain Map readable by Android 14+ ImageDecoder,
  /// HarmonyOS `image.ImageSource.getImageInfo().isHdr`, or Apple ImageIO (iOS 17+ / macOS 14+).
  static Future<bool> hasHdrGainmap(String path) async {
    if (!_supportsHdr || path.isEmpty) return false;
    try {
      return await _channel
              .invokeMethod<bool>('hasHdrGainmap', {'path': path})
              .timeout(const Duration(seconds: 5), onTimeout: () => false) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static final Set<Object> _hdrHolders = <Object>{};
  static bool _hdrWindowActive = false;

  /// Requests HDR window color mode (`COLOR_MODE_HDR` on Android, `WIDE_GAMUT` on HarmonyOS)
  /// while [owner] is visible. Reference-counted so nested full-screen viewers (e.g. `VideoPage`
  /// pushed over `ImageViewerPage`) never drop HDR until the last holder releases it.
  /// Apple platforms manage EDR headroom per layer automatically in Core Animation.
  static Future<void> acquireHdr(Object owner) async {
    if (!isAndroid && !isOhos) return;
    _hdrHolders.add(owner);
    if (_hdrWindowActive) return;
    _hdrWindowActive = true;
    await _setHdrMode(true);
  }

  /// Releases [owner]'s hold on HDR window mode, restoring the default color space once none remain.
  static Future<void> releaseHdr(Object owner) async {
    if (!_hdrHolders.remove(owner)) return;
    if (_hdrHolders.isNotEmpty || !_hdrWindowActive) return;
    _hdrWindowActive = false;
    await _setHdrMode(false);
  }

  static Future<void> _setHdrMode(bool enabled) async {
    try {
      await _channel
          .invokeMethod<bool>('setHdrMode', {'enabled': enabled})
          .timeout(const Duration(seconds: 2), onTimeout: () => false);
    } catch (_) {}
  }

  /// Acquires or releases transient Android audio focus (`AUDIOFOCUS_GAIN_TRANSIENT`) so background
  /// music pauses during video/audio playback and automatically resumes when playback stops.
  static Future<bool> setAudioFocus(bool active) async {
    if (!isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('setAudioFocus', {'active': active})
              .timeout(const Duration(seconds: 2), onTimeout: () => false) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system package installer for a downloaded APK inside `TempFiles`.
  /// On Android 8+ when「安装未知应用」is not yet granted, opens that settings page and returns
  /// [ApkInstallResult.permissionRequired] so the caller can keep the APK and prompt a second tap.
  static Future<ApkInstallResult> installApk(String path) async {
    if (!isAndroid) return ApkInstallResult.unsupported;
    try {
      final outcome = await _channel
          .invokeMethod<String>('installApk', {'path': path})
          .timeout(const Duration(seconds: 5), onTimeout: () => 'failed');
      return switch (outcome) {
        'started' => ApkInstallResult.started,
        'permission' => ApkInstallResult.permissionRequired,
        'unsupported' => ApkInstallResult.unsupported,
        _ => ApkInstallResult.failed,
      };
    } catch (_) {
      return ApkInstallResult.failed;
    }
  }

  /// Signs [info] with the bundled Android `libwbutil.so` (`newCalculateS`); null on non-Android
  /// platforms or unsupported ABIs.
  static Future<String?> weiboSign(String info) async {
    if (!isAndroid) return null;
    try {
      return await _channel
          .invokeMethod<String>('weiboSign', {'info': info})
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// Returns `libwbutil.so`'s `getIValue` parameter; null on non-Android platforms or unsupported ABIs.
  static Future<String?> weiboI() async {
    if (!isAndroid) return null;
    try {
      return await _channel
          .invokeMethod<String>('weiboI')
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// Computes `libwbutil.so`'s `cum` signature for [unsignedPath] (e.g. `/2/account/login?...`).
  static Future<String?> weiboCum(String unsignedPath) async {
    if (!isAndroid) return null;
    try {
      return await _channel
          .invokeMethod<String>('weiboCum', {'path': unsignedPath})
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// Android device metadata used by `api.weibo.cn/2/guest/login` & `account/login`; null on
  /// non-Android platforms.
  static Future<Map<String, Object?>?> clientDeviceInfo() async {
    if (!isAndroid) return null;
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('clientDeviceInfo')
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (raw == null) return null;
      return {for (final entry in raw.entries) if (entry.key is String) entry.key as String: entry.value};
    } catch (_) {
      return null;
    }
  }

  /// Linux has no gallery API: saves go to `~/Pictures/INF`, the desktop equivalent users expect.
  static Future<String?> _saveToPictures(String path, String name) async {
    try {
      final source = File(path);
      if (!await source.exists()) return null;
      var base = Platform.environment['HOME'];
      if (base == null || base.isEmpty) base = (await getApplicationDocumentsDirectory()).path;
      final dir = Directory('$base/Pictures/INF');
      await dir.create(recursive: true);
      final safe = name.replaceAll(RegExp(r'[/\\]'), '_');
      final target = File('${dir.path}/${safe.isEmpty ? source.uri.pathSegments.last : safe}');
      await source.copy(target.path);
      return target.path;
    } catch (_) {
      return null;
    }
  }

  /// Hands an http(s) link to the desktop's default handler. App-only schemes (`sinaweibo:`,
  /// `intent:`) have no Linux handler and come back false.
  static Future<bool> _openOnLinux(String url) async {
    try {
      final result = await Process.run('xdg-open', [url]).timeout(const Duration(seconds: 8));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Turns the `name=value; Domain=…; Path=…; Secure` strings used by [CookieVault] and
  /// `clearAuthCookies` into the separate fields WebKitGTK's cookie manager takes.
  static WebViewCookie _cookieFromSetCookie(String raw, Uri url) {
    final parts = raw.split(';');
    final first = parts.first.trim();
    final equals = first.indexOf('=');
    if (equals <= 0) throw const FormatException('Cookie has no name.');
    final name = first.substring(0, equals).trim();
    final value = first.substring(equals + 1).trim();
    String? domain;
    var path = '/';
    bool? secure;
    bool? httpOnly;
    WebViewCookieSameSite? sameSite;
    DateTime? expires;
    for (final part in parts.skip(1)) {
      final attribute = part.trim();
      if (attribute.isEmpty) continue;
      final at = attribute.indexOf('=');
      final key = (at < 0 ? attribute : attribute.substring(0, at)).trim().toLowerCase();
      final val = at < 0 ? '' : attribute.substring(at + 1).trim();
      switch (key) {
        case 'domain':
          if (val.isNotEmpty) domain = val;
        case 'path':
          if (val.isNotEmpty) path = val;
        case 'secure':
          secure = true;
        case 'httponly':
          httpOnly = true;
        case 'samesite':
          sameSite = switch (val.toLowerCase()) {
            'none' => WebViewCookieSameSite.none,
            'strict' => WebViewCookieSameSite.strict,
            'lax' => WebViewCookieSameSite.lax,
            _ => null,
          };
        case 'max-age':
          final seconds = int.tryParse(val);
          if (seconds != null) expires = DateTime.now().toUtc().add(Duration(seconds: seconds));
        case 'expires':
          try {
            expires = HttpDate.parse(val).toUtc();
          } catch (_) {}
      }
    }
    return WebViewCookie(
      name: name,
      value: value,
      domain: domain ?? url.host,
      path: path,
      expires: expires,
      isSecure: secure ?? url.scheme == 'https',
      isHttpOnly: httpOnly,
      sameSite: sameSite,
    );
  }
}
