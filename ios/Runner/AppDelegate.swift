import Flutter
import UIKit
import Darwin

/// Only the verified Duo model receives its device-specific toolbar calibration.
/// Keep normal layout selection based on the current window's available space.
enum JHDeviceIdentity {
  static func isDuo(modelIdentifier: String) -> Bool {
    modelIdentifier == "iPhone19,4"
  }

  static let modelIdentifier: String = {
    #if targetEnvironment(simulator)
    return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
    #else
    var system = utsname()
    guard uname(&system) == 0 else { return "" }
    return withUnsafeBytes(of: &system.machine) { bytes in
      String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
    #endif
  }()
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if #available(iOS 26.0, *),
       let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "JHGlassHeader") {
      registrar.register(JHHeaderViewFactory(messenger: registrar.messenger(), menu: false), withId: "jhentai/title_backdrop")
      registrar.register(JHHeaderViewFactory(messenger: registrar.messenger(), menu: true), withId: "jhentai/glass_menu")
      registrar.register(JHSoftDetailFactory(messenger: registrar.messenger()), withId: "jhentai/soft_detail")
      registrar.register(JHNativeMenuFactory(messenger: registrar.messenger()), withId: "jhentai/native_menu")
      registrar.register(JHNativeGalleryListFactory(messenger: registrar.messenger()), withId: "jhentai/gallery_list")
    }
  }
}

@available(iOS 26.0, *)
private final class JHHeaderViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  private let menu: Bool

  init(messenger: FlutterBinaryMessenger, menu: Bool) {
    self.messenger = messenger
    self.menu = menu
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    if menu {
      return JHGlassMenuView(frame: frame, id: id, args: args as? [String: Any] ?? [:], messenger: messenger)
    }
    return JHTitleBackdropView(frame: frame, id: id, dark: args as? Bool ?? false, messenger: messenger)
  }
}

@available(iOS 26.0, *)
private final class JHGlassMenuView: NSObject, FlutterPlatformView {
  private let button: UIButton
  private let channel: FlutterMethodChannel

  init(frame: CGRect, id: Int64, args: [String: Any], messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "jhentai/glass_menu/\(id)", binaryMessenger: messenger)
    self.channel = channel
    var config = UIButton.Configuration.glass()
    config.image = jhToolbarImage(["symbol": "line.3.horizontal", "icon": args["icon"] as Any], size: 17, matchSymbolSize: true)
    config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    config.contentInsets = .zero
    button = UIButton(configuration: config, primaryAction: UIAction { _ in
      channel.invokeMethod("tap", arguments: nil)
    })
    super.init()
    button.frame = frame
    button.overrideUserInterfaceStyle = args["dark"] as? Bool == true ? .dark : .light
    button.accessibilityIdentifier = "jhentai.leftMenu"
    button.accessibilityLabel = args["label"] as? String
    button.tintColor = jhDetailColor(args["tint"])
    channel.setMethodCallHandler { [weak button] call, result in
      guard call.method == "setTint" else { result(FlutterMethodNotImplemented); return }
      button?.tintColor = jhDetailColor(call.arguments)
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { button }
}

final class JHTitleBackdropSurface: UIVisualEffectView {
  private let gradient = CAGradientLayer()
  var progress: CGFloat = 0 {
    didSet {
      guard oldValue != progress else { return }
      refresh()
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
                                             name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
      refresh()
    } else {
      NotificationCenter.default.removeObserver(self)
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    gradient.frame = bounds
  }

  @objc private func accessibilityChanged() { refresh() }

  private func refresh() {
    let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
    let strength = UIAccessibility.isReduceMotionEnabled && progress > 0 ? 1 : progress
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gradient.colors = [
      UIColor.black.withAlphaComponent(strength).cgColor,
      UIColor.black.withAlphaComponent(strength * 0.98).cgColor,
      UIColor.black.withAlphaComponent(strength * 0.82).cgColor,
      UIColor.black.withAlphaComponent(strength * 0.42).cgColor,
      UIColor.black.withAlphaComponent(strength * 0.12).cgColor, UIColor.clear.cgColor,
    ]
    gradient.locations = [0, 0.34, 0.55, 0.73, 0.88, 1]
    layer.mask = reduceTransparency ? nil : gradient
    let showEffect = strength > 0 && !reduceTransparency
    if showEffect != (effect != nil) { effect = showEffect ? UIBlurEffect(style: .systemUltraThinMaterial) : nil }
    backgroundColor = strength > 0 && reduceTransparency ? .systemBackground : .clear
    CATransaction.commit()
  }
}

private final class JHTitleBackdropView: NSObject, FlutterPlatformView {
  private let surface = JHTitleBackdropSurface(effect: nil)
  private let channel: FlutterMethodChannel

