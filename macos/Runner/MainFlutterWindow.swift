import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  private let singleImageSaveDirectory = SingleImageSaveDirectory()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController.init()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let directoryChannel = FlutterMethodChannel(
      name: "jhentai/single_image_save_directory",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    directoryChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "window_unavailable", message: nil, details: nil))
        return
      }

      func sendError(_ error: Error) {
        result(FlutterError(code: "single_image_save_directory", message: error.localizedDescription, details: nil))
      }

      switch call.method {
      case "restore":
        do {
          result(try self.singleImageSaveDirectory.restore())
        } catch {
          sendError(error)
        }
      case "choose":
        self.singleImageSaveDirectory.choose(for: self) { selection in
          switch selection {
          case .success(let path): result(path)
          case .failure(let error): sendError(error)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
  
  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
      super.order(place, relativeTo: otherWin)
      hiddenWindowAtLaunch()
   }
}
