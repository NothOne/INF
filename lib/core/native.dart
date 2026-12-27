import 'dart:io';

import 'package:flutter/services.dart';

/// Outcome of handing a downloaded APK to the system package installer.
enum ApkInstallResult { started, permissionRequired, unsupported, failed }

/// Bridge to the tiny native layer in MainActivity (on HarmonyOS, `NativePlugin.ets`): the WebView
/// cookie store, its user agent, and the display's peak refresh rate.
class Native {
  static const MethodChannel _channel = MethodChannel('app.inf.flutter/native');

  /// HarmonyOS NEXT, under the OpenHarmony Flutter fork. Compared by name so the stock SDK, whose
  /// `Platform` has no `isOhos`, still builds this file.
  static final bool isOhos = Platform.operatingSystem == 'ohos';

  /// The system share panel, for platforms share_plus does not cover. One of [text] or [path].
  static Future<void> share({String? text, String? path, String? mime}) =>
      _call('share', {'text': text, 'path': path, 'mime': mime});

  /// Null when the cookie store did not answer in [timeout], which is not the same as no cookies.
  static Future<String?> getCookies([
    String url = 'https://m.weibo.cn/',
    Duration timeout = const Duration(seconds: 2),
  ]) async {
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
    try {
      await _channel
          .invokeMethod<bool>('setCookie', {'url': url, 'value': value})
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  static Future<void> clearCookies() async {
    try {
      await _channel.invokeMethod<bool>('clearCookies').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  /// Remove only the signed-in session cookies, keeping visitor/SSO cookies
  /// required by the Sina crossdomain login chain.
  static Future<void> clearAuthCookies() async {
    try {
      await _channel.invokeMethod<bool>('clearAuthCookies').timeout(const Duration(seconds: 2), onTimeout: () => null);
    } catch (_) {}
  }

  static Future<String?> userAgent() async {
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
    try {
      await _channel.invokeMethod<bool>('haptic', {'kind': kind});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Null when unknown; callers that save data should treat that as metered.
  static Future<bool?> isMeteredNetwork() async {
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

  /// Whether this device/display supports HDR rendering (Android 8+ `display.isHdr`).
  /// HarmonyOS currently reports false.
  static Future<bool> isHdrSupported() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel
              .invokeMethod<bool>('isHdrSupported')
              .timeout(const Duration(seconds: 2), onTimeout: () => false) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Whether the cached file at [path] carries an HDR Gain Map readable by Android 14+ ImageDecoder.
  static Future<bool> hasHdrGainmap(String path) async {
    if (!Platform.isAndroid || path.isEmpty) return false;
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

  /// Requests `COLOR_MODE_HDR` for the window while [owner] is visible. Reference-counted so
  /// nested full-screen viewers (e.g. `VideoPage` pushed over `ImageViewerPage`) never drop HDR
  /// until the last holder releases it.
  static Future<void> acquireHdr(Object owner) async {
    if (!Platform.isAndroid) return;
    _hdrHolders.add(owner);
    if (_hdrWindowActive) return;
    _hdrWindowActive = true;
    await _setHdrMode(true);
  }

  /// Releases [owner]'s hold on `COLOR_MODE_HDR`, restoring `COLOR_MODE_DEFAULT` once none remain.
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
    if (isOhos) return false;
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
    if (isOhos) return ApkInstallResult.unsupported;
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

  /// Signs [info] with the bundled Android `libwbutil.so` (`newCalculateS`); null on HarmonyOS
  /// or unsupported ABIs.
  static Future<String?> weiboSign(String info) async {
    if (isOhos) return null;
    try {
      return await _channel
          .invokeMethod<String>('weiboSign', {'info': info})
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// Returns `libwbutil.so`'s `getIValue` parameter; null on HarmonyOS or unsupported ABIs.
  static Future<String?> weiboI() async {
    if (isOhos) return null;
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
    if (isOhos) return null;
    try {
      return await _channel
          .invokeMethod<String>('weiboCum', {'path': unsignedPath})
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// Android device metadata used by `api.weibo.cn/2/guest/login` & `account/login`; null on HarmonyOS.
  static Future<Map<String, Object?>?> clientDeviceInfo() async {
    if (isOhos) return null;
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
}