  init(frame: CGRect, id: Int64, dark: Bool, messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "jhentai/title_backdrop/\(id)", binaryMessenger: messenger)
    super.init()
    surface.frame = frame
    surface.overrideUserInterfaceStyle = dark ? .dark : .light
    surface.isUserInteractionEnabled = false
    surface.accessibilityElementsHidden = true
    channel.setMethodCallHandler { [weak surface] call, result in
      guard call.method == "setEdgeProgress", let progress = call.arguments as? NSNumber else {
        result(FlutterMethodNotImplemented)
        return
      }
      surface?.progress = max(0, min(1, CGFloat(truncating: progress)))
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { surface }
}

class JHSceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    if FlutterSceneDelegate.instancesRespond(to: #selector(UISceneDelegate.scene(_:willConnectTo:options:))) {
      super.scene(scene, willConnectTo: session, options: connectionOptions)
    }
    if #available(iOS 27.1, *),
       JHDeviceIdentity.isDuo(modelIdentifier: JHDeviceIdentity.modelIdentifier),
       let window, let flutter = window.rootViewController as? JHFlutterViewController {
      let rail = JHSystemRailController(flutter: flutter)
      window.rootViewController = rail
      rail.attachFlutter()
    }
  }
}

@available(iOS 27.1, *)
private final class JHSystemRailController: UIViewController, UITabBarControllerDelegate, UIGestureRecognizerDelegate {
  private let flutter: JHFlutterViewController
  private let bars = JHBarTabs()
  private let channel: FlutterMethodChannel
  private let chrome = JHChromeSurface()
  private lazy var returnButton = makeReturnButton()
  private lazy var searchButton = makeSearchButton()
  private lazy var moreButton = makeMoreButton()
  private var returnAction: [String: Any] = [:]
  private var returnVisible = false
  private var returnFits = true
  private var standaloneMore = false
  private var searchActive = false
  private var moreSymbol = "ellipsis"
  private var navigationGroupTop: CGFloat?
  private var stacks: [JHBarNavigation] = []
  private var normalTabs: [UITab] = []
  private var tabDefinitions: NSArray = []
  private let placeholderStack = JHBarNavigation(rootViewController: JHBarPage())
  private var lastVertical: Bool?
  private var selectedIndex = 0
  private var settingSelectedTab = false
  private var drawerEdge: CGFloat?
  private var railCenter: CGFloat?
  private var drawerHidesStatus = false
  private var drawerClosing = false
  private var gestureLocked = false
  private var nativeBrowseVisible = false
  private var railBlocked = false
  private var railHidesTabs = false
  private var railHidesSearch = false
  private var bottomCoverAnimating = false
  private var routeBottomCoverActive = false
  private var tabRevealMask: CALayer?
  private var tabRevealRegion: CALayer?
  private var savedTabMask: CALayer?
  private weak var movingPage: UIView?
  private var revealLink: CADisplayLink?
  private var searchFadeRegion: UIView?
  private var suppressBackTapUntil: CFTimeInterval = 0
  private lazy var backLongPressGesture: UILongPressGestureRecognizer = {
    let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handleBackLongPress(_:)))
    gesture.minimumPressDuration = 0.42
    gesture.cancelsTouchesInView = false
    gesture.delegate = self
    return gesture
  }()
  private var lastTabsHiddenForSearch: Bool?
  private var liveMenuEntries: [String: [[String: Any]]] = [:]
  private var liveLongPress: [String: (title: String, symbol: String?)] = [:]
  private var nativeNavigationInteraction = false
  private var nativeConfiguration: [String: Any] = [:]
  private var nativeDrawerEdge: CGFloat?
  private var flutterDrawerEdge: CGFloat?
  private var flutterReturnAction: [String: Any] = [:]
  private lazy var nativeBrowse: JHNativeBrowse = JHNativeBrowse(
    host: self,
    flutterSurface: flutter.view,
    messenger: flutter.binaryMessenger,
    visibility: { [weak self] visible, blocked in
      guard let self else { return }
      self.nativeBrowseVisible = visible
      self.railBlocked = blocked
      if !visible && self.bottomCoverAnimating { self.finishTabTransition(hidden: true) }
      if !self.nativeBrowse.isEnabled {
        self.nativeConfiguration = [:]
      }
      self.flutter.view.accessibilityElementsHidden = visible
      if visible {
        self.view.bringSubviewToFront(self.chrome)
      }
      self.drawerEdge = visible ? self.nativeDrawerEdge : self.flutterDrawerEdge
      self.returnAction = visible ? self.nativeConfiguration["returnAction"] as? [String: Any] ?? [:] : self.flutterReturnAction
      if blocked { self.flutter.setDrawerStatusHidden(false) }
      if visible { self.syncDrawerStatus(requested: self.nativeDrawerEdge != nil) }
      self.updateBars()
      self.updateReturnButton()
      self.placeChrome()
    },
    rail: { [weak self] packet in
      guard let self else { return }
      let previous = self.nativeConfiguration
      self.nativeConfiguration = packet
      if self.nativeBrowseVisible {
        let signatureKeys = ["route", "section", "buttons", "tabs", "dark", "tint", "searchActive", "hideTabs", "hideSearch", "sectionRoot"]
        let actionsChanged = !NSDictionary(dictionary: previous.filter { signatureKeys.contains($0.key) })
          .isEqual(to: packet.filter { signatureKeys.contains($0.key) })
        let nextReturn = packet["returnAction"] as? [String: Any] ?? [:]
        let returnChanged = (self.returnAction["label"] as? String) != (nextReturn["label"] as? String)
        self.returnAction = nextReturn
        if actionsChanged { self.updateBars() }
        self.updateReturnButton(layout: actionsChanged || returnChanged)
      }
    },
    drawerEdge: { [weak self] edge, hideStatus in
      guard let self, self.nativeBrowseVisible else { return }
      let restoringUnderCover = edge != nil && !hideStatus
      self.nativeDrawerEdge = edge
      self.drawerEdge = edge
      self.drawerClosing = restoringUnderCover
      self.updateDrawerInteraction()
      self.drawerHidesStatus = hideStatus
      self.flutter.setDrawerStatusHidden(
        hideStatus && self.usesVerticalRail,
        animated: !restoringUnderCover,
        notifyFlutter: false
      )
      if edge == nil { self.layoutReturnButton() }
    },
    navigationInteraction: { [weak self] locked in self?.nativeNavigationInteraction = locked },
    bottomCover: { [weak self] phase in self?.handleBottomCover(phase) }
  )
  private var didAppearFlutter = false
  private var configuration: [String: Any] = [:]

  private var lastLayoutSize = CGSize.zero

  private var covered: Bool { railBlocked || (nativeBrowseVisible ? nativeNavigationInteraction : gestureLocked) || drawerEdge != nil }
  var usesVerticalRail: Bool {
    guard isViewLoaded, !view.bounds.isEmpty else { return false }
    return true
  }

  init(flutter: JHFlutterViewController) {
    self.flutter = flutter
    channel = FlutterMethodChannel(name: "top.jtmonster.jhentai/system_rail", binaryMessenger: flutter.binaryMessenger)
    super.init(nibName: nil, bundle: nil)
    stacks = (0..<5).map { _ in JHBarNavigation(rootViewController: JHBarPage()) }
    chrome.addGestureRecognizer(backLongPressGesture)
    bars.tabs = [UITab(title: "", image: nil, identifier: "page") { [unowned self] _ in self.placeholderStack }]
    bars.setTabBarHidden(true, animated: false)
    bars.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, let data = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      if !self.nativeBrowseVisible, self.drawerEdge == nil, let center = data["center"] as? NSNumber {
        self.railCenter = CGFloat(truncating: center)
      }
      switch call.method {
      case "setDrawerPosition":
        let edge = (data["edge"] as? NSNumber).map { CGFloat(truncating: $0) }
        self.flutterDrawerEdge = edge
        if self.nativeBrowseVisible { result(nil); return }
        if let edge, let previous = self.drawerEdge, abs(edge - previous) > 0.5 {
          self.drawerClosing = edge > previous
        } else if edge == nil {
          self.drawerClosing = false
        }
        self.drawerEdge = edge
        self.updateDrawerInteraction()
        self.syncDrawerStatus()
        if edge == nil {
          if let center = data["center"] as? NSNumber { self.railCenter = CGFloat(truncating: center) }
          self.layoutReturnButton()
        }
      case "setGestureLocked":
        self.gestureLocked = data["locked"] as? Bool ?? false
      case "configure":
        self.configuration = data
        if !self.nativeBrowseVisible { self.updateBars() }
      case "setReturnAction":
        self.flutterReturnAction = data
        if !self.nativeBrowseVisible {
          self.returnAction = data
          let usesNativeMenu = self.nativeBrowse.isEnabled && self.nativeBrowse.flutterRouteName != "/read"
          self.updateReturnButton(layout: !usesNativeMenu)
        }
      case "setRouteBottomCover":
        let progress = (data["progress"] as? NSNumber).map { CGFloat(truncating: $0) }
        let hidden = data["hidden"] as? Bool ?? self.railHidesTabs
        self.applyRouteBottomCover(progress: progress, hidden: hidden)
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

  func attachFlutter() {
    _ = nativeBrowse
    addChild(flutter)
    flutter.view.frame = view.bounds
    flutter.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(flutter.view)
    flutter.didMove(toParent: self)
    chrome.frame = view.bounds
    chrome.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(chrome)
    addChild(bars)
    bars.onLayout = { [weak self] in self?.syncMoreButtonFrame() }
    bars.view.frame = chrome.bounds
    bars.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    chrome.addSubview(bars.view)
    bars.didMove(toParent: self)
    chrome.addSubview(returnButton)
    chrome.addSubview(searchButton)
    chrome.addSubview(moreButton)
    updateReturnButton()
    placeChrome()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let sizeChanged = lastLayoutSize != view.bounds.size
    if sizeChanged {
      lastLayoutSize = view.bounds.size
      navigationGroupTop = nil
      railCenter = nil
      lastTabsHiddenForSearch = nil
      if bottomCoverAnimating { finishTabTransition(hidden: railHidesTabs) }
    }
    placeChrome()
    if lastVertical != usesVerticalRail {
      lastVertical = usesVerticalRail
      setNeedsUpdateOfVerticalBarConfiguration()
      bars.setNeedsUpdateOfVerticalBarConfiguration()
      updateBars()
    } else if sizeChanged {
      DispatchQueue.main.async { [weak self] in self?.syncMoreButtonFrame() }
    }
  }

  private func placeChrome() {
    guard chrome.superview != nil else { return }
    chrome.isHidden = railBlocked || !usesVerticalRail
    updateDrawerInteraction()
    if drawerEdge == nil { layoutReturnButton() }
  }

  private func updateDrawerInteraction() {
    chrome.isUserInteractionEnabled = drawerEdge == nil
    chrome.accessibilityElementsHidden = drawerEdge != nil
  }

  private func makeReturnButton() -> UIButton {
    var config = UIButton.Configuration.glass()
    config.contentInsets = .zero
    let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.dispatch("return") })
    button.accessibilityIdentifier = "jhentai.return"
    button.alpha = 0
    button.isUserInteractionEnabled = false
    button.accessibilityElementsHidden = true
    return button
  }

  private func makeSearchButton() -> UIButton {
    var config = UIButton.Configuration.glass()
    config.contentInsets = .zero
    config.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
    let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.dispatch("browseTab:search") })
    button.accessibilityIdentifier = "jhentai.search"
    button.isHidden = true
    return button
  }

  private func makeMoreButton() -> UIButton {
    let button = UIButton(configuration: .plain())
    button.isAccessibilityElement = false
    button.isHidden = true
    button.showsMenuAsPrimaryAction = true
    button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] finish in
      guard let self, !self.covered else { finish([]); return }
      var actions: [UIMenuElement] = self.nativeBrowse.menuItems.compactMap { item -> UIAction? in
        guard let id = item["id"] as? String, let title = item["title"] as? String else { return nil }
        let symbol = item["symbol"] as? String
        let image = symbol.flatMap { jhFilledSymbol($0) }
        return UIAction(title: title, image: image) { [weak self] _ in
          self?.prepareMoreSelection(symbol: symbol)
          self?.dispatch("browseTab:\(id)")
        }
      }
      if let page = self.selectedNavigation.topViewController as? JHBarPage {
        actions.append(contentsOf: page.navigationMenuOverflow)
      }
      finish(actions)
    }])
    return button
  }

  private func verticalTabFrame() -> CGRect? {
    guard !bars.isTabBarHidden, bars.tabBar.window != nil else { return nil }
    let tabFrames = normalTabs.compactMap { $0.frame(in: chrome) }.filter {
      !$0.isEmpty && $0.midX > chrome.bounds.midX && $0.midY > chrome.bounds.midY &&
        $0.maxX <= chrome.bounds.maxX - 10 && $0.maxY <= chrome.bounds.maxY + 8
    }
    if let first = tabFrames.first {
      let union = tabFrames.dropFirst().reduce(first) { $0.union($1) }
      if union.width > 0 && union.width < 120 && union.height > 80 && union.height < 360 {
        return union
      }
    }
    let bar = bars.tabBar
    let frame = bar.convert(bar.bounds, to: chrome)
    return frame.width > 0 && frame.width < 100 &&
      frame.height > 100 && frame.height < 360 && frame.midX > chrome.bounds.midX &&
      frame.maxX <= chrome.bounds.maxX - 10 && frame.maxY <= chrome.bounds.maxY + 1 ? frame : nil
  }

  private func resolvedMoreFrame(tabBarFrame: CGRect?) -> CGRect? {
    guard !bars.isTabBarHidden, !railHidesTabs,
          !normalTabs.isEmpty, normalTabs.last?.identifier == "browseTab:more" else { return nil }
    if let frame = normalTabs.last?.frame(in: chrome), !frame.isEmpty,
       frame.midX > chrome.bounds.midX, frame.midY > chrome.bounds.midY,
       frame.maxX <= chrome.bounds.maxX - 10, frame.maxY <= chrome.bounds.maxY + 8 {
      let width = max(frame.width, 48)
      let height = max(frame.height, 48)
      return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }
    guard let bar = tabBarFrame else { return nil }
    let slotHeight = max(48, bar.height / CGFloat(normalTabs.count))
    let width = max(bar.width, 48)
    return CGRect(x: bar.midX - width / 2, y: bar.maxY - slotHeight, width: width, height: slotHeight)
  }

  private func isSettledTabBarFrame(_ frame: CGRect) -> Bool {
    let width = chrome.bounds.width
    let height = chrome.bounds.height
    guard !bars.isTabBarHidden, !bottomCoverAnimating, width > 0, height > 0 else { return false }
    if let keys = bars.tabBar.layer.animationKeys(), !keys.isEmpty { return false }
    guard frame.width >= 36, frame.width < 110, frame.height >= 140, frame.height < 360 else { return false }
    let trailingGap = width - frame.maxX
    let centerInset = width - frame.midX
    guard trailingGap >= 12, trailingGap <= 44, centerInset >= 36, centerInset <= 68 else { return false }
    let expectedMaxY = height - flutter.view.safeAreaInsets.bottom
    return abs(frame.maxY - expectedMaxY) <= 44
  }

  private func setTabsHidden(_ hidden: Bool) {
    let hide = hidden || normalTabs.isEmpty || !usesVerticalRail
    if bars.isTabBarHidden != hide { bars.setTabBarHidden(hide, animated: false) }
    bars.tabBar.isUserInteractionEnabled = !hide
    bars.tabBar.accessibilityElementsHidden = hide
    moreButton.isUserInteractionEnabled = standaloneMore && !railHidesTabs
    moreButton.accessibilityElementsHidden = !standaloneMore || railHidesTabs
    if hidden { moreButton.isHidden = true }
  }

  private func presentMoreMenu() {
    guard usesVerticalRail, !covered, !railHidesTabs, !bottomCoverAnimating, !routeBottomCoverActive else { return }
    syncMoreButtonFrame()
    guard !moreButton.isHidden, !moreButton.frame.isEmpty else { return }
    let previousInteraction = moreButton.isUserInteractionEnabled
    moreButton.isUserInteractionEnabled = true
    moreButton.performPrimaryAction()
    if !standaloneMore {
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.standaloneMore else { return }
        self.moreButton.isUserInteractionEnabled = previousInteraction
      }
    }
  }

  private func syncMoreButtonFrame() {
    guard isViewLoaded, drawerEdge == nil, !chrome.isHidden, !bottomCoverAnimating, !railHidesTabs else { return }
    let measured = verticalTabFrame()
    let settled = measured.flatMap { isSettledTabBarFrame($0) ? $0 : nil }
    let tabTopChanged = settled.map {
      abs((chrome.bounds.height - $0.minY) - (navigationGroupTop ?? -1)) > 0.5 ||
        abs($0.midX - (railCenter ?? -1)) > 0.5
    } ?? false
    let moreFrame = resolvedMoreFrame(tabBarFrame: settled ?? measured)
    let moreChanged = !standaloneMore && moreFrame != nil && moreButton.frame != moreFrame
    if tabTopChanged || moreChanged || (moreButton.isHidden && !standaloneMore && moreFrame != nil) {
      layoutReturnButton()
    }
  }

  // UIKit may host vertical tabs outside UITabBar. Mask only the bottom of
  // the tabs controller, leaving its navigation items and the page untouched.
  private func beginTabTransition(covering: Bool, page: UIView, fade: Bool) {
    if bottomCoverAnimating { finishTabTransition(hidden: !covering) }
    bottomCoverAnimating = true
    UIView.performWithoutAnimation {
      if bars.isTabBarHidden {
        bars.setTabBarHidden(false, animated: false)
        bars.view.layoutIfNeeded()
      }
      bars.tabBar.isUserInteractionEnabled = false
      bars.tabBar.accessibilityElementsHidden = true
      moreButton.isHidden = true
      moreButton.isUserInteractionEnabled = false
    }
    let host = bars.view!
    let fallback = flutter.view.safeAreaInsets.bottom + CGFloat(normalTabs.count) * 48 + 14
    let top = (verticalTabFrame()?.minY ?? (chrome.bounds.height - (navigationGroupTop ?? fallback))) - 12
    let bounds = host.bounds.insetBy(dx: -32, dy: -32)
    let mask = CALayer()
    mask.frame = host.bounds
    let upper = CALayer()
    upper.frame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, top - bounds.minY))
    upper.backgroundColor = UIColor.black.cgColor
    mask.addSublayer(upper)
    // Animate the mask's lower piece with the search page animator itself.
    // Only an interactive horizontal reveal needs per-frame position sampling.
    let lowerFrame = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bounds.maxY - top))
    let lower: CALayer
    if fade {
      let region = UIView(frame: lowerFrame)
      region.alpha = covering ? 1 : 0
      searchFadeRegion = region
      lower = region.layer
    } else {
      lower = CALayer()
      lower.frame = lowerFrame
      lower.opacity = covering ? 1 : 0
    }
    lower.backgroundColor = UIColor.black.cgColor
    mask.addSublayer(lower)
    savedTabMask = host.layer.mask
    tabRevealMask = mask
    tabRevealRegion = lower
    host.layer.mask = mask
    guard !fade else { return }
    movingPage = page
    let link = CADisplayLink(target: self, selector: #selector(trackTabReveal))
    revealLink = link
    link.add(to: .main, forMode: .common)
  }

  // Sample the page itself so pauses, reversals and cancelled swipes match it.
  @objc private func trackTabReveal() {
    guard let page = movingPage, let parent = page.superview, let layer = page.layer.presentation(),
          let region = tabRevealRegion else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let frame = parent.convert(layer.frame, to: bars.view)
    let rtl = parent.effectiveUserInterfaceLayoutDirection == .rightToLeft
    let bounds = bars.view.bounds.insetBy(dx: -32, dy: -32)
    let left = rtl ? frame.maxX : bounds.minX
    let right = rtl ? bounds.maxX : frame.minX
    region.frame = CGRect(x: left, y: region.frame.minY, width: max(0, right - left), height: region.bounds.height)
    region.opacity = 1
    CATransaction.commit()
  }

  private func finishTabTransition(hidden: Bool) {
    revealLink?.invalidate()
    revealLink = nil
    movingPage = nil
    UIView.performWithoutAnimation {
      setTabsHidden(hidden)
      if let mask = tabRevealMask, bars.view.layer.mask === mask { bars.view.layer.mask = savedTabMask }
      savedTabMask = nil
      tabRevealMask = nil
      tabRevealRegion = nil
      searchFadeRegion = nil
      bottomCoverAnimating = false
    }
  }

  private func applyRouteBottomCover(progress: CGFloat?, hidden: Bool) {
    guard isViewLoaded, usesVerticalRail, !normalTabs.isEmpty, !bottomCoverAnimating else {
      if progress == nil { routeBottomCoverActive = false }
      return
    }
    guard let progress else {
      guard routeBottomCoverActive else { return }
      routeBottomCoverActive = false
      UIView.performWithoutAnimation {
        if let mask = tabRevealMask, bars.view.layer.mask === mask { bars.view.layer.mask = savedTabMask }
        savedTabMask = nil
        tabRevealMask = nil
        tabRevealRegion = nil
        setTabsHidden(hidden || railHidesTabs)
      }
      layoutReturnButton()
      return
    }
    let clamped = max(0, min(1, progress))
    let host = bars.view!
    if !routeBottomCoverActive {
      routeBottomCoverActive = true
      UIView.performWithoutAnimation {
        if bars.isTabBarHidden {
          bars.setTabBarHidden(false, animated: false)
          bars.view.layoutIfNeeded()
        }
        bars.tabBar.isUserInteractionEnabled = false
        bars.tabBar.accessibilityElementsHidden = true
        moreButton.isHidden = true
        moreButton.isUserInteractionEnabled = false
      }
      let fallback = flutter.view.safeAreaInsets.bottom + CGFloat(normalTabs.count) * 48 + 14
      let top = (verticalTabFrame()?.minY ?? (chrome.bounds.height - (navigationGroupTop ?? fallback))) - 12
      let bounds = host.bounds.insetBy(dx: -32, dy: -32)
      let mask = CALayer()
      mask.frame = host.bounds
      let upper = CALayer()
      upper.frame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, top - bounds.minY))
      upper.backgroundColor = UIColor.black.cgColor
      mask.addSublayer(upper)
      let lower = CALayer()
      lower.frame = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bounds.maxY - top))
      lower.backgroundColor = UIColor.black.cgColor
      mask.addSublayer(lower)
      savedTabMask = host.layer.mask
      tabRevealMask = mask
      tabRevealRegion = lower
      host.layer.mask = mask
    }
    guard let region = tabRevealRegion else { return }
    let rtl = host.effectiveUserInterfaceLayoutDirection == .rightToLeft
    let bounds = host.bounds.insetBy(dx: -32, dy: -32)
    let edgeX = rtl ? host.bounds.width * (1 - clamped) : host.bounds.width * clamped
    let left = rtl ? edgeX : bounds.minX
    let right = rtl ? bounds.maxX : edgeX
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    region.frame = CGRect(x: left, y: region.frame.minY, width: max(0, right - left), height: region.bounds.height)
    region.opacity = 1
    CATransaction.commit()
  }

  private func handleBottomCover(_ phase: JHBottomCoverPhase) {
    switch phase {
    case let .prepare(covering, page, fade):
      guard isViewLoaded, usesVerticalRail, nativeBrowseVisible, !nativeBrowse.railTabs.isEmpty else { return }
      beginTabTransition(covering: covering, page: page, fade: fade)
    case let .fade(covering):
      searchFadeRegion?.alpha = covering ? 0 : 1
    case let .complete(covered):
      guard bottomCoverAnimating else { return }
      finishTabTransition(hidden: covered || nativeBrowse.railTabs.isEmpty)
      layoutReturnButton()
    }
  }

  private func layoutBottomSlots() {
    let height = chrome.bounds.height
    let measured = verticalTabFrame()
    if let measured, isSettledTabBarFrame(measured) {
      navigationGroupTop = height - measured.minY
      railCenter = measured.midX
    }
    let center = (measured.flatMap { isSettledTabBarFrame($0) ? $0.midX : nil }) ?? railCenter ?? chrome.bounds.width - 48
    let tabsHiddenForPage = normalTabs.isEmpty || !usesVerticalRail || railHidesTabs
    let bottom = tabsHiddenForPage
      ? height - flutter.view.safeAreaInsets.bottom - 16
      : height - (navigationGroupTop ?? (flutter.view.safeAreaInsets.bottom + CGFloat(normalTabs.count) * 48 + 14)) - 8
    let nativeActions = nativeBrowse.isEnabled && nativeBrowse.flutterRouteName != "/read"
    let showStandaloneMore = nativeActions && normalTabs.isEmpty && !railHidesTabs
    let lowerSlot = CGRect(x: center - 24, y: bottom - 48, width: 48, height: 48)
    UIView.performWithoutAnimation {
      searchButton.isHidden = true
      searchButton.isUserInteractionEnabled = false
      searchButton.accessibilityElementsHidden = true
    }
    let moreFrame = resolvedMoreFrame(tabBarFrame: measured)
    if showStandaloneMore != standaloneMore {
      standaloneMore = showStandaloneMore
      var config: UIButton.Configuration = standaloneMore ? .glass() : .plain()
      config.contentInsets = .zero
      if standaloneMore { config.image = jhFilledSymbol(moreSymbol) }
      moreButton.configuration = config
      moreButton.isAccessibilityElement = standaloneMore
      moreButton.accessibilityLabel = nativeBrowse.moreLabel
    }
    let targetMoreFrame = standaloneMore ? lowerSlot : moreFrame ?? .zero
    UIView.performWithoutAnimation {
      if moreButton.frame != targetMoreFrame {
        moreButton.frame = targetMoreFrame
      }
      moreButton.isHidden = !nativeActions || railHidesTabs || routeBottomCoverActive || (!standaloneMore && moreFrame == nil)
      moreButton.isUserInteractionEnabled = standaloneMore && !railHidesTabs && !routeBottomCoverActive
    }
  }

  private func layoutReturnButton() {
    guard drawerEdge == nil else { return }
    let height = chrome.bounds.height
    if !bottomCoverAnimating {
      layoutBottomSlots()
    }
    let measured = verticalTabFrame()
    if let measured, isSettledTabBarFrame(measured) {
      navigationGroupTop = height - measured.minY
      railCenter = measured.midX
    }
    let center = (measured.flatMap { isSettledTabBarFrame($0) ? $0.midX : nil }) ?? railCenter ?? chrome.bounds.width - 48
    let nativeActions = nativeBrowse.isEnabled && nativeBrowse.flutterRouteName != "/read"
    let tabsHiddenForPage = normalTabs.isEmpty || !usesVerticalRail || railHidesTabs
    let bottom = tabsHiddenForPage
      ? height - flutter.view.safeAreaInsets.bottom - 16
      : height - (navigationGroupTop ?? (flutter.view.safeAreaInsets.bottom + CGFloat(normalTabs.count) * 48 + 14)) - 8
    let lowerSlot = CGRect(x: center - 24, y: bottom - 48, width: 48, height: 48)
    let targetReturnFrame = lowerSlot.offsetBy(dx: 0, dy: (!railHidesTabs && standaloneMore) ? -56 : 0)
    let animateVerticalSlide = didAppearFlutter && !UIAccessibility.isReduceMotionEnabled &&
      returnVisible && !returnButton.isHidden && returnButton.alpha > 0.05 &&
      lastTabsHiddenForSearch != nil && lastTabsHiddenForSearch != tabsHiddenForPage &&
      abs(returnButton.frame.minX - targetReturnFrame.minX) < 1 &&
      abs(returnButton.frame.minY - targetReturnFrame.minY) > 1
    lastTabsHiddenForSearch = tabsHiddenForPage
    if animateVerticalSlide {
      UIView.animate(
        withDuration: tabsHiddenForPage ? 0.22 : 0.30,
        delay: 0,
        usingSpringWithDamping: tabsHiddenForPage ? 1.0 : 0.90,
        initialSpringVelocity: 0.4,
        options: [.beginFromCurrentState, .allowUserInteraction]
      ) {
        self.returnButton.frame = targetReturnFrame
      }
    } else {
      UIView.performWithoutAnimation {
        if returnButton.frame != targetReturnFrame {
          returnButton.frame = targetReturnFrame
        }
      }
    }
    guard let page = selectedNavigation.topViewController as? JHBarPage, usesVerticalRail else {
      returnFits = true
      returnButton.isHidden = false
      return
    }
    selectedNavigation.navigationBar.layoutIfNeeded()
    let statusFrame = (view.window?.windowScene).map { scene in
      chrome.convert(scene.statusBarManager?.statusBarFrame ?? .zero, from: scene.effectiveGeometry.coordinateSpace)
    }
    let top = max(statusFrame?.maxY ?? 0, min(height * 0.23, 180)) + 12
    let limit = (returnVisible ? targetReturnFrame.minY : bottom) - 8
    page.fitActions(in: chrome, limit: limit, estimatedTop: top,
                    reservesSlot: (nativeActions && !railHidesTabs) || returnVisible,
                    hasNavigationMenu: nativeActions && !railHidesTabs)
    let pageBottom = page.actionBottom(in: chrome, estimatedTop: top)
    returnFits = pageBottom + 8 <= targetReturnFrame.minY
    returnButton.isHidden = !returnFits
    updateOverflowReturn(on: page, useNativeMenu: nativeActions && !railHidesTabs)
  }

  private func updateOverflowReturn(on page: JHBarPage, useNativeMenu: Bool) {
    let needsOverflowReturn = returnVisible && !returnFits
    page.setOverflowReturn(needsOverflowReturn ? UIAction(
      title: returnAction["label"] as? String ?? "",
      image: UIImage(systemName: "arrow.up")
    ) { [weak self] _ in self?.dispatch("return") } : nil, useNativeMenu: useNativeMenu)
  }

  func tabsCovering(_ content: CGRect, in view: UIView) -> CGFloat {
    guard usesVerticalRail, !bars.isTabBarHidden, !railHidesTabs, bars.tabBar.window === view.window else { return 0 }
    let frame = bars.tabBar.convert(bars.tabBar.bounds, to: view)
    guard frame.width < 100, frame.height > 100, frame.height < 360, content.intersects(frame) else { return 0 }
    return content.maxY - frame.minY + 8
  }

  private func updateReturnButton(layout: Bool = true) {
    let label = returnAction["label"] as? String
    let visible = label != nil
    let changed = visible != returnVisible
    if let label, layout || changed || returnButton.accessibilityLabel != label {
      returnButton.accessibilityLabel = label
      returnButton.configuration?.image = jhToolbarImage(
        ["symbol": "arrow.up", "icon": returnAction["icon"] as Any], size: 18, matchSymbolSize: true
      )
    }
    returnVisible = visible
    if layout {
      layoutReturnButton()
    } else if let page = selectedNavigation.topViewController as? JHBarPage {
      updateOverflowReturn(on: page, useNativeMenu: true)
    }
    guard changed else { return }
    returnButton.accessibilityElementsHidden = !visible
    returnButton.isUserInteractionEnabled = visible
    UIView.animate(withDuration: didAppearFlutter && !UIAccessibility.isReduceMotionEnabled ? 0.16 : 0,
                   delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
      self.returnButton.alpha = visible ? 1 : 0
    }
  }

  private var selectedNavigation: JHBarNavigation {
    guard !normalTabs.isEmpty, stacks.indices.contains(selectedIndex) else { return placeholderStack }
    return stacks[selectedIndex]
  }

  func syncDrawerStatus(requested: Bool? = nil) {
    if let requested { drawerHidesStatus = requested }
    let center = railCenter ?? flutter.view.bounds.width - 48
    // Let UIKit restore the status slot while the drawer still covers the buttons.
    let statusBoundary = center - (drawerClosing ? 92 : 28)
    let fullyCovered = drawerEdge.map { $0 <= statusBoundary } ?? false
    flutter.setDrawerStatusHidden(drawerHidesStatus && fullyCovered && usesVerticalRail, notifyFlutter: !nativeBrowseVisible)
  }

  private func updateBars() {
    guard isViewLoaded else { return }
    let configuration = nativeBrowseVisible ? nativeConfiguration : self.configuration
    overrideUserInterfaceStyle = (configuration["dark"] as? Bool).map { $0 ? .dark : .light } ?? .unspecified
    chrome.tintColor = jhDetailColor(configuration["tint"])
    searchActive = nativeBrowseVisible && configuration["searchActive"] as? Bool == true
    // A cached tab definition is not evidence that the current page is a root.
    let flutterChild = nativeBrowse.isEnabled && !nativeBrowse.isFlutterMenuRoot
    railHidesTabs = nativeBrowseVisible ? configuration["hideTabs"] as? Bool == true
      : flutterChild || configuration["readerActive"] as? Bool == true
    railHidesSearch = railHidesTabs || configuration["hideSearch"] as? Bool == true
    let nativeNavigation = nativeBrowse.isEnabled && nativeBrowse.flutterRouteName != "/read"
    var rawButtons = configuration["buttons"] as? [[String: Any]] ?? []
    let flutterRoute = nativeBrowse.flutterRouteName ?? ""
    let isSettingsPage = !nativeBrowseVisible && (flutterRoute == "/setting" || flutterRoute.hasPrefix("/setting_"))
    let isDownloadPage = !nativeBrowseVisible && flutterRoute == "/download"
    if isSettingsPage {
      rawButtons.removeAll { $0["id"] as? String == "search" }
    }
    if !nativeBrowseVisible && nativeBrowse.isEnabled && nativeBrowse.isFlutterPopupCover
        && !rawButtons.contains(where: { ($0["id"] as? String) == "back" }) {
      rawButtons.insert([
        "id": "back",
        "symbol": "chevron.left",
        "label": "back",
      ], at: 0)
    }
    if isDownloadPage && (configuration["section"] as? String)?.hasPrefix("download/") != true {
      let moreItem = nativeNavigation ? nativeBrowse.activeMenuItem : nil
      let destinationSymbol = moreItem?["symbol"] as? String ?? "ellipsis"
      UIView.performWithoutAnimation { applyMoreSymbol(destinationSymbol) }
      if !bottomCoverAnimating && !routeBottomCoverActive && !nativeBrowse.isBottomCoverTransitioning {
        setTabsHidden(railHidesTabs)
      }
      if let moreIndex = normalTabs.firstIndex(where: { $0.identifier == "browseTab:more" }), moreIndex != selectedIndex {
        prepareTabSelection(moreIndex)
      }
      placeChrome()
      return
    }
    if nativeNavigation && !railHidesSearch && !isSettingsPage && !isDownloadPage && !rawButtons.contains(where: { ($0["id"] as? String) == "search" }) {
      var searchItem: [String: Any] = [
        "id": "search",
        "symbol": "magnifyingglass",
        "label": nativeBrowse.searchLabel,
      ]
      if searchActive { searchItem["searchActive"] = true }
      rawButtons.append(searchItem)
    }
    let buttons = Self.orderedButtons(rawButtons)
    for data in buttons {
      guard let id = data["id"] as? String else { continue }
      if let entries = data["menu"] as? [[String: Any]] {
        liveMenuEntries[id] = entries
      }
      if let title = data["longPressTitle"] as? String {
        liveLongPress[id] = (title: title, symbol: data["longPressSymbol"] as? String)
      }
    }
    let tabs = nativeNavigation ? nativeBrowse.railTabs : (configuration["tabs"] as? [[String: Any]] ?? [])
    if !bottomCoverAnimating && !routeBottomCoverActive && !nativeBrowse.isBottomCoverTransitioning && (railHidesTabs || tabs.isEmpty) {
      setTabsHidden(railHidesTabs || (!nativeNavigation && tabs.isEmpty))
    }
    let route = configuration["route"] as? Int ?? 0
    let section = configuration["section"] as? String
    let animate = didAppearFlutter && usesVerticalRail && !UIAccessibility.isReduceMotionEnabled
    let outgoing = selectedNavigation.topViewController as? JHBarPage

    if tabDefinitions != tabs as NSArray, !tabs.isEmpty {
      tabDefinitions = tabs as NSArray
      navigationGroupTop = nil
      normalTabs = tabs.prefix(stacks.count).enumerated().map { index, definition in
        UITab(title: definition["label"] as? String ?? "", image: jhToolbarImage(definition, size: 19, matchSymbolSize: true),
              identifier: definition["id"] as? String ?? "tab:\(index)") { [unowned self] _ in self.stacks[index] }
      }
      normalTabs.forEach { $0.allowsHiding = false }
      if !normalTabs.indices.contains(selectedIndex) { selectedIndex = 0 }
      bars.tabs = normalTabs
      DispatchQueue.main.async { [weak self] in self?.syncMoreButtonFrame() }
    }

    let moreItem = nativeNavigation ? nativeBrowse.activeMenuItem : nil
    let destinationSymbol = moreItem?["symbol"] as? String ?? "ellipsis"
    let routeTab = nativeBrowseVisible && moreItem != nil ? "browseTab:more" : "browseTab:\(nativeBrowse.selectedSection)"
    let flutterTab = moreItem == nil ? "browseTab:\(nativeBrowse.flutterRouteName?.dropFirst() ?? "")" : "browseTab:more"
    let safeSelected = normalTabs.indices.contains(selectedIndex) ? selectedIndex : 0
    let index = nativeNavigation
      ? normalTabs.firstIndex { $0.identifier == (nativeBrowseVisible ? routeTab : flutterTab) }
        ?? normalTabs.firstIndex { $0.identifier == routeTab } ?? safeSelected
      : configuration["selected"] as? Int ?? 0
    let nextIndex = !tabs.isEmpty && normalTabs.indices.contains(index) ? index : safeSelected
    let switchingTabs = nextIndex != selectedIndex ||
      (!tabs.isEmpty && normalTabs.indices.contains(nextIndex) && bars.selectedTab !== normalTabs[nextIndex])
    let nav = normalTabs.isEmpty || !stacks.indices.contains(nextIndex) ? placeholderStack : stacks[nextIndex]
    let activeNav = selectedNavigation
    if let busyNav = [nav, activeNav].first(where: { $0.transitionCoordinator != nil }) {
      UIView.performWithoutAnimation { applyMoreSymbol(destinationSymbol) }
      if switchingTabs, !tabs.isEmpty { selectTab(nextIndex) }
      if !switchingTabs {
        let page = nativeBrowseVisible ? nav.page(for: route) : nav.topViewController as? JHBarPage
        page?.configure(buttons, make: makeItem)
      }
      busyNav.afterTransition { [weak self] in self?.updateBars() }
      return
    }
    let isFlutterRoot = !nativeBrowseVisible && nativeBrowse.isEnabled && nativeBrowse.isFlutterMenuRoot
    let isSectionRoot = (nativeBrowseVisible && configuration["sectionRoot"] as? Bool == true) || isFlutterRoot
    let topPage = nav.topViewController as? JHBarPage
    let existingRoutePage = nav.page(for: route)
    let enteringSectionRoot = isSectionRoot && existingRoutePage == nil && (topPage?.section != section || topPage?.route != route)
    if nativeNavigation && (switchingTabs || enteringSectionRoot) {
      let hideTabs = tabs.isEmpty || !usesVerticalRail || railHidesTabs
      let destination = nav.page(for: route)
        ?? (nav.viewControllers.count == 1 ? nav.topViewController as? JHBarPage : nil)
        ?? JHBarPage()
      let currentButtons = outgoing?.buttons ?? []
      let buttonsChanged = !(Self.buttonVisualSignature(currentButtons) as NSArray)
        .isEqual(to: Self.buttonVisualSignature(buttons))
      if animate, buttonsChanged {
        if switchingTabs {
          UIView.performWithoutAnimation {
            destination.route = route
            destination.section = section
            destination.configure(currentButtons, make: makeItem, animated: false)
            if nav.topViewController !== destination {
              nav.setViewControllers([destination], animated: false)
            }
            setVisibility(in: nav, buttons: currentButtons, animated: false)
            applyMoreSymbol(destinationSymbol)
          }
          if !bottomCoverAnimating && !routeBottomCoverActive && !nativeBrowse.isBottomCoverTransitioning {
            setTabsHidden(hideTabs)
          }
          if !tabs.isEmpty { selectTab(nextIndex) }
          UIView.performWithoutAnimation { nav.navigationBar.layoutIfNeeded() }
        } else {
          UIView.performWithoutAnimation {
            let history = nav.viewControllers.prefix { $0 !== destination }
            if nav.topViewController !== destination {
              nav.setViewControllers(history.count == nav.viewControllers.count ? [destination] : Array(history) + [destination], animated: false)
            }
            applyMoreSymbol(destinationSymbol)
          }
          if !bottomCoverAnimating && !routeBottomCoverActive && !nativeBrowse.isBottomCoverTransitioning {
            setTabsHidden(hideTabs)
          }
          if !tabs.isEmpty { selectTab(nextIndex) }
        }
        destination.route = route
        destination.section = section
        destination.configure(buttons, make: makeItem, animated: true)
        setVisibility(in: nav, buttons: buttons, animated: true)
      } else {
        UIView.performWithoutAnimation {
          destination.route = route
          destination.section = section
          destination.configure(buttons, make: makeItem, animated: false)
          let history = nav.viewControllers.prefix { $0 !== destination }
          if nav.topViewController !== destination {
            nav.setViewControllers(history.count == nav.viewControllers.count ? [destination] : Array(history) + [destination], animated: false)
          }
          setVisibility(in: nav, buttons: buttons, animated: false)
          applyMoreSymbol(destinationSymbol)
        }
        if !bottomCoverAnimating && !routeBottomCoverActive && !nativeBrowse.isBottomCoverTransitioning {
          setTabsHidden(hideTabs)
        }
        if !tabs.isEmpty { selectTab(nextIndex) }
      }
      placeChrome()
      return
    }
    UIView.performWithoutAnimation { applyMoreSymbol(destinationSymbol) }

    if switchingTabs {
      let destination = (nav.viewControllers.count == 1 ? nav.topViewController as? JHBarPage : nil) ?? JHBarPage()
      destination.route = route
      destination.section = section
      if let outgoing, animate {
        UIView.performWithoutAnimation {
          destination.configure(outgoing.buttons, make: makeItem, animated: false)
          if nav.topViewController !== destination {
            nav.setViewControllers([destination], animated: false)
          }
          setVisibility(in: nav, buttons: outgoing.buttons, animated: false)
        }
        selectTab(nextIndex)
        UIView.performWithoutAnimation { nav.navigationBar.layoutIfNeeded() }
        destination.configure(buttons, make: makeItem, animated: true)
      } else {
        UIView.performWithoutAnimation {
          destination.configure(buttons, make: makeItem, animated: false)
          if nav.topViewController !== destination {
            nav.setViewControllers([destination], animated: false)
          }
        }
        selectTab(nextIndex)
      }
    } else if let current = nav.topViewController as? JHBarPage {
      let changingSection = current.route == route && current.section != section
      let sameVisualButtons = !changingSection && (Self.buttonVisualSignature(current.buttons) as NSArray)
        .isEqual(to: Self.buttonVisualSignature(buttons))
      if sameVisualButtons || changingSection {
        current.route = route
        current.section = section
        current.configure(buttons, make: makeItem, animated: animate && changingSection)
      } else {
        let previous = nav.page(for: route)
        let destination = previous ?? (current.route == nil || current.route == 0 ? current : JHBarPage())
        destination.route = route
        destination.section = section
        destination.configure(buttons, make: makeItem, animated: destination === current && animate)
        if destination !== current {
          if let previous, nav.viewControllers.contains(where: { $0 === previous }) {
            nav.popToViewController(previous, animated: animate)
          } else if destination.navigationController == nil {
            nav.pushViewController(destination, animated: animate)
          }
        }
      }
    }

    setVisibility(in: nav, buttons: buttons, animated: animate)
    if !bottomCoverAnimating && !routeBottomCoverActive && !nativeBrowse.isBottomCoverTransitioning {
      setTabsHidden(tabs.isEmpty || railHidesTabs)
    }
    placeChrome()
  }

  private static func buttonVisualSignature(_ buttons: [[String: Any]]) -> [[String: Any]] {
    buttons.map { Self.singleButtonVisualSignature($0) }
  }

  static func singleButtonVisualSignature(_ data: [String: Any]) -> [String: Any] {
    let entries = data["menu"] as? [[String: Any]] ?? []
    let hasMenu = !entries.isEmpty || data["hasMenu"] as? Bool == true
    var sig: [String: Any] = [
      "id": data["id"] as? String ?? "",
      "hasMenu": hasMenu,
      "hasLongPress": data["longPressTitle"] != nil,
      "emphasized": data["emphasized"] as? Bool == true,
      "searchActive": data["searchActive"] as? Bool == true,
      "enabled": data["enabled"] as? Bool ?? true,
    ]
    if let symbol = data["symbol"] as? String { sig["symbol"] = symbol }
    if let icon = data["icon"] { sig["icon"] = icon }
    if let label = data["label"] as? String { sig["label"] = label }
    if let accent = data["accent"] { sig["accent"] = accent }
    return sig
  }

  private static func buttonPriority(_ id: String) -> Int {
    switch id {
    case "back": return 0
    case "search", "downloadSearch": return 2
    case "filter": return 5
    case "downloadSection": return 10
    case "quickSearch": return 12
    case "detailMore", "addComment": return 13
    case "attachment": return 20
    case "favoriteSort": return 21
    case "rankJump", "favoriteJump", "watchedJump", "historyJump", "searchJump": return 22
    case "historyClear": return 40
    default:
      if id.hasPrefix("headerAction") { return 25 }
      return 30
    }
  }

  private static func orderedButtons(_ buttons: [[String: Any]]) -> [[String: Any]] {
    buttons.enumerated().sorted { lhs, rhs in
      let lp = buttonPriority(lhs.element["id"] as? String ?? "")
      let rp = buttonPriority(rhs.element["id"] as? String ?? "")
      return lp != rp ? lp < rp : lhs.offset < rhs.offset
    }.map(\.element)
  }

  private func applyMoreSymbol(_ symbol: String) {
    if moreSymbol != symbol {
      moreSymbol = symbol
      if standaloneMore { moreButton.configuration?.image = jhFilledSymbol(symbol) }
    }
    guard let tab = normalTabs.last, tab.identifier == "browseTab:more", tab.userInfo as? String != symbol else { return }
    let image = jhFilledSymbol(symbol)
    tab.userInfo = symbol
    tab.image = image
    tab.selectedImage = image
  }

  private func selectTab(_ index: Int) {
    guard normalTabs.indices.contains(index) else { return }
    selectedIndex = index
    guard bars.selectedTab !== normalTabs[index] else { return }
    settingSelectedTab = true
    bars.selectedTab = normalTabs[index]
    settingSelectedTab = false
  }

  private func setVisibility(in navigation: JHBarNavigation, buttons: [[String: Any]], animated: Bool) {
    let hideNavigation = buttons.isEmpty || !usesVerticalRail
    if navigation.isNavigationBarHidden != hideNavigation {
      navigation.setNavigationBarHidden(hideNavigation, animated: animated)
    }
  }

  private func makeItem(_ data: [String: Any], id: String, reusing existing: UIBarButtonItem?) -> UIBarButtonItem {
    let entries = data["menu"] as? [[String: Any]] ?? []
    let hasMenu = !entries.isEmpty || data["hasMenu"] as? Bool == true
    let title = data["longPressTitle"] as? String
    if !entries.isEmpty { liveMenuEntries[id] = entries }
    if let title { liveLongPress[id] = (title: title, symbol: data["longPressSymbol"] as? String) }
    let emphasized = data["emphasized"] as? Bool == true
    let insetFilterHighlight = id == "filter" && emphasized
    let image = insetFilterHighlight
      ? highlightedFilterImage(color: jhDetailColor(data["accent"]) ?? chrome.tintColor)
      : jhToolbarImage(data, size: 18, normalizeGlyph: true)
    let action: UIAction? = !hasMenu ? UIAction(
      title: data["label"] as? String ?? "",
      image: id == "filter" ? image : jhToolbarImage(data, size: 18),
      attributes: data["enabled"] as? Bool == false ? .disabled : []
    ) { [weak self] _ in self?.dispatch(id) } : nil
    let menu: UIMenu? = !hasMenu ? nil : UIMenu(children: [
      UIDeferredMenuElement.uncached { [weak self] finish in
        guard let self, !self.covered else { finish([]); return }
        let currentEntries = self.liveMenuEntries[id] ?? entries
        var actions = currentEntries.compactMap { data -> UIAction? in
          guard let key = data["id"] as? String, let label = data["title"] as? String else { return nil }
          var attributes: UIMenuElement.Attributes = []
          if data["destructive"] as? Bool == true { attributes.insert(.destructive) }
          if data["enabled"] as? Bool == false { attributes.insert(.disabled) }
          let image = jhToolbarImage(data, size: 18)
          return UIAction(title: label, image: image, attributes: attributes,
                          state: data["selected"] as? Bool == true ? .on : .off) { [weak self] _ in self?.dispatch("\(id):menu:\(key)") }
        }
        if id == "detailMore", let page = self.selectedNavigation.topViewController as? JHBarPage,
           let action = page.detailMenuReturn {
          actions.append(action)
        }
        finish(actions)
      },
    ])
    let identifier = "jhentai.\(id)"
    let titleText = data["label"] as? String
    let item = existing ?? UIBarButtonItem(title: titleText, image: image, primaryAction: action, menu: menu)
    if existing != nil {
      item.menu = menu
      item.primaryAction = action
      item.title = titleText
      item.image = image
    }
    let isSharedSearch = id == "search" || id == "downloadSearch"
    item.identifier = isSharedSearch
      ? "jhentai.search"
      : (id.hasPrefix("header") ? "\(identifier).\(data["symbol"] as? String ?? "")" : identifier)
    item.accessibilityIdentifier = identifier
    item.accessibilityLabel = data["label"] as? String
    item.isEnabled = data["enabled"] as? Bool ?? true
    item.style = emphasized && !insetFilterHighlight ? .prominent : .plain
    item.tintColor = (id == "search" && data["searchActive"] as? Bool == true) ? (chrome.tintColor ?? .tintColor) : nil
    let standalone = id == "back" || id == "filter" || id == "search" || id == "downloadSearch"
    item.sharesBackground = !standalone
    return item
  }

  private func backItemFrameInChrome() -> CGRect? {
    guard let page = selectedNavigation.topViewController as? JHBarPage,
          let backItem = page.backItem else { return nil }
    if let custom = backItem.customView, custom.window != nil {
      return custom.convert(custom.bounds, to: chrome)
    }
    if let frame = backItem.frame(in: chrome), !frame.isEmpty {
      return frame
    }
    if let frame = backItem.frame(in: selectedNavigation.navigationBar), !frame.isEmpty {
      return selectedNavigation.navigationBar.convert(frame, to: chrome)
    }
    return nil
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer === backLongPressGesture else { return true }
    guard usesVerticalRail, !covered, liveLongPress["back"] != nil,
          let frame = backItemFrameInChrome() else { return false }
    return frame.insetBy(dx: -16, dy: -16).contains(gestureRecognizer.location(in: chrome))
  }

  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer,
    shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
  ) -> Bool {
    gestureRecognizer === backLongPressGesture || otherGestureRecognizer === backLongPressGesture
  }

  @objc private func handleBackLongPress(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      guard usesVerticalRail, !covered, liveLongPress["back"] != nil else { return }
      suppressBackTapUntil = CACurrentMediaTime() + 1.0
      UIImpactFeedbackGenerator(style: .medium).impactOccurred()
      dispatch("back:longPress")
    case .ended, .cancelled, .failed:
      if suppressBackTapUntil > 0 {
        suppressBackTapUntil = max(suppressBackTapUntil, CACurrentMediaTime() + 0.15)
      }
    default:
      break
    }
  }

  private func highlightedFilterImage(color: UIColor) -> UIImage {
    let size = CGSize(width: 34, height: 34)
    let glyph = UIImage(systemName: "line.3.horizontal.decrease", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    let hasRGB = color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    let luminance = 0.299 * red + 0.587 * green + 0.114 * blue
    let glyphColor: UIColor = !hasRGB || luminance >= 0.52 ? .black : .white
    return UIGraphicsImageRenderer(size: size).image { renderer in
      renderer.cgContext.setFillColor(color.cgColor)
      renderer.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
      if let glyph {
        glyph.withTintColor(glyphColor, renderingMode: .alwaysOriginal).draw(
          at: CGPoint(x: (size.width - glyph.size.width) / 2, y: (size.height - glyph.size.height) / 2)
        )
      }
    }.withRenderingMode(.alwaysOriginal)
  }

  private func dismissTopmostPresented() -> Bool {
    guard var presented = presentedViewController ?? flutter.presentedViewController else { return false }
    while let next = presented.presentedViewController { presented = next }
    guard !presented.isBeingDismissed else { return false }
    if let sheet = presented.presentationController as? JHSheetPresentationController { sheet.dismissSheet() }
    else { presented.dismiss(animated: true) }
    return true
  }

  private func prepareTabSelection(_ targetIndex: Int) {
    guard usesVerticalRail, !railBlocked, !covered,
          stacks.indices.contains(targetIndex),
          targetIndex != selectedIndex else { return }
    let outgoingButtons = (selectedNavigation.topViewController as? JHBarPage)?.buttons ?? []
    let targetNav = stacks[targetIndex]
    let targetPage = (targetNav.viewControllers.count == 1 ? targetNav.topViewController as? JHBarPage : nil) ?? JHBarPage()
    UIView.performWithoutAnimation {
      targetPage.configure(outgoingButtons, make: makeItem, animated: false)
      if targetNav.topViewController !== targetPage {
        targetNav.setViewControllers([targetPage], animated: false)
      }
      setVisibility(in: targetNav, buttons: outgoingButtons, animated: false)
    }
    selectTab(targetIndex)
    UIView.performWithoutAnimation { targetNav.navigationBar.layoutIfNeeded() }
  }

  private func prepareMoreSelection(symbol: String?) {
    guard usesVerticalRail, !railBlocked, !covered else { return }
    if let symbol {
      UIView.performWithoutAnimation { applyMoreSymbol(symbol) }
    }
    if let moreIndex = normalTabs.firstIndex(where: { $0.identifier == "browseTab:more" }) {
      prepareTabSelection(moreIndex)
    }
  }

  private func dispatch(_ action: String) {
    guard usesVerticalRail, !railBlocked else { return }
    if action == "back", CACurrentMediaTime() < suppressBackTapUntil {
      return
    }
    if action == "back" || action == "back:longPress" {
      if dismissTopmostPresented() { return }
      if nativeBrowseVisible && nativeBrowse.dismissOpenPopup() { return }
    }
    guard !covered else { return }
    if action == "search" {
      nativeBrowse.tapNavigation("search")
      return
    }
    if action.hasPrefix("browseTab:") {
      nativeBrowse.tapNavigation(String(action.dropFirst("browseTab:".count)))
      return
    }
    if nativeBrowseVisible {
      nativeBrowse.tapRail(action)
    } else {
      channel.invokeMethod("tap", arguments: action)
    }
  }

  func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
    if settingSelectedTab { return true }
    guard usesVerticalRail, !covered, !railHidesTabs, !bottomCoverAnimating, !routeBottomCoverActive else { return false }
    if tab.identifier == "browseTab:more" {
      // Keep the single Liquid Glass UIMenu on moreButton and never fall back to a second ActionSheet style.
      presentMoreMenu()
      return false
    }
    if tab.identifier.hasPrefix("browseTab:"),
       let tappedIndex = normalTabs.firstIndex(where: { $0 === tab }) {
      prepareTabSelection(tappedIndex)
    }
    dispatch(tab.identifier)
    return false
  }

  override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    bars.beginAppearanceTransition(true, animated: animated)
    flutter.beginAppearanceTransition(true, animated: animated)
  }
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    bars.endAppearanceTransition()
    flutter.endAppearanceTransition()
    didAppearFlutter = true
  }
  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    bars.beginAppearanceTransition(false, animated: animated)
    flutter.beginAppearanceTransition(false, animated: animated)
  }
  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    bars.endAppearanceTransition()
    flutter.endAppearanceTransition()
  }

  override var childForPreferredVerticalBarBehavior: UIViewController? { bars }
  override var preferredVerticalBarBehavior: UIVerticalBarBehavior { usesVerticalRail ? .automatic : .disabled }
  override var childForStatusBarStyle: UIViewController? { flutter }
  override var childForStatusBarHidden: UIViewController? { flutter }
  override var childForHomeIndicatorAutoHidden: UIViewController? { flutter }
  override var childForScreenEdgesDeferringSystemGestures: UIViewController? { flutter }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { flutter.supportedInterfaceOrientations }
}

