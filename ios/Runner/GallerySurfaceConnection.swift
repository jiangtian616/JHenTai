import Flutter

/// Connects a gallery surface either to its platform view channel or to a native controller.
final class JHGallerySurfaceConnection {
  typealias Action = (_ method: String, _ arguments: Any?, _ completion: FlutterResult?) -> Void

  private let channel: FlutterMethodChannel?
  private let action: Action?

  var isLocal: Bool { channel == nil }

  init(name: String, messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    action = nil
  }

  init(action: @escaping Action) {
    channel = nil
    self.action = action
  }

  func send(_ method: String, arguments: Any?, result: FlutterResult? = nil) {
    if let channel {
      if let result {
        channel.invokeMethod(method, arguments: arguments, result: result)
      } else {
        channel.invokeMethod(method, arguments: arguments)
      }
    } else {
      action?(method, arguments, result)
    }
  }

  func receive(_ handler: FlutterMethodCallHandler?) {
    channel?.setMethodCallHandler(handler)
  }
}
