#ifndef RUNNER_NATIVE_CHANNEL_H_
#define RUNNER_NATIVE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>
#include <vector>

// Windows side of `app.inf.flutter/native`, mirroring MainActivity.kt (Android),
// NativePlugin.ets (HarmonyOS), and NativeChannel.swift (macOS).
//
// Cookies and WebView2 UA are handled in Dart via webview_all_windows (same
// split as Linux's webview_all_linux); this channel covers deep-link intake,
// opening external URLs, saving media to Pictures\INF, and safe defaults for
// mobile-only methods.
class NativeChannel {
 public:
  explicit NativeChannel(flutter::BinaryMessenger* messenger);
  ~NativeChannel();

  // Scans startup command-line arguments for an incoming `inf://open?url=...`
  // or Weibo link to hand back once on `takeLink`.
  static void CaptureArgs(const std::vector<std::string>& args);

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_NATIVE_CHANNEL_H_