func jhSettingsRailBottom(in viewport: UIView, trailing: CGFloat) -> CGFloat {
  guard #available(iOS 27.1, *), let rail = viewport.window?.rootViewController as? JHSystemRailController else { return 0 }
  let content = viewport.bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: trailing))
  return rail.tabsCovering(content, in: viewport)
}

@available(iOS 27.1, *)
private final class JHBarTabs: UITabBarController {
  var onLayout: (() -> Void)?

  override func viewDidLoad() {
    super.viewDidLoad()
    tabBarMinimizeBehavior = .never
    view.backgroundColor = .clear
    view.isOpaque = false
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    onLayout?()
  }
}

@available(iOS 27.1, *)
private final class JHBarEmptyTransition: NSObject, UIViewControllerAnimatedTransitioning {
  func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
    0.22
  }

  func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
    guard let toView = transitionContext.view(forKey: .to),
          let toController = transitionContext.viewController(forKey: .to) else {
      transitionContext.completeTransition(false)
      return
    }
    toView.frame = transitionContext.finalFrame(for: toController)
    transitionContext.containerView.addSubview(toView)
    guard transitionContext.isAnimated else {
      transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
      return
    }
    toView.alpha = 0.99
    let animator = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), curve: .easeInOut) {
      toView.alpha = 1
    }
    animator.addCompletion { _ in
      transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
    }
    animator.startAnimation()
  }
}

