import Flutter
import Photos
import UIKit
import WebKit

/// iOS side of `app.inf.flutter/native`, mirroring MainActivity.kt (Android) and NativePlugin.ets
/// (HarmonyOS). Implements P0 (WKHTTPCookieStore bridge) and P1 (UA, external URLs, incoming deep
/// links, saving images/videos/live photos to Photos).
final class NativeChannel {
  static let channelName = "app.inf.flutter/native"

  private static let authHosts: [String: String] = [
    "m.weibo.cn": ".weibo.cn",
    "weibo.com": ".weibo.com",
    "passport.weibo.com": ".passport.weibo.com",
    "passport.weibo.cn": ".weibo.cn",
    "login.sina.com.cn": ".sina.com.cn",
    "passport.sina.cn": ".sina.cn",
  ]
  private static let authNames: Set<String> = [
    "SUB", "SUBP", "ALF", "ALC", "SRF", "SRT", "SSOLoginState", "MLOGIN", "SCF",
  ]
  private static let defaultUrl = "https://m.weibo.cn/"

  /// Incoming link (`inf://open?url=…` or Weibo URL) waiting for Dart's `takeLink`.
  private static var pendingLink: String?

  private var cachedUserAgent: String?
  private var probeWebView: WKWebView?
  private var channel: FlutterMethodChannel?

  static func capture(url: URL?) {
    guard let url else { return }
    if let extracted = extractLink(from: url) {
      pendingLink = extracted
    }
  }

