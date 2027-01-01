import Flutter
import ImageIO
import UIKit

/// Native iOS UIImageView backed by ImageIO HDR decoding and UIKit's `preferredImageDynamicRange`
/// so ISO 21496-1 / Apple Gain Map images render with full EDR headroom on HDR displays,
/// bypassing Flutter's SDR texture compositor.
///
/// The container stays full-viewport and positions the inner imageView from Dart's physical-pixel
/// rect, keeping zoom, pan, long-image scroll, and dismiss drags aligned without dual-layer jitter.
final class HdrImageViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    let params = args as? [String: Any] ?? [:]
    let path = params["path"] as? String ?? ""
    let fit = params["fit"] as? String ?? "contain"
    let topAligned = params["topAligned"] as? Bool ?? false
    let maxWidth = (params["maxWidth"] as? NSNumber)?.intValue ?? 0
    let initialRect = HdrImageView.parseRect(params["rect"])
    return HdrImageView(
      frame: frame,
      viewId: viewId,
      messenger: messenger,
      path: path,
      fit: fit,
      topAligned: topAligned,
      maxWidth: maxWidth,
      initialRect: initialRect
    )
  }
}

final class HdrImageView: NSObject, FlutterPlatformView {
  static let viewType = "app.inf.flutter/hdr_image"
  private static let decodeQueue = DispatchQueue(label: "app.inf.flutter.hdr-image", qos: .userInitiated)

  private let channel: FlutterMethodChannel
  private let container: LayoutContainerView
  private let imageView = UIImageView()
  private let fit: String
  private let topAligned: Bool
  private var dstRect: [Double]?
  private var imageSize: CGSize = .zero
  private var disposed = false

  init(
    frame: CGRect,
    viewId: Int64,
    messenger: FlutterBinaryMessenger,
    path: String,
    fit: String,
    topAligned: Bool,
    maxWidth: Int,
    initialRect: [Double]?
  ) {
    self.channel = FlutterMethodChannel(name: "\(Self.viewType)_\(viewId)", binaryMessenger: messenger)
    self.container = LayoutContainerView(frame: frame)
    self.fit = fit
    self.topAligned = topAligned
    self.dstRect = initialRect
    super.init()

    container.clipsToBounds = true
    container.backgroundColor = .clear
    container.isUserInteractionEnabled = false

    imageView.contentMode = .scaleToFill
    imageView.backgroundColor = .clear
    imageView.isUserInteractionEnabled = false
    if #available(iOS 17.0, *) {
      imageView.preferredImageDynamicRange = .high
    }
    container.addSubview(imageView)

    container.onLayout = { [weak self] in
      self?.applyLayout()
    }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "setRect":
        if let rect = Self.parseRect(call.arguments) {
          self.dstRect = rect
          self.applyLayout()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    guard !path.isEmpty, #available(iOS 17.0, *) else { return }
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else { return }
    Self.decodeQueue.async { [weak self] in
      self?.decodeAndShow(url: url, maxWidth: maxWidth)
    }
  }

  func view() -> UIView {
    container
  }

  deinit {
    disposed = true
    channel.setMethodCallHandler(nil)
  }