@available(iOS 27.1, *)
private final class JHBarNavigation: UINavigationController, UINavigationControllerDelegate {
  private var updateAfterTransition: (() -> Void)?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    view.isOpaque = false
    delegate = self
    interactivePopGestureRecognizer?.isEnabled = false
    interactiveContentPopGestureRecognizer?.isEnabled = false
  }

  func page(for route: Int) -> JHBarPage? {
    viewControllers.compactMap { $0 as? JHBarPage }.first { $0.route == route }
  }

  func afterTransition(_ update: @escaping () -> Void) {
    updateAfterTransition = update
  }

  func navigationController(
    _ navigationController: UINavigationController,
    animationControllerFor operation: UINavigationController.Operation,
    from fromVC: UIViewController,
    to toVC: UIViewController
  ) -> (any UIViewControllerAnimatedTransitioning)? {
    operation == .none ? nil : JHBarEmptyTransition()
  }

  func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
    let update = updateAfterTransition
    updateAfterTransition = nil
    if let update { DispatchQueue.main.async { update() } }
  }
}

@available(iOS 27.1, *)
private final class JHBarPage: UIViewController {
  var route: Int?
  var section: String?
  private(set) var buttons: [[String: Any]] = []
  private var previousButtons: NSArray = []
  private var previousDefinitions: [String: NSDictionary] = [:]
  private var items: [String: UIBarButtonItem] = [:]
  private var grouping: [String] = []
  private var overflowThreshold: CGFloat?
  private var visibleTrailLimit: Int?
  private var usesNavigationMenuForOverflow = false
  private var overflowReturn: UIAction?
  private var returnUsesNativeMenu = false
  private lazy var deferredOverflow = UIDeferredMenuElement.uncached { [weak self] completion in
    completion(self?.overflowEntries() ?? [])
  }