  private static func extractLink(from url: URL) -> String? {
    let scheme = url.scheme?.lowercased() ?? ""
    switch scheme {
    case "inf":
      guard url.host?.lowercased() == "open",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let value = components.queryItems?.first(where: { $0.name == "url" })?.value,
            !value.isEmpty
      else { return nil }
      return value
    case "http", "https", "sinaweibo":
      return url.absoluteString
    default:
      return nil
    }
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let methodChannel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = methodChannel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "takeLink":
      result(Self.pendingLink)
      Self.pendingLink = nil

    case "getCookies":
      let rawUrl = (args?["url"] as? String) ?? Self.defaultUrl
      getCookies(for: rawUrl, result: result)

    case "setCookie":
      let rawUrl = (args?["url"] as? String) ?? Self.defaultUrl
      let value = (args?["value"] as? String) ?? ""
      setCookie(value, for: rawUrl, result: result)

    case "clearCookies":
      clearCookies(result: result)

    case "clearAuthCookies":
      clearAuthCookies(result: result)

    case "userAgent":
      fetchUserAgent(result: result)

    case "openUrl":
      guard let rawUrl = args?["url"] as? String, !rawUrl.isEmpty,
            let url = URL(string: rawUrl)
      else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { success in
        result(success)
      }

    case "saveImage":
      guard let path = args?["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "save_image", message: "missing path", details: nil))
        return
      }
      saveImageToPhotos(path: path, result: result)

    case "saveVideo":
      guard let path = args?["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "save_video", message: "missing path", details: nil))
        return
      }
      saveVideoToPhotos(path: path, result: result)

    case "saveMotionPhoto":
      guard let image = args?["image"] as? String, !image.isEmpty,
            let video = args?["video"] as? String, !video.isEmpty
      else {
        result(FlutterError(code: "save_motion_photo", message: "missing path", details: nil))
        return
      }
      saveMotionPhotoToPhotos(imagePath: image, videoPath: video, result: result)

    case "keepScreenOn":
      let on = (args?["on"] as? Bool) == true
      UIApplication.shared.isIdleTimerDisabled = on
      result(true)

    case "haptic":
      // Let Dart fall back to Flutter's built-in HapticFeedback (Taptic Engine).
      result(false)

    case "isHdrSupported":
      result(HdrImageView.isHdrSupported())

    case "setHdrMode":
      // Core Animation automatically manages EDR headroom per layer on iOS.
      result(true)

    case "hasHdrGainmap":
      guard let path = args?["path"] as? String, !path.isEmpty else {
        result(false)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let has = HdrImageView.hasGainmapFile(atPath: path)
        DispatchQueue.main.async { result(has) }
      }

    case "openDefaultLinkSettings", "isPipAvailable", "enterPip",
         "setAudioFocus", "setVolume":
      result(false)

    case "installApk":
      result("unsupported")

    case "sdkInt", "brightness", "volume", "currentLocation", "peakRefreshRate",
         "isMetered", "weiboSign", "weiboI", "weiboCum", "clientDeviceInfo":
      result(nil)

    case "setBrightness", "share":
      result(true)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - WKHTTPCookieStore (P0)

  private var cookieStore: WKHTTPCookieStore {
    WKWebsiteDataStore.default().httpCookieStore
  }

  private func getCookies(for rawUrl: String, result: @escaping FlutterResult) {
    guard let url = URL(string: rawUrl) else {
      result("")
      return
    }
    cookieStore.getAllCookies { cookies in
      let now = Date()
      let matching = cookies.filter { cookie in
        Self.cookieMatches(cookie, url: url, now: now)
      }
      let header = matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
      DispatchQueue.main.async {
        result(header)
      }
    }
  }

  private func setCookie(_ header: String, for rawUrl: String, result: @escaping FlutterResult) {
    let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let url = URL(string: rawUrl) else {
      result(false)
      return
    }
    var cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": trimmed], for: url)
    if cookies.isEmpty, let fallback = Self.parseCookie(trimmed, url: url) {
      cookies = [fallback]
    }
    guard !cookies.isEmpty else {
      result(false)
      return
    }
    let store = cookieStore
    let group = DispatchGroup()
    let now = Date()
    for cookie in cookies {
      group.enter()
      if let expires = cookie.expiresDate, expires <= now {
        store.delete(cookie) { group.leave() }
      } else {
        store.setCookie(cookie) { group.leave() }
      }
    }
    group.notify(queue: .main) {
      result(true)
    }
  }

  private func clearCookies(result: @escaping FlutterResult) {
    let store = cookieStore
    store.getAllCookies { cookies in
      let group = DispatchGroup()
      for cookie in cookies {
        group.enter()
        store.delete(cookie) { group.leave() }
      }
      group.notify(queue: .main) {
        result(true)
      }
    }
  }

  private func clearAuthCookies(result: @escaping FlutterResult) {
    let targetDomains = Set(Self.authHosts.keys).union(Self.authHosts.values)
    let store = cookieStore
    store.getAllCookies { cookies in
      let group = DispatchGroup()
      for cookie in cookies {
        let domain = cookie.domain.lowercased()
        let matchesDomain = targetDomains.contains { target in
          let lower = target.lowercased()
          return domain == lower || domain == "." + lower || lower == "." + domain
        }
        if matchesDomain && Self.authNames.contains(cookie.name) {
          group.enter()
          store.delete(cookie) { group.leave() }
        }
      }
      group.notify(queue: .main) {
        result(true)
      }
    }
  }

  private static func cookieMatches(_ cookie: HTTPCookie, url: URL, now: Date) -> Bool {
    if let expires = cookie.expiresDate, expires <= now {
      return false
    }
    if cookie.isSecure && url.scheme?.lowercased() != "https" {
      return false
    }
    guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
    let cookieDomain = cookie.domain.lowercased()
    let domainMatches: Bool
    if cookieDomain.hasPrefix(".") {
      let bare = String(cookieDomain.dropFirst())
      domainMatches = host == bare || host.hasSuffix(cookieDomain)
    } else {
      domainMatches = host == cookieDomain
    }
    guard domainMatches else { return false }

    let urlPath = url.path.isEmpty ? "/" : url.path
    let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
    if urlPath == cookiePath { return true }
    if cookiePath.hasSuffix("/") {
      return urlPath.hasPrefix(cookiePath)
    }
    return urlPath.hasPrefix(cookiePath + "/")
  }

  private static func parseCookie(_ raw: String, url: URL) -> HTTPCookie? {
    let parts = raw.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let first = parts.first, let eq = first.firstIndex(of: "=") else { return nil }
    let name = String(first[..<eq]).trimmingCharacters(in: .whitespaces)
    let value = String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty, let host = url.host else { return nil }

    var props: [HTTPCookiePropertyKey: Any] = [
      .name: name,
      .value: value,
      .domain: host,
      .path: "/",
    ]
    if url.scheme?.lowercased() == "https" {
      props[.secure] = "TRUE"
    }
    for attr in parts.dropFirst() where !attr.isEmpty {
      let kv = attr.split(separator: "=", maxSplits: 1)
      let key = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
      let val = kv.count > 1 ? kv[1].trimmingCharacters(in: .whitespaces) : ""
      switch key {
      case "domain":
        if !val.isEmpty { props[.domain] = val }
      case "path":
        if !val.isEmpty { props[.path] = val }
      case "secure":
        props[.secure] = "TRUE"
      case "max-age":
        if let seconds = Double(val) {
          props[.expires] = Date(timeIntervalSinceNow: seconds)
        }
      case "expires":
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd-MMM-yy HH:mm:ss zzz"] {
          formatter.dateFormat = format
          if let date = formatter.date(from: val) {
            props[.expires] = date
            break
          }
        }
      default:
        break
      }
    }
    return HTTPCookie(properties: props)
  }