  @available(iOS 17.0, *)
  private func decodeAndShow(url: URL, maxWidth: Int) {
    guard !disposed else { return }
    guard let cgImage = Self.decodeHdrImage(url: url, maxWidth: maxWidth) else { return }
    let image = UIImage(cgImage: cgImage)
    let size = CGSize(width: cgImage.width, height: cgImage.height)
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.disposed else { return }
      self.imageSize = size
      self.imageView.image = image
      self.imageView.preferredImageDynamicRange = .high
      self.applyLayout()
      self.channel.invokeMethod("onReady", arguments: nil)
    }
  }

  private func applyLayout() {
    let dw = imageSize.width
    let dh = imageSize.height
    guard dw > 0, dh > 0 else { return }

    let scaleFactor = container.window?.screen.scale
      ?? (container.traitCollection.displayScale > 0 ? container.traitCollection.displayScale : UIScreen.main.scale)
    let dstX: CGFloat
    let dstY: CGFloat
    let dstW: CGFloat
    let dstH: CGFloat
    if let rect = dstRect, rect.count == 4, scaleFactor > 0 {
      dstX = CGFloat(rect[0]) / scaleFactor
      dstY = CGFloat(rect[1]) / scaleFactor
      dstW = CGFloat(rect[2]) / scaleFactor
      dstH = CGFloat(rect[3]) / scaleFactor
    } else {
      let bounds = container.bounds
      guard bounds.width > 0, bounds.height > 0 else { return }
      dstX = 0
      dstY = 0
      dstW = bounds.width
      dstH = bounds.height
    }
    guard dstW > 0, dstH > 0 else { return }

    let scale = (fit == "cover") ? max(dstW / dw, dstH / dh) : min(dstW / dw, dstH / dh)
    let drawW = dw * scale
    let drawH = dh * scale
    let dx = dstX + (dstW - drawW) * 0.5
    // Match Flutter SmartImage's Alignment.topCenter for cover / long top-aligned images.
    let dy = (topAligned || fit == "cover") ? dstY : dstY + (dstH - drawH) * 0.5
    imageView.frame = CGRect(x: dx, y: dy, width: drawW, height: drawH)
  }

  // MARK: - Shared Helpers

  static func isHdrSupported() -> Bool {
    guard #available(iOS 16.0, *) else { return false }
    let screen = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first?
      .screen ?? UIScreen.main
    return screen.potentialEDRHeadroom > 1.0
  }

  private static let isoGainMapMarker = Data("urn:iso:std:iso:ts:21496".utf8)
  private static let hdrgmMarker = Data("hdrgm:".utf8)
  private static let appleHdrMarker = Data("HDRGainMap".utf8)
  private static let mpfMarker = Data([0x4D, 0x50, 0x46, 0x00]) // "MPF\0"

  static func hasGainmapFile(atPath path: String) -> Bool {
    // UIImageView.preferredImageDynamicRange requires iOS 17+.
    guard #available(iOS 17.0, *) else { return false }
    let url = URL(fileURLWithPath: path)
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
          let fileSize = attrs[.size] as? NSNumber
    else { return false }
    let length = fileSize.int64Value
    guard length > 4, length <= 64 * 1024 * 1024 else { return false }

    if let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
       bytes.count > 2, bytes[0] == 0xFF, bytes[1] == 0xD8 {
      let hasMarker = bytes.range(of: isoGainMapMarker) != nil
        || bytes.range(of: hdrgmMarker) != nil
        || bytes.range(of: appleHdrMarker) != nil
      if !hasMarker && bytes.range(of: mpfMarker) == nil {
        return false
      }
    }

    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
    if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
      return true
    }
    if #available(iOS 18.0, *),
       CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil {
      return true
    }
    return false
  }

  @available(iOS 17.0, *)
  private static func decodeHdrImage(url: URL, maxWidth: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    var width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
    var height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
    if let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
       (5...8).contains(orientation) {
      swap(&width, &height)
    }

    var options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceDecodeRequest: kCGImageSourceDecodeToHDR,
    ]
    if width > 0, height > 0 {
      var scale = 1.0
      if maxWidth > 0, width > Double(maxWidth) {
        scale = Double(maxWidth) / width
      }
      let maxTex = 16384.0 * 0.95
      scale = min(scale, min(maxTex / width, maxTex / height))
      let maxSide = max(1, Int(floor(max(width, height) * scale)))
      options[kCGImageSourceThumbnailMaxPixelSize] = maxSide
    } else if maxWidth > 0 {
      options[kCGImageSourceThumbnailMaxPixelSize] = maxWidth
    }

    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }

  static func parseRect(_ arg: Any?) -> [Double]? {
    if let typed = arg as? FlutterStandardTypedData, typed.type == .float64 {
      let count = typed.elementCount
      guard count == 4 else { return nil }
      return typed.data.withUnsafeBytes { raw -> [Double] in
        let buffer = raw.bindMemory(to: Double.self)
        return Array(buffer.prefix(4))
      }
    }
    if let list = arg as? [NSNumber], list.count == 4 {
      return list.map(\.doubleValue)
    }
    if let list = arg as? [Double], list.count == 4 {
      return list
    }
    return nil
  }
}

private final class LayoutContainerView: UIView {
  var onLayout: (() -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    onLayout?()
  }
}