  var backItem: UIBarButtonItem? { items["back"] }

  var detailMenuReturn: UIAction? {
    items["detailMore"] != nil && overflowThreshold == nil ? overflowReturn : nil
  }

  var navigationMenuReturn: UIAction? {
    guard returnUsesNativeMenu, detailMenuReturn == nil,
          overflowThreshold == nil || usesNavigationMenuForOverflow else { return nil }
    return overflowReturn
  }

  var navigationMenuOverflow: [UIMenuElement] {
    if usesNavigationMenuForOverflow { return overflowEntries() }
    return navigationMenuReturn.map { [$0] } ?? []
  }

  override func loadView() {
    view = UIView()
    view.isOpaque = false
    view.backgroundColor = .clear
  }

  func configure(_ buttons: [[String: Any]], make: ([String: Any], String, UIBarButtonItem?) -> UIBarButtonItem, animated: Bool = false) {
    let definitions = buttons as NSArray
    guard previousButtons != definitions else { return }
    previousButtons = definitions
    self.buttons = buttons
    navigationItem.navigationBarMinimization.minimizationBehavior = .never
    var kept = [String: UIBarButtonItem]()
    var nextDefinitions = [String: NSDictionary]()
    var nextGrouping = [String]()
    for data in buttons {
      guard let id = data["id"] as? String else { continue }
      let visualDefinition = JHSystemRailController.singleButtonVisualSignature(data) as NSDictionary
      let menu = (data["menu"] as? [[String: Any]])?.isEmpty == false || data["hasMenu"] as? Bool == true
      let lookupID: String
      if items[id] != nil {
        lookupID = id
      } else if id == "downloadSearch", items["search"] != nil {
        lookupID = "search"
      } else if id == "search", items["downloadSearch"] != nil {
        lookupID = "downloadSearch"
      } else {
        lookupID = id
      }
      let wasMenu = previousDefinitions[lookupID]?["hasMenu"] as? Bool == true
      let hasLongPress = data["longPressTitle"] != nil
      let wasLongPress = previousDefinitions[lookupID]?["hasLongPress"] as? Bool == true
      let existing = (menu == wasMenu && hasLongPress == wasLongPress) ? items[lookupID] : nil
      let item: UIBarButtonItem
      if let existing, lookupID == id, visualDefinition == previousDefinitions[id] {
        item = existing
      } else {
        item = make(data, id, existing)
      }
      kept[id] = item
      nextDefinitions[id] = visualDefinition
      let groupKey = (id == "search" || id == "downloadSearch") ? "search" : id
      nextGrouping.append("\(groupKey):\(item.sharesBackground):\(item.style.rawValue)")
    }
    items = kept
    previousDefinitions = nextDefinitions
    if grouping != nextGrouping {
      overflowThreshold = nil
      visibleTrailLimit = nil
      usesNavigationMenuForOverflow = false
      grouping = nextGrouping
      arrangeButtons(animated: animated)
    } else {
      updateOverflowMenu()
    }
  }