  // MARK: - User Agent (P1)

  private func fetchUserAgent(result: @escaping FlutterResult) {
    if let cached = cachedUserAgent {
      result(cached)
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        result(nil)
        return
      }
      let webView = WKWebView(frame: .zero)
      self.probeWebView = webView
      webView.evaluateJavaScript("navigator.userAgent") { [weak self] value, _ in
        let ua = value as? String
        if let ua, !ua.isEmpty {
          self?.cachedUserAgent = ua
        }
        self?.probeWebView = nil
        result(ua)
      }
    }
  }

  // MARK: - Photos Library (P1)

  private func requestAddOnlyPhotos(_ completion: @escaping (Bool) -> Void) {
    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .authorized || status == .limited {
      completion(true)
      return
    }
    if status == .notDetermined {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { next in
        DispatchQueue.main.async {
          completion(next == .authorized || next == .limited)
        }
      }
      return
    }
    completion(false)
  }

  private func saveImageToPhotos(path: String, result: @escaping FlutterResult) {
    let fileUrl = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else {
      result(FlutterError(code: "save_image", message: "missing file", details: nil))
      return
    }
    requestAddOnlyPhotos { granted in
      guard granted else {
        result(nil)
        return
      }
      PHPhotoLibrary.shared().performChanges({
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, fileURL: fileUrl, options: nil)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result("相册/\(fileUrl.lastPathComponent)")
          } else {
            result(FlutterError(code: "save_image", message: error?.localizedDescription, details: nil))
          }
        }
      }
    }
  }

  private func saveVideoToPhotos(path: String, result: @escaping FlutterResult) {
    let fileUrl = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else {
      result(FlutterError(code: "save_video", message: "missing file", details: nil))
      return
    }
    requestAddOnlyPhotos { granted in
      guard granted else {
        result(nil)
        return
      }
      PHPhotoLibrary.shared().performChanges({
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .video, fileURL: fileUrl, options: nil)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result("相册/\(fileUrl.lastPathComponent)")
          } else {
            result(FlutterError(code: "save_video", message: error?.localizedDescription, details: nil))
          }
        }
      }
    }
  }

  private func saveMotionPhotoToPhotos(
    imagePath: String,
    videoPath: String,
    result: @escaping FlutterResult
  ) {
    let imageUrl = URL(fileURLWithPath: imagePath)
    let videoUrl = URL(fileURLWithPath: videoPath)
    guard FileManager.default.fileExists(atPath: imagePath),
          FileManager.default.fileExists(atPath: videoPath)
    else {
      saveImageToPhotos(path: imagePath, result: result)
      return
    }
    requestAddOnlyPhotos { [weak self] granted in
      guard granted else {
        result(nil)
        return
      }
      PHPhotoLibrary.shared().performChanges({
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, fileURL: imageUrl, options: nil)
        request.addResource(with: .pairedVideo, fileURL: videoUrl, options: nil)
      }) { success, _ in
        DispatchQueue.main.async {
          if success {
            result("相册/\(imageUrl.lastPathComponent)")
          } else {
            // Weibo's live clips may lack Apple's AssetIdentifier pairing metadata; save still image instead.
            self?.saveImageToPhotos(path: imagePath, result: result)
          }
        }
      }
    }
  }
}
