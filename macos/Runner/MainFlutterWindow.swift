import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let nativeChannel = NativeChannel()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = NSRect(x: 0, y: 0, width: 1180, height: 780)
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 420, height: 600)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    nativeChannel.register(with: flutterViewController.registrar(forPlugin: "InfNative").messenger)

    super.awakeFromNib()
  }
}