  private var trailingIDs: [String] {
    buttons.compactMap { $0["id"] as? String }.filter { $0 != "back" && items[$0] != nil }
  }

  private var visibleTrailingIDs: [String] {
    let all = trailingIDs
    guard let limit = visibleTrailLimit else { return all }
    return Array(all.prefix(max(0, min(limit, all.count))))
  }

  private var overflowTrailingIDs: [String] {
    let all = trailingIDs
    guard let limit = visibleTrailLimit, limit < all.count else { return [] }
    return Array(all.dropFirst(max(0, limit)))
  }

  func actionBottom(in view: UIView, estimatedTop: CGFloat) -> CGFloat {
    let back = items["back"]
    let visibleItems = visibleTrailingIDs.compactMap { items[$0] }
    let current = [back].compactMap { $0 } + visibleItems
    var frames = current.compactMap { item -> CGRect? in
      if let custom = item.customView, custom.window != nil {
        return custom.convert(custom.bounds, to: view)
      }
      return item.frame(in: view)
    }
    if let overflow = navigationItem.overflowPresentationSource?.frame(in: view) { frames.append(overflow) }
    if let maxY = frames.filter({ !$0.isEmpty && $0.midX > view.bounds.midX && $0.width < 100 }).map(\.maxY).max() {
      return maxY
    }
    let hasOverflowButton = !overflowTrailingIDs.isEmpty && !usesNavigationMenuForOverflow
    let count = current.count + (hasOverflowButton ? 1 : 0)
    return count == 0 ? 0 : estimatedTop + CGFloat(count) * 58
  }

  func fitActions(in view: UIView, limit: CGFloat, estimatedTop: CGFloat, reservesSlot: Bool, hasNavigationMenu: Bool) {
    if let threshold = overflowThreshold {
      if !reservesSlot || limit >= threshold + 8 {
        overflowThreshold = nil
        visibleTrailLimit = nil
        usesNavigationMenuForOverflow = false
        arrangeButtons()
      } else {
        updateOverflowLayout(limit: limit, estimatedTop: estimatedTop, hasNavigationMenu: hasNavigationMenu)
      }
      return
    }
    let allTrailing = trailingIDs
    guard reservesSlot, !allTrailing.isEmpty else { return }
    let bottom = actionBottom(in: view, estimatedTop: estimatedTop)
    guard bottom > limit else { return }
    let canReduceItemCount = allTrailing.count > 1
    guard canReduceItemCount || (hasNavigationMenu && limit < estimatedTop + CGFloat(items.count) * 56) else { return }
    overflowThreshold = bottom
    updateOverflowLayout(limit: limit, estimatedTop: estimatedTop, hasNavigationMenu: hasNavigationMenu, force: true)
  }

  private func updateOverflowLayout(limit: CGFloat, estimatedTop: CGFloat, hasNavigationMenu: Bool, force: Bool = false) {
    let allTrailing = trailingIDs
    let backCount = items["back"] == nil ? 0 : 1
    let availableSlots = max(0, Int(floor((limit - estimatedTop) / 56)) - backCount)
    let usesMenu = hasNavigationMenu && availableSlots < 1
    let nextVisibleLimit: Int
    if usesMenu {
      nextVisibleLimit = 0
    } else if allTrailing.count <= availableSlots {
      nextVisibleLimit = allTrailing.count
    } else {
      // Reserve 1 slot for the trailing overflow button while keeping as many leading high-frequency buttons independent as fit.
      nextVisibleLimit = max(0, min(allTrailing.count - 1, availableSlots - 1))
    }
    guard force || visibleTrailLimit != nextVisibleLimit || usesNavigationMenuForOverflow != usesMenu else { return }
    visibleTrailLimit = nextVisibleLimit
    usesNavigationMenuForOverflow = usesMenu
    arrangeButtons()
    navigationController?.navigationBar.layoutIfNeeded()
  }

  func setOverflowReturn(_ action: UIAction?, useNativeMenu: Bool) {
    guard action?.title != overflowReturn?.title || useNativeMenu != returnUsesNativeMenu else { return }
    overflowReturn = action
    returnUsesNativeMenu = useNativeMenu
    updateOverflowMenu()
  }

  private func overflowEntries() -> [UIMenuElement] {
    var entries: [UIMenuElement] = []
    for id in overflowTrailingIDs {
      guard let item = items[id] else { continue }
      if let menu = item.menu {
        entries.append(UIMenu(title: item.accessibilityLabel ?? "", children: menu.children))
      } else if let action = item.primaryAction {
        entries.append(action)
      }
    }
    if let overflowReturn, detailMenuReturn == nil { entries.append(overflowReturn) }
    return entries
  }

  private func updateOverflowMenu() {
    let showsOverflow = (!overflowTrailingIDs.isEmpty && !usesNavigationMenuForOverflow)
      || (!returnUsesNativeMenu && overflowReturn != nil && detailMenuReturn == nil)
    let menu = showsOverflow ? deferredOverflow : nil
    if navigationItem.additionalOverflowItems !== menu { navigationItem.additionalOverflowItems = menu }
  }

  private func arrangeButtons(animated: Bool = false) {
    if !navigationItem.hidesBackButton { navigationItem.hidesBackButton = true }
    if navigationItem.leftBarButtonItem !== items["back"] {
      navigationItem.setLeftBarButton(items["back"], animated: animated)
    }
    var groupItems: [UIBarButtonItem] = []
    var groups: [UIBarButtonItemGroup] = []
    for id in visibleTrailingIDs {
      guard let item = items[id] else { continue }
      let independent = id == "filter" || id == "search" || id == "downloadSearch" || !item.sharesBackground
      if independent {
        if !groupItems.isEmpty {
          groups.append(.fixedGroup(items: groupItems))
          groupItems = []
        }
        groups.append(item.creatingFixedGroup())
      } else {
        groupItems.append(item)
      }
    }
    if !groupItems.isEmpty { groups.append(.fixedGroup(items: groupItems)) }
    navigationItem.trailingItemGroups = groups
    if animated, let bar = navigationController?.navigationBar, bar.window != nil {
      bar.setNeedsLayout()
      UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
        bar.layoutIfNeeded()
      }
    }
    updateOverflowMenu()
  }
}

private final class JHChromeSurface: UIView {
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard let hit = super.hitTest(point, with: event) else { return nil }
    var target: UIView? = hit
    while let candidate = target, candidate !== self {
      if candidate is UIControl || (candidate.isAccessibilityElement && candidate.accessibilityTraits.contains(.button)) {
        return hit
      }
      target = candidate.superview
    }
    return nil
  }
}

// All pages use the same display-based status axis: native on the cover,
// horizontal on the inner display. Reader visibility follows immersive mode.
class JHFlutterViewController: FlutterViewController {
  private static let launchAppearanceKey = "jhentai.launchAppearance"
  private var usesHorizontalBars = false
  private var readerActive = false
  private var readerImmersive = false
  private var quickSearchDrawerVisible = false
  private var geometryChannel: FlutterMethodChannel?
  private var lastGeometry: NSDictionary?
  private var geometryPending = false

  override func viewDidLoad() {
    super.viewDidLoad()
    let appearance = UserDefaults.standard.dictionary(forKey: Self.launchAppearanceKey)
    let background = UIColor { traits in
      let dark = (appearance?["darkOverride"] as? Bool) ?? (traits.userInterfaceStyle == .dark)
      return jhDetailColor(appearance?[dark ? "dark" : "light"]) ??
        UIColor(named: "LaunchBackground")?.resolvedColor(with: traits) ?? .systemBackground
    }
    view.backgroundColor = background
    geometryChannel = FlutterMethodChannel(name: "top.jtmonster.jhentai/window_geometry", binaryMessenger: binaryMessenger)
    geometryChannel?.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "getGeometry":
        result(self?.windowGeometry())
      case "saveLaunchAppearance":
        if var appearance = call.arguments as? [String: Any] {
          if appearance["darkOverride"] is NSNull { appearance.removeValue(forKey: "darkOverride") }
          UserDefaults.standard.set(appearance, forKey: JHFlutterViewController.launchAppearanceKey)
        }
        result(nil)
      case "setQuickSearchDrawerVisible":
        guard let self, let visible = call.arguments as? Bool else { result(nil); return }
        if #available(iOS 27.1, *), let host = self.parent as? JHSystemRailController {
          host.syncDrawerStatus(requested: visible)
        } else {
          self.setDrawerStatusHidden(visible)
        }
        result(nil)
      case "setReaderState":
        guard let self else { result(nil); return }
        guard let state = call.arguments as? [String: Any] else {
          result(FlutterError(code: "invalid_reader_state", message: "Expected reader state", details: nil))
          return
        }
        let active = state["active"] as? Bool ?? false
        let immersive = active && (state["immersive"] as? Bool ?? false)
        self.readerActive = active
        self.readerImmersive = immersive
        self.updateBarConfiguration(for: self.view.bounds.size)
        self.refreshStatusBarAppearance()
        self.scheduleGeometryUpdate()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    updateBarConfiguration(for: view.bounds.size)
  }

  override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
    super.viewWillTransition(to: size, with: coordinator)
    updateBarConfiguration(for: size)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Covers display changes while backgrounded and resizes without rotation.
    updateBarConfiguration(for: view.bounds.size)
    scheduleGeometryUpdate()
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    scheduleGeometryUpdate()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    scheduleGeometryUpdate()
  }

  func setDrawerStatusHidden(_ hidden: Bool, animated: Bool = true, notifyFlutter: Bool = true) {
    guard quickSearchDrawerVisible != hidden else { return }
    quickSearchDrawerVisible = hidden
    if !usesHorizontalBars {
      if animated, !UIAccessibility.isReduceMotionEnabled {
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
          self.refreshStatusBarAppearance()
        }
      } else {
        UIView.performWithoutAnimation {
          self.refreshStatusBarAppearance()
        }
      }
    }
    if notifyFlutter { scheduleGeometryUpdate() }
  }

  private func refreshStatusBarAppearance() {
    setNeedsStatusBarAppearanceUpdate()
    parent?.setNeedsStatusBarAppearanceUpdate()
    tabBarController?.setNeedsStatusBarAppearanceUpdate()
  }

  private func scheduleGeometryUpdate() {
    guard !geometryPending else { return }
    geometryPending = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.geometryPending = false
      guard let packet = self.windowGeometry() else { return }
      let dictionary = packet as NSDictionary
      guard self.lastGeometry?.isEqual(to: packet) != true else { return }
      self.lastGeometry = dictionary
      self.geometryChannel?.invokeMethod("geometryChanged", arguments: packet)
    }
  }

  private func windowGeometry() -> [String: Any]? {
    guard isViewLoaded, let window = view.window, let scene = window.windowScene else { return nil }
    let manager = scene.statusBarManager
    let status = view.convert(manager?.statusBarFrame ?? .zero, from: scene.coordinateSpace)
    let safe = view.safeAreaInsets
    let frame = view.convert(view.bounds, to: window)
    return [
      "width": view.bounds.width, "height": view.bounds.height,
      "statusBar": ["x": status.minX, "y": status.minY, "width": status.width, "height": status.height],
      "safeArea": ["top": safe.top, "right": safe.right, "bottom": safe.bottom, "left": safe.left],
      "horizontalBars": usesHorizontalBars, "statusBarHidden": manager?.isStatusBarHidden ?? true,
      "supportsLiquidGlass": {
        if #available(iOS 26.0, *) { return true }
        return false
      }(),
      "supportsSystemRail": {
        if #available(iOS 27.1, *), let host = window.rootViewController as? JHSystemRailController {
          return host.usesVerticalRail
        }
        return false
      }(),
      "isDuoDevice": JHDeviceIdentity.isDuo(modelIdentifier: JHDeviceIdentity.modelIdentifier),
      "deviceModelIdentifier": JHDeviceIdentity.modelIdentifier,
      "readerActive": readerActive, "readerImmersive": readerImmersive,
      "viewFrameInWindow": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height],
      "windowWidth": window.bounds.width, "windowHeight": window.bounds.height,
      "displayScale": traitCollection.displayScale,
    ]
  }

  private func updateBarConfiguration(for size: CGSize) {
    // Duo uses the native vertical bar layout on both cover and unfolded inner displays.
    let horizontal = !JHDeviceIdentity.isDuo(modelIdentifier: JHDeviceIdentity.modelIdentifier) && min(size.width, size.height) >= 600
    guard horizontal != usesHorizontalBars else { return }
    usesHorizontalBars = horizontal
    if quickSearchDrawerVisible {
      refreshStatusBarAppearance()
    }
    if #available(iOS 27.1, *) {
      setNeedsUpdateOfVerticalBarConfiguration()
      parent?.setNeedsUpdateOfVerticalBarConfiguration()
      tabBarController?.setNeedsUpdateOfVerticalBarConfiguration()
    }
  }

  override var prefersStatusBarHidden: Bool {
    (!usesHorizontalBars && quickSearchDrawerVisible) || readerImmersive || super.prefersStatusBarHidden
  }

  override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation {
    UIAccessibility.isReduceMotionEnabled ? .none : .fade
  }

  @available(iOS 27.1, *)
  override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
    usesHorizontalBars ? .disabled : .automatic
  }
}
