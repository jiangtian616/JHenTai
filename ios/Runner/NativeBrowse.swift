import Flutter
import UIKit

private enum JHBrowseSection: String, CaseIterable {
  case home, ranklist, popular, favorite, watched, history, download, setting

  var hosted: Bool { self == .download }

  var symbol: String {
    switch self {
    case .home: "house.fill"
    case .ranklist: "chart.bar.fill"
    case .popular: "flame.fill"
    case .favorite: "heart.fill"
    case .watched: "eye.fill"
    case .history: "clock.fill"
    case .download: "arrow.down.circle.fill"
    case .setting: "gearshape.fill"
    }
  }

  func transition(to destination: Self) -> UINavigationController.Operation {
    let sections = Self.allCases
    return sections.firstIndex(of: self)! < sections.firstIndex(of: destination)! ? .push : .pop
  }
}

@available(iOS 27.1, *)
enum JHBottomCoverPhase {
  case prepare(covering: Bool, page: UIView, fade: Bool)
  case fade(covering: Bool)
  case complete(covered: Bool)
}

@available(iOS 27.1, *)
final class JHNativeBrowse {
  typealias Packet = [String: Any]
  private static let navigationEntries: [(section: String, symbol: String)] = [
    ("home", "house.fill"), ("ranklist", "chart.bar.fill"), ("popular", "flame.fill"),
    ("more", "ellipsis"),
  ]

  private weak var host: UIViewController?
  private weak var flutterSurface: UIView?
  private var sectionSnapshot: JHSectionSnapshot?
  private var sectionAnimator: UIViewPropertyAnimator?
  private weak var sectionIncomingView: UIView?
  private let settingSubpages = NSMapTable<NSString, JHBrowseSettingSubpage>.strongToWeakObjects()
  private var settingSubpageGeneration = 0
  private var lastHeaderCenter: CGFloat?
  private var sectionGeneration = 0
  private let channel: FlutterMethodChannel
  private let sessionVisibilityChanged: (Bool, Bool) -> Void
  private let updateRail: (Packet) -> Void
  private let updateDrawerEdge: (CGFloat?, Bool) -> Void
  private let setNavigationInteraction: (Bool) -> Void
  private let updateBottomCover: (JHBottomCoverPhase) -> Void
  private(set) var flutterRouteName: String?
  private var container: JHBrowseColumns?
  private var drawer: JHQuickSearchDrawer?
  private var visible = false
  private var flutterRouteCovered = false
  private var returningToNative = false
  private var reading = false
  private var privacyCovered = false
  private var lockRoute = false
  private var railBlocked = false
  private weak var currentToast: UIView?
  private var readerExitAnimator: UIViewPropertyAnimator?
  private weak var readerExitSnapshot: UIView?
  var isEnabled: Bool { container != nil }
  var isBottomCoverTransitioning: Bool { container?.isBottomCoverTransitioning == true }
  var isFlutterPopupCover: Bool { flutterRouteCovered && flutterRouteName == nil && !lockRoute && !privacyCovered }
  var selectedSection: String { container?.section.rawValue ?? "home" }
  fileprivate var configuration: Packet = [:]
  fileprivate var cachedSearchHistory: [Packet] = []

  init(
    host: UIViewController, flutterSurface: UIView, messenger: FlutterBinaryMessenger,
    visibility: @escaping (Bool, Bool) -> Void, rail: @escaping (Packet) -> Void, drawerEdge: @escaping (CGFloat?, Bool) -> Void,
    navigationInteraction: @escaping (Bool) -> Void,
    bottomCover: @escaping (JHBottomCoverPhase) -> Void = { _ in }
  ) {
    self.host = host
    self.flutterSurface = flutterSurface
    sessionVisibilityChanged = visibility
    updateRail = rail
    updateDrawerEdge = drawerEdge
    setNavigationInteraction = navigationInteraction
    updateBottomCover = bottomCover
    channel = FlutterMethodChannel(name: "jhentai/native_browse", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, let packet = call.arguments as? Packet else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "start": result(self.start(packet))
      case "showToast": result(self.showToast(packet))
      case "stop":
        self.stop()
        result(nil)
      case "presentSearchForm":
        self.presentForm(packet, save: { _, config, done in done(nil); result(config) }, cancelled: { result(nil) })
      case "navigationSettings":
        self.applyNavigationSettings(packet)
        result(nil)
      case "settingSubpageRows":
        if let id = packet["id"] as? String,
           let page = self.settingSubpages.object(forKey: id as NSString) {
          page.applyRows(packet)
        }
        result(nil)
      case "pushSettingSubpage":
        if let route = packet["route"] as? String {
          let title = packet["title"] as? String ?? ""
          let nested = packet["nested"] as? Bool ?? true
          self.openSettingSubpage(route, title: title, nested: nested)
        }
        result(nil)
      case "updatePalette":
        if let palette = packet["palette"] as? Packet {
          self.applyPalette(palette)
        }
        result(nil)
      case "setFlutterCover":
        let oldRoute = self.flutterRouteName
        let covered = packet["route"] as? Bool
        let wasReturning = self.returningToNative
        if self.returningToNative, covered == true {
          // Ignore stale cover frames emitted while Flutter is still popping back to home.
          result(nil)
          return
        }
        if covered == false { self.returningToNative = false }
        if let covered {
          self.flutterRouteCovered = covered
          self.flutterRouteName = covered ? packet["routeName"] as? String : nil
        }
        if let locked = packet["lock"] as? Bool { self.lockRoute = locked }
        if let covered = packet["privacy"] as? Bool { self.privacyCovered = covered }
        let leavingReader = oldRoute == "/read" && covered == false && !wasReturning
        if !self.syncVisibility(animateReaderExit: leavingReader), self.isEnabled, oldRoute != self.flutterRouteName {
          self.sessionVisibilityChanged(self.visible, self.railBlocked)
        }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit { channel.setMethodCallHandler(nil) }

  // Return false when Flutter owns the foreground, so only one layer presents a toast.
  private func showToast(_ packet: Packet) -> Bool {
    guard visible, !railBlocked, let host, let text = packet["text"] as? String, !text.isEmpty else { return false }
    var presenter = host
    while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
    guard let surface = presenter.viewIfLoaded, surface.window != nil else { return false }
    currentToast?.removeFromSuperview()
    let bubble = UIView()
    bubble.isUserInteractionEnabled = false
    bubble.backgroundColor = jhDetailColor(palette["foreground"]) ?? .label
    let label = UILabel()
    label.text = text
    label.textColor = jhDetailColor(palette["background"]) ?? .systemBackground
    label.font = .preferredFont(forTextStyle: .subheadline)
    label.textAlignment = .center
    label.numberOfLines = 0
    bubble.addSubview(label)
    surface.addSubview(bubble)
    currentToast = bubble
    label.translatesAutoresizingMaskIntoConstraints = false
    bubble.translatesAutoresizingMaskIntoConstraints = false
    let centered = packet["center"] as? Bool == true
    let anchor = centered ? bubble.centerYAnchor.constraint(equalTo: surface.centerYAnchor)
      : bubble.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -150)
    anchor.priority = .defaultHigh
    NSLayoutConstraint.activate([
      bubble.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
      bubble.widthAnchor.constraint(lessThanOrEqualTo: surface.widthAnchor, constant: -48),
      bubble.bottomAnchor.constraint(lessThanOrEqualTo: surface.keyboardLayoutGuide.topAnchor, constant: -8),
      bubble.topAnchor.constraint(greaterThanOrEqualTo: surface.safeAreaLayoutGuide.topAnchor, constant: 8),
      anchor,
      label.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 16),
      label.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -16),
      label.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 8),
      label.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -8),
    ])
    surface.layoutIfNeeded()
    bubble.layer.cornerRadius = min(25, bubble.bounds.height / 2)
    UIAccessibility.post(notification: .announcement, argument: text)
    let duration: Double = packet["short"] as? Bool == false ? 2 : 1
    UIView.animate(withDuration: 0.15, delay: duration, options: [.curveEaseOut]) {
      bubble.alpha = 0
    } completion: { _ in bubble.removeFromSuperview() }
    return true
  }

  private func start(_ packet: Packet) -> Bool {
    if container != nil { return true }
    guard let host else { return false }
    configuration = packet
    let home = JHBrowseListPage(browse: self, input: .home)
    let columns = JHBrowseColumns(home: home, backSwipe: packet["backEnabled"] as? Bool != false)
    container = columns
    columns.changed = { [weak self] in self?.publishRail(for: $0) }
    columns.interactionChanged = setNavigationInteraction
    columns.bottomCoverChanged = updateBottomCover
    let style: UIUserInterfaceStyle = palette["dark"] as? Bool == true ? .dark : .light
    let outline = jhDetailColor(palette["emptyStar"]) ?? .secondaryLabel
    let secondary = jhDetailColor(palette["secondary"]) ?? .secondaryLabel
    columns.applyTheme(style: style, background: background, outline: outline, secondary: secondary)
    host.addChild(columns)
    columns.beginAppearanceTransition(true, animated: false)
    columns.view.frame = host.view.bounds
    columns.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    columns.view.isHidden = true
    host.view.addSubview(columns.view)
    columns.didMove(toParent: host)
    columns.endAppearanceTransition()
    drawer = JHQuickSearchDrawer(browse: self, container: columns)
    columns.didLayOut = { [weak self] in
      self?.drawer?.updateLayout()
      self?.publishHeaderCenter()
    }
    prefetchSearchHistory()
    if !syncVisibility() { sessionVisibilityChanged(visible, railBlocked) }
    return true
  }

  fileprivate func prefetchSearchHistory(delay: TimeInterval = 0) {
    let work: () -> Void = { [weak self] in
      self?.request("searchHistory", [:]) { [weak self] result in
        guard let self, let list = result as? [Packet] else { return }
        self.cachedSearchHistory = list
      }
    }
    if delay > 0 {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    } else {
      work()
    }
  }

  private func finishReaderExitAnimation() {
    readerExitAnimator?.stopAnimation(true)
    readerExitAnimator = nil
    readerExitSnapshot?.removeFromSuperview()
    readerExitSnapshot = nil
    container?.view.transform = .identity
  }

  private func stop() {
    guard let columns = container else { return }
    cancelSectionSlide()
    finishReaderExitAnimation()
    drawer?.teardown()
    drawer = nil
    columns.willMove(toParent: nil)
    columns.view.removeFromSuperview()
    columns.removeFromParent()
    container = nil
    setNavigationInteraction(false)
    if !syncVisibility() { sessionVisibilityChanged(visible, railBlocked) }
  }

  @discardableResult
  private func syncVisibility(animateReaderExit: Bool = false, snapshotFlutterOnly: Bool = false) -> Bool {
    let blocked = lockRoute || privacyCovered
    if blocked { cancelSectionSlide() }
    let show = container != nil && !blocked && !flutterRouteCovered
    guard visible != show || railBlocked != blocked else { return false }
    let wasVisible = visible
    let snapshotSource: UIView? = snapshotFlutterOnly ? flutterSurface : host?.view
    let readerSnapshot: UIView? = (!wasVisible && show && animateReaderExit && !UIAccessibility.isReduceMotionEnabled)
      ? snapshotSource?.snapshotView(afterScreenUpdates: false)
      : nil
    finishReaderExitAnimation()
    if visible && blocked { host?.presentedViewController?.dismiss(animated: false) }
    railBlocked = blocked
    visible = show
    if !show {
      currentToast?.removeFromSuperview()
      drawer?.reset()
      container?.view.endEditing(true)
    }
    container?.view.isHidden = !show
    if show { publishRail(for: container?.activePage) }
    sessionVisibilityChanged(show, blocked)
    if let readerSnapshot, let hostView = host?.view, let containerView = container?.view, !hostView.bounds.isEmpty {
      let width = hostView.bounds.width * (hostView.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1)
      readerSnapshot.frame = snapshotFlutterOnly ? (flutterSurface?.frame ?? hostView.bounds) : hostView.bounds
      readerSnapshot.isUserInteractionEnabled = false
      if snapshotFlutterOnly, let parent = containerView.superview {
        parent.insertSubview(readerSnapshot, aboveSubview: containerView)
      } else {
        hostView.addSubview(readerSnapshot)
      }
      containerView.transform = CGAffineTransform(translationX: -width / 3, y: 0)
      readerExitSnapshot = readerSnapshot
      let timing = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.22, y: 1.0), controlPoint2: CGPoint(x: 0.36, y: 1.0))
      let animator = UIViewPropertyAnimator(duration: 0.24, timingParameters: timing)
      animator.isUserInteractionEnabled = true
      animator.addAnimations {
        containerView.transform = .identity
        readerSnapshot.transform = CGAffineTransform(translationX: width, y: 0)
      }
      animator.addCompletion { [weak self] _ in
        containerView.transform = .identity
        readerSnapshot.removeFromSuperview()
        if self?.readerExitSnapshot === readerSnapshot { self?.readerExitSnapshot = nil }
        self?.readerExitAnimator = nil
      }
      readerExitAnimator = animator
      animator.startAnimation()
    }
    return true
  }

  fileprivate var wide: Bool {
    guard let size = host?.view.bounds.size else { return false }
    return min(size.width, size.height) >= 600
  }

  private func applyPalette(_ next: Packet) {
    guard isEnabled else { return }
    configuration["palette"] = next
    let style: UIUserInterfaceStyle = next["dark"] as? Bool == true ? .dark : .light
    let outline = jhDetailColor(next["emptyStar"]) ?? .secondaryLabel
    let secondary = jhDetailColor(next["secondary"]) ?? .secondaryLabel
    container?.applyTheme(style: style, background: background, outline: outline, secondary: secondary)
    drawer?.applyTheme()
    if visible {
      publishRail(for: container?.activePage)
    } else {
      sessionVisibilityChanged(visible, railBlocked)
    }
  }

  private func publishRail(for page: UIViewController?) {
    guard visible, let page else { return }
    func button(_ id: String, _ symbol: String, _ label: String) -> Packet {
      ["id": id, "symbol": symbol, "label": self.label(label)]
    }
    var items: [Packet] = []
    var seenIDs = Set<String>()
    func appendUnique(_ entry: Packet) {
      guard let id = entry["id"] as? String, seenIDs.insert(id).inserted else { return }
      items.append(entry)
    }
    let isRoot = page === container?.rootPage
    if !isRoot {
      var back = button("back", "chevron.left", "back")
      let rootSection = container?.section ?? .home
      back["longPressTitle"] = label(rootSection.rawValue)
      back["longPressSymbol"] = rootSection.symbol
      appendUnique(back)
    }
    // Root navigation follows the left column. Local actions still belong
    // to the visible detail/comment page, including its own back button.
    let primaryColumn = container?.isExpanded == true ? container?.primaryColumnPage : nil
    let primary = container?.isExpanded == true ? container?.primaryListPage : nil
    let list = primary ?? (page as? JHBrowseListPage)
    if page is JHBrowseCommentPreview { appendUnique(button("addComment", "plus", "newComment")) }
    list?.sectionActions().forEach(appendUnique)
    if list?.isSearchEditor == true { appendUnique(button("quickSearch", "sidebar.right", "quickSearch")) }
    let searchActive = list?.isSearchEditor == true || list?.isSearchResults == true
    let navigationOwner: UIViewController = primaryColumn ?? page
    let hideTabs = navigationOwner !== container?.rootPage || JHBrowseColumns.hidesBottomChrome(navigationOwner)
    let hideSearch = hideTabs || container?.section == .setting
    updateRail([
      "route": ObjectIdentifier(page).hashValue,
      "section": container?.section.rawValue ?? "nativeBrowse",
      "sectionRoot": isRoot,
      "searchActive": searchActive,
      "hideTabs": hideTabs,
      "hideSearch": hideSearch,
      "buttons": items,
      "returnAction": shouldShowReturn(for: page) ? ["label": label("returnLabel")] : [:],
      "tabs": railTabs,
      "selected": 0,
      "dark": palette["dark"] as Any,
      "tint": palette["accent"] as Any,
      "background": palette["background"] as Any,
    ])
  }

  fileprivate func shouldShowReturn(for page: UIViewController) -> Bool {
    let pastThreshold: Bool
    let towardTop: Bool
    if let list = page as? JHBrowseListPage {
      guard !list.isHome else { return false }
      pastThreshold = list.scrollPosition.offset > 140
      towardTop = list.scrollPosition.towardTop
    } else if let detail = page as? JHBrowseDetailPage {
      pastThreshold = detail.returnPosition.pastThreshold
      towardTop = detail.returnPosition.towardTop
    } else {
      return false
    }
    guard pastThreshold else { return false }
    switch configuration["returnMode"] as? String {
    case "always": return false
    case "scrollDown": return towardTop
    case "scrollUp": return !towardTop
    default: return true
    }
  }

  fileprivate func detailReturnPositionChanged(_ page: JHBrowseDetailPage, pastThreshold: Bool, towardTop: Bool) {
    let wasVisible = shouldShowReturn(for: page)
    page.returnPosition = (pastThreshold, towardTop)
    if wasVisible != shouldShowReturn(for: page) { refreshRail(for: page) }
  }

  fileprivate var simpleDashboardMode: Bool {
    configuration["simpleDashboardMode"] as? Bool == true
  }

  fileprivate func presentUnifiedSheet(
    from presenter: UIViewController? = nil,
    content: UIViewController,
    title: String,
    leadingButtons: [JHSheetHeaderButton],
    trailingButtons: [JHSheetHeaderButton],
    compactHeight: CGFloat,
    wideSize: CGSize,
    expandable: Bool,
    overridePalette: Packet? = nil
  ) {
    let targetPresenter = presenter ?? host
    guard let targetPresenter, targetPresenter.presentedViewController == nil else { return }
    let activePalette = overridePalette ?? palette
    let isDark = (activePalette["dark"] as? Bool) ?? (palette["dark"] as? Bool) ?? (targetPresenter.traitCollection.userInterfaceStyle == .dark)
    let accent = jhDetailColor(activePalette["accent"]) ?? jhDetailColor(palette["accent"]) ?? .tintColor
    let foreground = jhDetailColor(activePalette["foreground"]) ?? jhDetailColor(palette["foreground"]) ?? (isDark ? .white : .label)
    let secondary = jhDetailColor(activePalette["secondary"]) ?? jhDetailColor(palette["secondary"]) ?? .secondaryLabel
    let container = JHSheetContainerController(
      content: content,
      title: title,
      leadingButtons: leadingButtons,
      trailingButtons: trailingButtons,
      isDark: isDark,
      accent: accent,
      foreground: foreground,
      secondary: secondary,
      showGrabber: !wide
    )
    if wide {
      container.modalPresentationStyle = .formSheet
      container.preferredContentSize = wideSize
      targetPresenter.jhPresentWithBackdrop(container)
      return
    } else {
      let safeBottom = targetPresenter.view.safeAreaInsets.bottom
      let maxOuter = max(240, targetPresenter.view.bounds.height - targetPresenter.view.safeAreaInsets.top - 16)
      let desired = compactHeight + safeBottom
      let resolvedCompact = min(desired, maxOuter * 0.78)
      let actuallyExpandable = expandable && desired > resolvedCompact + 8
      container.installSheetPresentation(
        compactHeight: resolvedCompact,
        expandable: actuallyExpandable
      )
    }
    targetPresenter.jhPresentDrawer(container)
  }

  fileprivate func presentForm(
    _ packet: Packet,
    save: @escaping (String, Packet, @escaping (String?) -> Void) -> Void,
    delete: ((@escaping (String?) -> Void) -> Void)? = nil,
    cancelled: @escaping () -> Void = {}
  ) {
    guard let host, host.presentedViewController == nil, !railBlocked else { cancelled(); return }
    var schema = packet
    let formPalette = (packet["palette"] as? Packet) ?? palette
    schema["palette"] = formPalette
    let page = JHSearchFormController(schema: schema, suggest: { [weak self] term, result in
      self?.request("searchCompletions", ["keyword": term], completion: result)
    }, save: save, delete: delete, cancelled: cancelled)
    var leading = [JHSheetHeaderButton(title: page.formLabel("cancel")) { [weak page] in page?.triggerCancel() }]
    if page.hasDeleteAction {
      leading.append(JHSheetHeaderButton(symbol: "trash.fill", accessibilityLabel: page.formLabel("delete"), destructive: true) { [weak page] in
        page?.triggerDelete()
      })
    }
    let trailing = [
      JHSheetHeaderButton(title: page.formLabel("reset")) { [weak page] in page?.triggerReset() },
      JHSheetHeaderButton(title: page.formLabel("confirm"), prominent: true) { [weak page] in page?.triggerConfirm() },
    ]
    let contentHeight = JHSheetContainerController.headerHeight + page.estimatedContentHeight()
    presentUnifiedSheet(
      from: host,
      content: page,
      title: page.formTitle,
      leadingButtons: leading,
      trailingButtons: trailing,
      compactHeight: contentHeight,
      wideSize: CGSize(width: 440, height: min(520, max(280, contentHeight))),
      expandable: !page.isFavoriteForm,
      overridePalette: formPalette
    )
  }

  var railTabs: [Packet] {
    guard configuration["showTabs"] as? Bool != false else { return [] }
    return Self.navigationEntries.map {
      ["id": "browseTab:\($0.section)", "label": label($0.section), "symbol": $0.symbol]
    }
  }

  var menuItems: [Packet] {
    let navigationIDs = Set(Self.navigationEntries.map(\.section) + ["search"])
    let sections = configuration["sections"] as? [Packet] ?? []
    return sections.filter { item in
      guard let id = item["id"] as? String else { return false }
      return !navigationIDs.contains(id)
    }
  }
  var activeMenuItem: Packet? {
    let section = visible ? selectedSection : String(flutterRouteName?.dropFirst().prefix { $0 != "/" && $0 != "_" } ?? "")
    return menuItems.first { $0["id"] as? String == section }
  }

  var isFlutterMenuRoot: Bool {
    guard !visible, let route = flutterRouteName else { return false }
    return menuItems.contains { item in
      guard let id = item["id"] as? String else { return false }
      return route == "/\(id)"
    }
  }

  var searchLabel: String { label("search") }
  var cancelLabel: String { label("cancel") }
  var moreLabel: String { label("more") }

  func navigationMenu() -> UIMenu {
    UIMenu(children: menuItems.compactMap { item in
      guard let id = item["id"] as? String, let title = item["title"] as? String else { return nil }
      let symbol = (item["symbol"] as? String).flatMap { jhFilledSymbol($0) }
      return UIAction(title: title, image: symbol) { [weak self] _ in self?.tapNavigation(id) }
    })
  }

  private func applyNavigationSettings(_ packet: Packet) {
    guard isEnabled else { return }
    let previousSimple = simpleDashboardMode
    configuration.merge(packet) { _, value in value }
    container?.backSwipe = configuration["backEnabled"] as? Bool != false
    if previousSimple != simpleDashboardMode {
      container?.applySimpleDashboardMode(simpleDashboardMode)
    }
    if packet["settingRows"] != nil {
      container?.refreshSettingsRows()
    }
    if visible {
      publishRail(for: container?.activePage)
    } else {
      sessionVisibilityChanged(visible, railBlocked)
    }
  }

  private func returnToNativeImmediately() {
    guard !visible, !lockRoute, !privacyCovered else { return }
    returningToNative = true
    flutterRouteCovered = false
    flutterRouteName = nil
    syncVisibility()
    request("home", [:]) { [weak self] _ in
      self?.returningToNative = false
    }
  }

  private func publishHeaderCenter() {
    guard let columns = container, isFlutterMenuRoot else { return }
    let center = columns.sectionTitleCenterY
    guard lastHeaderCenter != center else { return }
    lastHeaderCenter = center
    request("sectionHeader", ["center": center])
  }

  private func cancelSectionSlide() {
    sectionGeneration += 1
    settingSubpageGeneration += 1
    guard sectionSnapshot != nil || sectionAnimator != nil || sectionIncomingView != nil else { return }
    sectionAnimator?.stopAnimation(true)
    sectionAnimator = nil
    sectionIncomingView?.transform = .identity
    sectionIncomingView = nil
    sectionSnapshot?.removeFromSuperview()
    sectionSnapshot = nil
  }

  // The hosted download root shares the Flutter engine. Keep the outgoing content
  // below the persistent rail until the incoming root has painted its first frame.
  private func switchRoot(_ target: JHBrowseSection) {
    guard let columns = container, !railBlocked else { return }
    let current = visible ? columns.section : JHBrowseSection(rawValue: String(flutterRouteName?.dropFirst() ?? ""))
    if current == target && target.hosted { return }
    let center = columns.sectionTitleCenterY
    cancelSectionSlide()
    guard target.hosted || current?.hosted == true else { selectSection(target); return }
    let generation = sectionGeneration
    let outgoing = visible ? columns.view : flutterSurface
    let direction = (current ?? columns.section).transition(to: target)
    if !UIAccessibility.isReduceMotionEnabled, let outgoing,
       let snapshot = JHSectionSnapshot(source: outgoing) {
      outgoing.superview?.insertSubview(snapshot, aboveSubview: outgoing)
      sectionSnapshot = snapshot
    }
    if target.hosted {
      lastHeaderCenter = center
      request("section", ["name": target.rawValue, "replaceSection": true, "center": center]) { [weak self] result in
        guard let self, self.sectionGeneration == generation else { return }
        guard let settings = result as? Packet, self.flutterRouteName == "/" + target.rawValue else {
          self.cancelSectionSlide()
          return
        }
        self.applyNavigationSettings(settings)
        if self.sectionSnapshot != nil {
          self.awaitSectionLayout(target, direction, generation: generation, deadline: CACurrentMediaTime() + 0.4)
        } else {
          self.playSectionSlide(direction, incoming: self.flutterSurface)
        }
      }
    } else {
      selectSection(target)
      columns.view.layoutIfNeeded()
      playSectionSlide(direction, incoming: columns.view)
    }
  }

  private func awaitSectionLayout(_ target: JHBrowseSection, _ direction: UINavigationController.Operation, generation: Int, deadline: CFTimeInterval) {
    guard generation == sectionGeneration else { return }
    guard flutterRouteName == "/" + target.rawValue, let surface = flutterSurface else { cancelSectionSlide(); return }
    if target == .download {
      if surface.window != nil, !surface.isHidden {
        playSectionSlide(direction, incoming: surface)
        return
      }
    }
    func ready(_ view: UIView) -> Bool {
      guard view.window != nil, !view.isHidden else { return false }
      if target == .setting, let menu = view as? JHNativeMenu { return menu.isSectionReady }
      return view.subviews.contains(where: ready)
    }
    if ready(surface) {
      playSectionSlide(direction, incoming: surface)
    } else if CACurrentMediaTime() < deadline {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
        self?.awaitSectionLayout(target, direction, generation: generation, deadline: deadline)
      }
    } else {
      cancelSectionSlide()
    }
  }

  private func playSectionSlide(_ direction: UINavigationController.Operation, incoming: UIView?) {
    guard let incoming, let snapshot = sectionSnapshot, let parent = incoming.superview,
          parent === snapshot.superview else { cancelSectionSlide(); return }
    let forward = direction == .push
    if forward {
      parent.insertSubview(snapshot, belowSubview: incoming)
    } else {
      parent.insertSubview(snapshot, aboveSubview: incoming)
    }
    guard let animator = snapshot.slide(to: incoming, forward: forward) else {
      cancelSectionSlide()
      return
    }
    sectionIncomingView = incoming
    sectionAnimator = animator
    animator.addCompletion { [weak self, weak snapshot, weak incoming] _ in
      incoming?.transform = .identity
      snapshot?.removeFromSuperview()
      guard let self, self.sectionSnapshot === snapshot else { return }
      self.sectionSnapshot = nil
      self.sectionAnimator = nil
      self.sectionIncomingView = nil
    }
    animator.startAnimation()
  }

  func tapNavigation(_ action: String) {
    guard isEnabled else { return }
    if let section = JHBrowseSection(rawValue: action) {
      switchRoot(section)
      return
    }
    switch action {
    case "home":
      container?.goHome()
      if !visible { returnToNativeImmediately() }
    case "search":
      cancelSectionSlide()
      if !visible { returnToNativeImmediately() }
      showSearchEditor()
    default:
      openSection(action, replaceSection: true)
    }
  }

  func dismissOpenPopup() -> Bool {
    if drawer?.isOpen == true {
      drawer?.dismissIfOpen()
      return true
    }
    if var presented = container?.presentedViewController {
      while let next = presented.presentedViewController { presented = next }
      if !presented.isBeingDismissed {
        if let sheet = presented.presentationController as? JHSheetPresentationController { sheet.dismissSheet() }
        else { presented.dismiss(animated: true) }
        return true
      }
    }
    return false
  }

  func tapRail(_ action: String) {
    guard visible else { return }
    switch action {
    case "back":
      if dismissOpenPopup() { return }
      if container?.canGoBack == true { container?.back() }
      else { container?.popToSectionRoot() }
    case "back:longPress": container?.popToSectionRoot()
    case "search":
      showSearchEditor()
    case "quickSearch": drawer?.open()
    case "addComment": (container?.activePage as? JHBrowseCommentPreview)?.addComment()
    case let item where item.hasPrefix("detailMore:menu:"):
      (container?.activePage as? JHBrowseDetailPage)?.tapDetailMenu(String(item.dropFirst("detailMore:menu:".count)))
    case "return":
      let page = container?.activePage
      (page as? JHBrowseListPage)?.scrollToTop()
      (page as? JHBrowseSettingsPage)?.scrollToTop()
      (page as? JHBrowseSettingSubpage)?.scrollToTop()
      (page as? JHBrowseDetailPage)?.scrollToTop()
    default:
      let listPage = (container?.activePage as? JHBrowseListPage) ?? container?.primaryListPage
      listPage?.tapSectionAction(action)
    }
  }

  fileprivate var settingRows: [Packet] { configuration["settingRows"] as? [Packet] ?? [] }
  fileprivate var sectionTitleCenterY: CGFloat { container?.sectionTitleCenterY ?? 48 }

  fileprivate func openSettingSubpage(_ route: String, title: String, nested: Bool = false) {
    guard isEnabled, !railBlocked else { return }
    if !nested, container?.isIdleOnSettingSubpage(route: route) == true { return }
    returningToNative = false
    settingSubpageGeneration += 1
    let generation = settingSubpageGeneration
    let page = JHBrowseSettingSubpage(browse: self, route: route, initialTitle: title, isNested: nested)
    settingSubpages.setObject(page, forKey: page.id as NSString)
    request("openSettingSubpage", ["id": page.id, "route": route]) { [weak self] result in
      guard let self, self.settingSubpageGeneration == generation else { return }
      if let packet = result as? Packet {
        page.applyRows(packet)
      }
      self.container?.push(page)
    }
  }

  fileprivate func sendSettingSubpageAction(_ id: String, action: String) {
    request("settingSubpageAction", ["id": id, "action": action])
  }

  fileprivate func closeSettingSubpage(_ id: String) {
    settingSubpages.removeObject(forKey: id as NSString)
    request("closeSettingSubpage", ["id": id])
  }

  private func selectSection(_ section: JHBrowseSection) {
    guard let container, !railBlocked else { return }
    if container.selectSection(section, animated: visible, makeRoot: {
      if section == .setting {
        return JHBrowseSettingsPage(browse: self)
      }
      return JHBrowseListPage(browse: self, input: section == .home ? .home : .section(section))
    }), !visible {
      returnToNativeImmediately()
    }
  }

  fileprivate func refreshRail(for page: UIViewController) {
    if page === container?.railPage {
      publishRail(for: page)
    } else if container?.isExpanded == true, page === container?.primaryListPage {
      publishRail(for: container?.railPage)
    }
  }

  fileprivate func openQuickSearch() { drawer?.open() }

  fileprivate var drawerHostView: UIView? { host?.view }
  fileprivate var quickSearchSourceID: String? {
    ((container?.activePage as? JHBrowseListPage) ?? container?.primaryListPage)?.id
  }

  fileprivate func drawerDidMove(_ edge: CGFloat?, hideStatus: Bool? = nil) {
    updateDrawerEdge(edge, hideStatus ?? (edge != nil))
  }

  fileprivate func openSection(_ section: String, replaceSection: Bool = false) {
    guard isEnabled else { return }
    if let root = JHBrowseSection(rawValue: section) {
      switchRoot(root)
    } else if section == "home" {
      container?.goHome()
      if !visible { returnToNativeImmediately() }
    } else {
      returningToNative = false
      request("section", ["name": section, "replaceSection": replaceSection]) { [weak self] result in
        guard let settings = result as? Packet else { return }
        self?.applyNavigationSettings(settings)
      }
    }
  }

  fileprivate var palette: Packet { configuration["palette"] as? Packet ?? [:] }
  fileprivate var background: UIColor { jhDetailColor(palette["background"]) ?? .systemBackground }

  fileprivate func contentInsets(in view: UIView) -> UIEdgeInsets {
    var insets = view.safeAreaInsets
    insets.top = max(insets.top, 48)
    guard let window = view.window else { return insets }
    let frameInWindow = view.convert(view.bounds, to: window)
    let touchesTrailingEdge = frameInWindow.maxX >= window.bounds.maxX - 4
    guard touchesTrailingEdge else {
      insets.right = 0
      return insets
    }
    if let scene = window.windowScene, let frame = scene.statusBarManager?.statusBarFrame {
      let bar = view.convert(frame, from: scene.effectiveGeometry.coordinateSpace)
      if bar.width > 0, bar.width < window.bounds.width / 3, bar.minX > view.bounds.midX, bar.minX < view.bounds.maxX {
        insets.right = max(insets.right, view.bounds.maxX - bar.minX + 12)
      }
    }
    if insets.right < 60, let hostView = host?.view {
      let safeRight = hostView.safeAreaInsets.right
      if safeRight >= 44 { insets.right = max(insets.right, safeRight + 12) }
    }
    return insets
  }

  fileprivate func label(_ key: String) -> String {
    configuration[key] as? String ?? ""
  }

  fileprivate func request(_ method: String, _ args: Packet, completion: FlutterResult? = nil) {
    channel.invokeMethod(method, arguments: args, result: completion)
  }

  fileprivate func showSearchEditor() {
    let currentList = (container?.activePage as? JHBrowseListPage) ?? container?.primaryListPage
    if let currentList, currentList.isSearchEditor {
      container?.clearSecondary(animated: true)
      return
    }
    if let currentList, currentList.isSearchResults {
      container?.clearSecondary(animated: true)
      currentList.enterSearchEditing()
      return
    }
    container?.push(
      JHBrowseListPage(browse: self, initialSearchText: currentList?.currentSearchQuery),
      clearSecondary: true
    )
  }

  fileprivate func showSearchResults(_ input: JHBrowseSearchInput) {
    let currentList = (container?.activePage as? JHBrowseListPage) ?? container?.primaryListPage
    if let currentList, currentList.isSearchEditor {
      currentList.commitSearch(input)
      return
    }
    let page = JHBrowseListPage(browse: self, input: input)
    page.loadViewIfNeeded()
    container?.push(page, clearSecondary: true)
  }

  fileprivate func clearSecondaryForSearch() {
    container?.clearSecondary(animated: true)
  }

  fileprivate func submitSearch(_ input: JHBrowseSearchInput, from editor: UIViewController) {
    if let listPage = editor as? JHBrowseListPage {
      listPage.commitSearch(input)
      return
    }
    replaceSearchEditor(editor, with: JHBrowseListPage(browse: self, input: input))
  }

  fileprivate func replaceSearchEditor(_ editor: UIViewController, with results: JHBrowseListPage) {
    container?.replace(editor, with: results)
  }

  fileprivate func showDetail(from list: String, url: String, cover: FlutterStandardTypedData?, title: String?, source: (() -> UIView?)? = nil) {
    if container?.isIdleOnDetail(url: url) == true { return }
    let detail = JHBrowseDetailPage(browse: self, list: list, url: url, cover: cover)
    detail.navigationItem.title = title
    container?.push(detail)
  }

  fileprivate func pushPage(_ page: UIViewController) { container?.push(page) }

  fileprivate func read(
    id: String, index: Int? = nil, prepared: Bool = false, compact: Bool, completion: FlutterResult? = nil
  ) {
    guard visible, !reading else { return }
    var args: Packet = ["id": id, "prepared": prepared, "compact": compact]
    if let index { args["index"] = index }
    reading = true
    request("read", args) { [weak self] result in
      self?.reading = false
      completion?(result)
    }
  }
}

private final class JHBlankPlaceholderController: UIViewController {
  private let markLabel = UILabel()
  private let hintLabel = UILabel()
  private let stack = UIStackView()
  private var centerXConstraint: NSLayoutConstraint?

  override func viewDidLoad() {
    super.viewDidLoad()
    markLabel.text = "J"
    markLabel.font = .systemFont(ofSize: 120, weight: .semibold)
    markLabel.textAlignment = .center
    markLabel.textColor = .secondaryLabel.withAlphaComponent(0.45)

    let isChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
    hintLabel.text = isChinese ? "从左侧选择画廊查看详情" : "Select a gallery to view details"
    hintLabel.font = .systemFont(ofSize: 15, weight: .regular)
    hintLabel.textAlignment = .center
    hintLabel.numberOfLines = 0
    hintLabel.textColor = .secondaryLabel.withAlphaComponent(0.75)

    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.addArrangedSubview(markLabel)
    stack.addArrangedSubview(hintLabel)
    view.addSubview(stack)

    let cx = stack.centerXAnchor.constraint(equalTo: view.centerXAnchor)
    centerXConstraint = cx
    NSLayoutConstraint.activate([
      cx,
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -16),
      stack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -64),
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let rightInset = view.safeAreaInsets.right
    let offset = -rightInset * 0.35
    if let centerXConstraint, abs(centerXConstraint.constant - offset) > 0.5 {
      centerXConstraint.constant = offset
    }
  }

  func applyTheme(background: UIColor, outline: UIColor, secondary: UIColor) {
    loadViewIfNeeded()
    view.backgroundColor = background
    markLabel.textColor = outline
    hintLabel.textColor = secondary.withAlphaComponent(0.78)
  }
}

@available(iOS 27.1, *)
private final class JHBrowseColumns: UIViewController, UINavigationControllerDelegate {
  private let primary = JHBrowseNavigation()
  private let secondary = JHBrowseNavigation()
  private let placeholder = JHBlankPlaceholderController()
  private let divider = UIView()
  private var pages: [UIViewController]
  private var innerSupersededDetails = Set<ObjectIdentifier>()
  private var sectionRoots: [JHBrowseSection: UIViewController]
  private(set) var section: JHBrowseSection = .home
  var backSwipe: Bool {
    didSet { backGesture.recognizer.isEnabled = !expanded && backSwipe && canGoBack }
  }
  private(set) var expanded = false
  private var projecting = false
  private enum PendingNavigation {
    case push(UIViewController, clearSecondary: Bool)
    case clearSecondary
    case back
    case popToRoot
    case replace(UIViewController, UIViewController)
    case section(JHBrowseSection, () -> UIViewController)
  }

  private var expectedPage: UIViewController?
  private var sectionTransition: (destination: UIViewController, direction: UINavigationController.Operation)?
  private var pendingNavigation: PendingNavigation?
  private var drainScheduled = false
  private var activeDriver: UIPercentDrivenInteractiveTransition?
  private var activeTransition: JHBrowseActiveTransition?
  private var secondaryDriver: UIPercentDrivenInteractiveTransition?
  private var secondaryTransition: JHBrowseActiveTransition?
  private var interruptedTransition: JHBrowseActiveTransition?
  private var interruptStartFraction: CGFloat = 0
  private var interruptDelta: CGFloat = 0
  private var backTransition: UIPercentDrivenInteractiveTransition?
  private weak var backFromPage: UIViewController?
  private var deferredTransition: UIViewController.Transition?
  private var backProgress: CGFloat = 0
  private var backCommitted = false
  private var bottomCoverActive = false
  private lazy var backGesture = JHSurfaceBackSwipe(
    excludes: { [weak self] origin in self?.primary.hasHorizontalScroll(at: origin) == true },
    onEvent: { [weak self] event, value in self?.handleBackGesture(event, value: value ?? 0) }
  )
  var changed: ((UIViewController?) -> Void)?
  var interactionChanged: ((Bool) -> Void)?
  var bottomCoverChanged: ((JHBottomCoverPhase) -> Void)?
  var didLayOut: (() -> Void)?
  var activePage: UIViewController? { pages.last }
  var isExpanded: Bool { expanded }
  var isBottomCoverTransitioning: Bool { bottomCoverActive }
  private var outerPages: [UIViewController] {
    let filtered = pages.filter { !innerSupersededDetails.contains(ObjectIdentifier($0)) }
    return filtered.isEmpty ? pages : filtered
  }
  fileprivate static func hidesBottomChrome(_ page: UIViewController) -> Bool {
    if page is JHBrowseSettingsPage { return false }
    guard let list = page as? JHBrowseListPage else { return true }
    return list.isSearchEditor || list.isSearchResults
  }
  private func pruneSupersededDetails() {
    let live = Set(pages.map { ObjectIdentifier($0) })
    innerSupersededDetails = innerSupersededDetails.intersection(live)
    if let top = pages.last {
      innerSupersededDetails.remove(ObjectIdentifier(top))
    }
  }
  private static func isPrimaryColumnPage(_ page: UIViewController) -> Bool {
    page is JHBrowseListPage || page is JHBrowseSettingsPage
  }

  var primaryColumnPage: UIViewController? {
    pages.last(where: { Self.isPrimaryColumnPage($0) }) ?? primary.topViewController
  }
  var primaryListPage: JHBrowseListPage? {
    (pages.last(where: { $0 is JHBrowseListPage }) as? JHBrowseListPage)
      ?? (primary.topViewController as? JHBrowseListPage)
  }
  var railPage: UIViewController? {
    if backCommitted { return (expanded ? pages : outerPages).dropLast().last }
    if backTransition != nil { return activePage }
    return expectedPage ?? activePage
  }
  var rootPage: UIViewController? { pages.first }
  private var listPageCount: Int { pages.reduce(0) { $0 + (Self.isPrimaryColumnPage($1) ? 1 : 0) } }
  var canGoBack: Bool {
    expanded ? pages.count > 1 : outerPages.count > 1
  }
  // Plain navigation items have no titleView. Keep the last measured title
  // position only while the column geometry and bar height are unchanged.
  private var measuredTitle: (size: CGSize, barCenter: CGFloat, center: CGFloat)?
  var sectionTitleCenterY: CGFloat {
    let barCenter = navigationHeaderCenterY
    if let title = primary.topViewController?.navigationItem.titleView,
       title.window != nil, !title.bounds.isEmpty {
      let center = title.convert(title.bounds, to: view).midY
      if center >= 22 && center <= 120 {
        measuredTitle = (view.bounds.size, barCenter, center)
        return center
      }
    }
    if let measuredTitle, measuredTitle.size == view.bounds.size, measuredTitle.barCenter == barCenter {
      return measuredTitle.center
    }
    return barCenter
  }
  var sectionHeaderBottom: CGFloat {
    let bar = primary.navigationBar
    let bottom = bar.convert(bar.bounds, to: view).maxY
    // Include the full native segmented control and the hosted 44pt toolbar.
    return max(sectionTitleCenterY + 22, bottom)
  }

  var navigationHeaderCenterY: CGFloat {
    let bar = primary.navigationBar
    if bar.window != nil, !bar.bounds.isEmpty {
      let frame = bar.convert(bar.bounds, to: view)
      if frame.midY >= 24 && frame.midY <= 120 { return frame.midY }
    }
    return max(view.safeAreaInsets.top, 26) + 22
  }
  func isIdleOnDetail(url: String) -> Bool {
    if case let .push(target, _) = pendingNavigation, (target as? JHBrowseDetailPage)?.url == url { return true }
    if let active = secondaryTransition, active.direction == .push, (active.toVC as? JHBrowseDetailPage)?.url == url { return true }
    if let active = activeTransition, active.direction == .push, (active.toVC as? JHBrowseDetailPage)?.url == url {
      return true
    }
    return !moving && (activePage as? JHBrowseDetailPage)?.url == url
  }
  func isIdleOnSettingSubpage(route: String) -> Bool {
    if case let .push(target, _) = pendingNavigation, (target as? JHBrowseSettingSubpage)?.route == route { return true }
    if let active = secondaryTransition, active.direction == .push, (active.toVC as? JHBrowseSettingSubpage)?.route == route { return true }
    if let active = activeTransition, active.direction == .push, (active.toVC as? JHBrowseSettingSubpage)?.route == route { return true }
    return !moving && (activePage as? JHBrowseSettingSubpage)?.route == route
  }
  private var moving: Bool { primary.transitionCoordinator != nil || secondary.transitionCoordinator != nil }

  func applySimpleDashboardMode(_ enabled: Bool) {
    if let home = sectionRoots[.home] as? JHBrowseListPage {
      home.applySimpleDashboardMode(enabled)
    }
    for page in pages {
      if let list = page as? JHBrowseListPage, list.isHome {
        list.applySimpleDashboardMode(enabled)
      }
    }
  }

  func refreshSettingsRows() {
    (sectionRoots[.setting] as? JHBrowseSettingsPage)?.reloadRows()
  }

  func applyTheme(style: UIUserInterfaceStyle, background: UIColor, outline: UIColor, secondary: UIColor) {
    overrideUserInterfaceStyle = style
    view.backgroundColor = background
    placeholder.applyTheme(background: background, outline: outline, secondary: secondary)
    var visited = Set<ObjectIdentifier>()
    for page in Array(sectionRoots.values) + pages {
      guard visited.insert(ObjectIdentifier(page)).inserted else { continue }
      (page as? JHBrowseListPage)?.applyTheme()
      (page as? JHBrowseSettingsPage)?.applyTheme()
      (page as? JHBrowseSettingSubpage)?.applyTheme()
      (page as? JHBrowseDetailPage)?.applyTheme()
      (page as? JHBrowseCommentPreview)?.applyTheme()
    }
  }

  init(home: UIViewController, backSwipe: Bool) {
    pages = [home]
    sectionRoots = [.home: home]
    self.backSwipe = backSwipe
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    for navigation in [primary, secondary] {
      addChild(navigation)
      navigation.delegate = self
      view.addSubview(navigation.view)
      navigation.interactivePopGestureRecognizer?.isEnabled = false
      navigation.interactiveContentPopGestureRecognizer?.isEnabled = false
      navigation.didMove(toParent: self)
    }
    primary.view.addGestureRecognizer(backGesture.recognizer)
    divider.backgroundColor = .separator
    view.addSubview(divider)
    project(animated: false)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let bounds = view.bounds
    let nextExpanded = min(bounds.width, bounds.height) >= 600
    if nextExpanded != expanded {
      if moving { return }
      expanded = nextExpanded
      // Detach routes before assigning them to another navigation controller.
      projecting = true
      primary.setViewControllers([UIViewController()], animated: false)
      secondary.setViewControllers([UIViewController()], animated: false)
      projecting = false
      project(animated: false)
    }
    let width = expanded ? min(380, floor(bounds.width * 0.38)) : bounds.width
    primary.view.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
    let line = 1 / max(1, traitCollection.displayScale)
    divider.isHidden = !expanded
    divider.frame = CGRect(x: width, y: 0, width: line, height: bounds.height)
    secondary.view.isHidden = !expanded
    secondary.view.frame = CGRect(x: width + line, y: 0, width: max(0, bounds.width - width - line), height: bounds.height)
    didLayOut?()
  }

  private func scheduleDrain() {
    guard !drainScheduled else { return }
    let coordinators = [primary.transitionCoordinator, secondary.transitionCoordinator].compactMap { $0 }
    guard !coordinators.isEmpty else {
      drainPendingNavigation()
      return
    }
    drainScheduled = true
    for coordinator in coordinators {
      coordinator.animate(alongsideTransition: nil) { [weak self] _ in
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          self.drainScheduled = false
          self.drainPendingNavigation()
        }
      }
    }
  }

  private func drainPendingNavigation() {
    guard !moving, let next = pendingNavigation else { return }
    pendingNavigation = nil
    switch next {
    case let .push(page, clearSecondary):
      push(page, clearSecondary: clearSecondary)
    case .clearSecondary:
      clearSecondary(animated: true)
    case .back:
      back()
    case .popToRoot:
      popToSectionRoot()
    case let .replace(source, page):
      replace(source, with: page)
    case let .section(destination, makeRoot):
      _ = selectSection(destination, animated: true, makeRoot: makeRoot)
    }
  }

  private func finishActiveTransitionImmediately() {
    guard moving, let active = activeTransition, active.animator.state == .active,
          let driver = active.driver, interruptedTransition == nil, backTransition == nil else { return }
    active.wasInterrupted = true
    driver.pause()
    driver.completionSpeed = 10
    driver.update(1)
    driver.finish()
  }

  private func finishSecondaryTransitionImmediately() {
    guard secondary.transitionCoordinator != nil,
          let active = secondaryTransition, active.animator.state == .active,
          let driver = active.driver else { return }
    active.wasInterrupted = true
    driver.pause()
    driver.completionSpeed = 10
    driver.update(1)
    driver.finish()
  }

  func clearSecondary(animated: Bool = true) {
    guard expanded else { return }
    if moving {
      pendingNavigation = .clearSecondary
      scheduleDrain()
      return
    }
    let listsOnly = pages.filter { Self.isPrimaryColumnPage($0) }
    guard listsOnly.count < pages.count, !listsOnly.isEmpty else { return }
    pendingNavigation = nil
    pages = listsOnly
    innerSupersededDetails.removeAll()
    project(animated: animated)
  }

  func push(_ page: UIViewController, clearSecondary: Bool = false) {
    if moving {
      if expanded, !Self.isPrimaryColumnPage(page), secondary.transitionCoordinator != nil {
        pendingNavigation = .push(page, clearSecondary: clearSecondary)
        finishSecondaryTransitionImmediately()
        scheduleDrain()
        return
      }
      if !expanded, let active = activeTransition, active.animator.state == .active, active.animator.isRunning,
         let driver = active.driver, !active.interactive, interruptedTransition == nil {
        if active.direction == .pop, let detail = page as? JHBrowseDetailPage,
           (active.fromVC as? JHBrowseDetailPage)?.url == detail.url {
          pendingNavigation = nil
          active.wasInterrupted = true
          driver.pause()
          driver.completionSpeed = 1.4
          changed?(active.fromVC)
          driver.cancel()
          return
        }
        if active.direction == .pop {
          pendingNavigation = .push(page, clearSecondary: clearSecondary)
          finishActiveTransitionImmediately()
          scheduleDrain()
          return
        }
      }
      pendingNavigation = .push(page, clearSecondary: clearSecondary)
      scheduleDrain()
      return
    }
    pendingNavigation = nil
    if expanded, Self.isPrimaryColumnPage(page) {
      if clearSecondary {
        pages = pages.filter { Self.isPrimaryColumnPage($0) }
        innerSupersededDetails.removeAll()
        pages.append(page)
      } else {
        let insertIndex = pages.lastIndex(where: { Self.isPrimaryColumnPage($0) }).map { $0 + 1 } ?? 0
        pages.insert(page, at: insertIndex)
      }
    } else {
      if expanded, (page is JHBrowseDetailPage || (page as? JHBrowseSettingSubpage)?.isNested == false) {
        for existing in pages where !Self.isPrimaryColumnPage(existing) {
          innerSupersededDetails.insert(ObjectIdentifier(existing))
        }
      }
      pages.append(page)
      pruneSupersededDetails()
    }
    project(animated: true)
  }

  func replace(_ source: UIViewController, with page: UIViewController) {
    if moving {
      pendingNavigation = .replace(source, page)
      scheduleDrain()
      return
    }
    guard let index = pages.firstIndex(where: { $0 === source }) else { return }
    pendingNavigation = nil
    pages[index] = page
    pruneSupersededDetails()
    project(animated: true)
  }

  func back() {
    if moving {
      if case .push = pendingNavigation {
        pendingNavigation = nil
        return
      }
      if !expanded, let active = activeTransition, active.animator.state == .active, active.animator.isRunning,
         let driver = active.driver, !active.interactive, interruptedTransition == nil, active.direction == .push {
        pendingNavigation = nil
        active.wasInterrupted = true
        driver.pause()
        driver.completionSpeed = 1.4
        changed?(active.fromVC)
        driver.cancel()
        return
      }
      guard canGoBack else { return }
      pendingNavigation = .back
      scheduleDrain()
      return
    }
    guard canGoBack else { return }
    pendingNavigation = nil
    let activeList = expanded ? primaryListPage : (activePage as? JHBrowseListPage)
    if let activeList, activeList.canExitSearchEditorToResults {
      activeList.cancelSearchEditing()
      return
    }
    if expanded {
      if activePage is JHBrowseCommentPreview || (activePage as? JHBrowseSettingSubpage)?.isNested == true || listPageCount == 1 {
        pages.removeLast()
        while let last = pages.last, innerSupersededDetails.contains(ObjectIdentifier(last)) {
          pages.removeLast()
        }
      } else if listPageCount > 1, let lastListIndex = pages.lastIndex(where: { Self.isPrimaryColumnPage($0) }) {
        pages.remove(at: lastListIndex)
      }
    } else {
      pages.removeLast()
      while let last = pages.last, innerSupersededDetails.contains(ObjectIdentifier(last)) {
        pages.removeLast()
      }
    }
    pruneSupersededDetails()
    project(animated: true)
  }

  func popToSectionRoot() {
    guard let root = pages.first else { return }
    if moving {
      if !expanded, let active = activeTransition, active.animator.state == .active, active.animator.isRunning,
         let driver = active.driver, !active.interactive, interruptedTransition == nil,
         active.direction == .push, active.fromVC === root {
        pendingNavigation = nil
        active.wasInterrupted = true
        driver.pause()
        driver.completionSpeed = 1.4
        changed?(root)
        driver.cancel()
        return
      }
      pendingNavigation = .popToRoot
      scheduleDrain()
      return
    }
    guard canGoBack else { return }
    pendingNavigation = nil
    pages = [root]
    innerSupersededDetails.removeAll()
    project(animated: true)
  }

  func selectSection(_ destination: JHBrowseSection, animated: Bool, makeRoot: @escaping () -> UIViewController) -> Bool {
    if moving {
      pendingNavigation = .section(destination, makeRoot)
      finishActiveTransitionImmediately()
      finishSecondaryTransitionImmediately()
      scheduleDrain()
      return true
    }
    pendingNavigation = nil
    let keptDetails = expanded ? pages.filter { !Self.isPrimaryColumnPage($0) } : []
    let listPages = pages.filter { Self.isPrimaryColumnPage($0) }
    if section == destination && listPages.count <= 1 && (!canGoBack || expanded) {
      if destination == .history, let page = primaryListPage { page.refreshHistoryIfNeeded() }
      return true
    }
    primary.view.endEditing(true)

    let direction = section == destination ? nil : section.transition(to: destination)
    let existing = sectionRoots[destination]
    let root = existing ?? makeRoot()
    sectionRoots[destination] = root
    section = destination
    pages = [root] + keptDetails
    pruneSupersededDetails()
    project(animated: animated, sectionDirection: direction)
    if existing != nil, destination == .history, let page = root as? JHBrowseListPage {
      page.refreshHistoryIfNeeded()
    }
    return true
  }

  func goHome() {
    guard let home = sectionRoots[.home] else { return }
    _ = selectSection(.home, animated: true) { home }
  }

  private func project(animated: Bool, sectionDirection: UINavigationController.Operation? = nil) {
    projecting = true
    defer {
      projecting = false
      changed?(activePage)
    }
    for page in pages {
      page.navigationItem.hidesBackButton = true
      page.navigationItem.leftBarButtonItem = nil
      (page as? JHBrowseListPage)?.updateHeader(expanded: expanded)
    }
    let animations = animated && !UIAccessibility.isReduceMotionEnabled
    if animations, let source = primary.topViewController, let target = expanded ? primaryListPage : outerPages.last,
       !expanded || (target is JHBrowseListPage && Self.isSearchFadePair(source, target)),
       Self.hidesBottomChrome(source) != Self.hidesBottomChrome(target) {
      // Suppress eager rail refreshes before UIKit asks for the animator.
      bottomCoverActive = true
    }
    if expanded {
      let list = pages.filter { Self.isPrimaryColumnPage($0) }
      let details = pages.filter { !Self.isPrimaryColumnPage($0) }
      if animations, let sectionDirection, let destination = list.last {
        sectionTransition = (destination, sectionDirection)
      }
      update(primary, list, animate: animations)
      update(secondary, [placeholder] + details, animate: animations)
    } else {
      if animations, let sectionDirection, let destination = activePage {
        sectionTransition = (destination, sectionDirection)
      }
      update(primary, outerPages, animate: animations)
    }
    backGesture.recognizer.isEnabled = !expanded && backSwipe && (canGoBack || activeTransition != nil)
  }

  private func update(_ navigator: UINavigationController, _ proposed: [UIViewController], animate: Bool) {
    let current = navigator.viewControllers
    if current.elementsEqual(proposed, by: { $0 === $1 }) { return }
    if animate, current.count + 1 == proposed.count, current.elementsEqual(proposed.dropLast(), by: { $0 === $1 }), let new = proposed.last {
      navigator.pushViewController(new, animated: true)
    } else if animate, proposed.count < current.count, proposed.elementsEqual(current.prefix(proposed.count), by: { $0 === $1 }), let last = proposed.last {
      navigator.popToViewController(last, animated: true)
    } else {
      navigator.setViewControllers(proposed, animated: animate)
    }
  }

  func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
    viewController.navigationItem.navigationBarMinimization.minimizationBehavior = .never
    if #available(iOS 27.2, *) {
      viewController.navigationItem.titleAlignment = .leading
    }
    if navigationController === primary || navigationController === secondary {
      let header = navigationController.navigationBar
      for edge in header.interactions.compactMap({ $0 as? UIScrollEdgeElementContainerInteraction }) {
        header.removeInteraction(edge)
      }
      if let list = viewController as? JHBrowseListPage {
        list.installSoftHeader(on: header)
      } else if let settings = viewController as? JHBrowseSettingsPage {
        settings.installSoftHeader(on: header)
      } else if let subpage = viewController as? JHBrowseSettingSubpage {
        subpage.installSoftHeader(on: header)
      } else if let detail = viewController as? JHBrowseDetailPage {
        detail.installSoftHeader(on: header)
      } else if let comments = viewController as? JHBrowseCommentPreview {
        comments.installSoftHeader(on: header)
      }
    }
    guard !projecting, !expanded, navigationController === primary, viewController !== activePage else { return }
    expectedPage = viewController
    if backTransition == nil { changed?(viewController) }
  }

  private func finishBackTransition(restoringPage: UIViewController? = nil) {
    if let deferredTransition, let page = restoringPage ?? activePage, page === backFromPage {
      page.preferredTransition = deferredTransition
    }
    backTransition = nil
    backCommitted = false
    deferredTransition = nil
    backFromPage = nil
    interactionChanged?(false)
  }

  func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
    if navigationController === primary {
      sectionTransition = nil
      if navigationController.transitionCoordinator == nil {
        activeTransition = nil
        activeDriver = nil
        if bottomCoverActive {
          bottomCoverActive = false
          bottomCoverChanged?(.complete(covered: Self.hidesBottomChrome(viewController)))
        }
        if interruptedTransition != nil {
          interruptedTransition = nil
          interactionChanged?(false)
        }
      }
      view.setNeedsLayout()
      if !projecting, !expanded, expectedPage != nil {
        expectedPage = nil
        pages = navigationController.viewControllers
        pruneSupersededDetails()
        finishBackTransition(restoringPage: activePage)
        backGesture.recognizer.isEnabled = backSwipe && canGoBack
        changed?(activePage)
      } else if backTransition != nil, navigationController.transitionCoordinator == nil {
        expectedPage = nil
        finishBackTransition(restoringPage: viewController)
      }
    } else if navigationController === secondary, navigationController.transitionCoordinator == nil {
      secondaryTransition = nil
      secondaryDriver = nil
    }
    if navigationController === primary || navigationController === secondary {
      drainScheduled = false
      drainPendingNavigation()
    }
  }

  private func handleBackGesture(_ event: String, value: CGFloat) {
    switch event {
    case "backStart":
      guard !expanded else { return }
      if moving, let active = activeTransition, active.animator.state == .active, active.animator.isRunning,
         let driver = active.driver, !active.interactive, backTransition == nil, interruptedTransition == nil {
        active.wasInterrupted = true
        driver.pause()
        interruptedTransition = active
        interruptStartFraction = active.animator.fractionComplete
        interruptDelta = 0
        interactionChanged?(true)
        return
      }
      guard canGoBack, !moving, let activePage else { return }
      let transition = UIPercentDrivenInteractiveTransition()
      transition.wantsInteractiveStart = true
      transition.completionCurve = .easeOut
      backTransition = transition
      backProgress = 0
      interactionChanged?(true)
      backFromPage = activePage
      deferredTransition = activePage.preferredTransition
      activePage.preferredTransition = nil
      primary.popViewController(animated: true)
      primary.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
        guard let self else { return }
        if context.isCancelled {
          self.expectedPage = nil
          self.finishBackTransition(restoringPage: self.activePage)
          self.changed?(self.activePage)
        } else if self.backTransition != nil {
          self.expectedPage = nil
          self.pages = self.primary.viewControllers
          self.pruneSupersededDetails()
          self.finishBackTransition(restoringPage: self.activePage)
          self.backGesture.recognizer.isEnabled = self.backSwipe && self.canGoBack
          self.changed?(self.activePage)
        }
        self.drainScheduled = false
        self.drainPendingNavigation()
      }
    case "backUpdate":
      if let interrupted = interruptedTransition, let driver = interrupted.driver {
        interruptDelta += value
        let target = interrupted.direction == .push
          ? interruptStartFraction - interruptDelta
          : interruptStartFraction + interruptDelta
        driver.update(min(1, max(0, target)))
        return
      }
      backProgress = min(1, max(0, backProgress + value))
      backTransition?.update(backProgress)
    case "backEnd":
      if let interrupted = interruptedTransition, let driver = interrupted.driver {
        interruptedTransition = nil
        let fraction = interrupted.animator.fractionComplete
        driver.completionSpeed = 1.25
        if interrupted.direction == .push {
          let cancelPush = value > 0.30 || (fraction < 0.58 && value > -0.35)
          if cancelPush {
            changed?(interrupted.fromVC)
            driver.cancel()
          } else {
            driver.finish()
          }
        } else {
          let completePop = value > -0.35 && (fraction > 0.42 || value > 0.40)
          if completePop {
            changed?(interrupted.toVC)
            driver.finish()
          } else {
            changed?(interrupted.fromVC)
            driver.cancel()
          }
        }
        interactionChanged?(false)
        return
      }
      guard let backTransition else { return }
      if value > -0.45 && (backProgress > 0.42 || (backProgress > 0.10 && value > 0.55)) {
        backCommitted = true
        changed?(railPage)
        backTransition.finish()
      } else {
        backTransition.cancel()
      }
    default: break
    }
  }

  private func makeAnimator(
    direction: UINavigationController.Operation,
    from fromVC: UIViewController,
    to toVC: UIViewController,
    interactive: Bool = false
  ) -> JHBrowseSlideAnimator {
    let driver: UIPercentDrivenInteractiveTransition?
    if interactive {
      driver = backTransition
    } else {
      let nonInteractiveDriver = UIPercentDrivenInteractiveTransition()
      nonInteractiveDriver.wantsInteractiveStart = false
      nonInteractiveDriver.completionCurve = .easeOut
      driver = nonInteractiveDriver
    }
    activeDriver = driver
    let fromHides = !expanded && Self.hidesBottomChrome(fromVC)
    let toHides = !expanded && Self.hidesBottomChrome(toVC)
    let animatesBottomCover = fromHides != toHides
    if animatesBottomCover { bottomCoverActive = true }
    let animator = JHBrowseSlideAnimator(
      direction: direction,
      interactive: interactive,
      driver: driver,
      bottomCovering: animatesBottomCover ? toHides : nil
    )
    if animatesBottomCover {
      animator.onBottomCover = bottomCoverChanged
    }
    animator.onStart = { [weak self] record in
      guard let self else { return }
      self.activeTransition = record
      if !self.expanded, self.backSwipe {
        self.backGesture.recognizer.isEnabled = true
      }
    }
    animator.onComplete = { [weak self] record, completed in
      guard let self else { return }
      if self.activeTransition === record { self.activeTransition = nil }
      if self.activeDriver === record.driver { self.activeDriver = nil }
      if animatesBottomCover { self.bottomCoverActive = false }
      if self.interruptedTransition === record {
        self.interruptedTransition = nil
        self.interactionChanged?(false)
      }
      if !self.expanded {
        self.pages = self.primary.viewControllers
        self.pruneSupersededDetails()
        self.backGesture.recognizer.isEnabled = self.backSwipe && self.canGoBack
        if !completed || record.wasInterrupted {
          self.expectedPage = nil
          self.changed?(self.activePage)
        }
      }
      self.drainScheduled = false
      DispatchQueue.main.async { [weak self] in self?.drainPendingNavigation() }
    }
    return animator
  }

  private static func isSearchFadePair(_ fromVC: UIViewController, _ toVC: UIViewController) -> Bool {
    let a = fromVC as? JHBrowseListPage
    let b = toVC as? JHBrowseListPage
    return a?.isSearchEditor == true || b?.isSearchEditor == true
  }

  private func makePrimaryCrossFadeAnimator(
    direction: UINavigationController.Operation,
    from fromVC: UIViewController,
    to toVC: UIViewController
  ) -> JHBrowseCrossFadeAnimator {
    let driver = UIPercentDrivenInteractiveTransition()
    driver.wantsInteractiveStart = false
    driver.completionCurve = .easeInOut
    activeDriver = driver
    let toList = toVC as? JHBrowseListPage
    let fromList = fromVC as? JHBrowseListPage
    if let toList, let fromList {
      toList.prepareSearchBoxMorph(fromEditor: fromList.isSearchEditor)
    }
    let animator = JHBrowseCrossFadeAnimator(direction: direction, duration: 0.24, driver: driver)
    let covering = Self.hidesBottomChrome(toVC)
    let changesTabs = Self.hidesBottomChrome(fromVC) != covering
    if changesTabs { bottomCoverActive = true }
    animator.onAlongside = { [weak self, weak toList] in
      if changesTabs { self?.bottomCoverChanged?(.fade(covering: covering)) }
      toList?.commitSearchBoxMorph()
    }
    animator.onStart = { [weak self] record in
      guard let self else { return }
      if changesTabs, let page = record.toVC?.viewIfLoaded {
        self.bottomCoverChanged?(.prepare(covering: covering, page: page, fade: true))
      }
      self.activeTransition = record
      if !self.expanded, self.backSwipe {
        self.backGesture.recognizer.isEnabled = true
      }
    }
    animator.onComplete = { [weak self, weak toList] record, completed in
      toList?.resetSearchBoxMorph()
      guard let self else { return }
      if changesTabs && self.bottomCoverActive {
        self.bottomCoverActive = false
        self.bottomCoverChanged?(.complete(covered: completed ? covering : !covering))
      }
      if self.activeTransition === record { self.activeTransition = nil }
      if self.activeDriver === record.driver { self.activeDriver = nil }
      if self.interruptedTransition === record {
        self.interruptedTransition = nil
        self.interactionChanged?(false)
      }
      if !self.expanded {
        self.pages = self.primary.viewControllers
        self.pruneSupersededDetails()
        self.backGesture.recognizer.isEnabled = self.backSwipe && self.canGoBack
        if !completed || record.wasInterrupted {
          self.expectedPage = nil
          self.changed?(self.activePage)
        }
      }
      self.drainScheduled = false
      DispatchQueue.main.async { [weak self] in self?.drainPendingNavigation() }
    }
    return animator
  }

  private func makeSecondaryAnimator(direction: UINavigationController.Operation) -> JHBrowseCrossFadeAnimator {
    let driver = UIPercentDrivenInteractiveTransition()
    driver.wantsInteractiveStart = false
    driver.completionCurve = .easeOut
    secondaryDriver = driver
    let animator = JHBrowseCrossFadeAnimator(direction: direction, driver: driver)
    animator.onStart = { [weak self] record in
      self?.secondaryTransition = record
    }
    animator.onComplete = { [weak self] record, _ in
      guard let self else { return }
      if self.secondaryTransition === record { self.secondaryTransition = nil }
      if self.secondaryDriver === record.driver { self.secondaryDriver = nil }
      self.drainScheduled = false
      DispatchQueue.main.async { [weak self] in self?.drainPendingNavigation() }
    }
    return animator
  }

  func navigationController(
    _ navigationController: UINavigationController, animationControllerFor operation: UINavigationController.Operation,
    from fromVC: UIViewController, to toVC: UIViewController
  ) -> (any UIViewControllerAnimatedTransitioning)? {
    guard operation != .none else { return nil }
    if expanded && navigationController === secondary {
      return makeSecondaryAnimator(direction: operation)
    }
    guard navigationController === primary else { return nil }
    if let sectionTransition, sectionTransition.destination === toVC {
      return makeAnimator(direction: sectionTransition.direction, from: fromVC, to: toVC)
    }
    if !expanded, operation == .pop, backTransition != nil {
      return makeAnimator(direction: .pop, from: fromVC, to: toVC, interactive: true)
    }
    if Self.isSearchFadePair(fromVC, toVC) {
      return makePrimaryCrossFadeAnimator(direction: operation, from: fromVC, to: toVC)
    }
    let transitioningPage = operation == .push ? toVC : fromVC
    guard transitioningPage.preferredTransition == nil else { return nil }
    return makeAnimator(direction: operation, from: fromVC, to: toVC)
  }

  func navigationController(
    _ navigationController: UINavigationController, interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
  ) -> (any UIViewControllerInteractiveTransitioning)? {
    if let slide = animationController as? JHBrowseSlideAnimator { return slide.driver }
    if let fade = animationController as? JHBrowseCrossFadeAnimator { return fade.driver }
    return nil
  }
}

@available(iOS 27.1, *)
private final class JHBrowseNavigation: UINavigationController {
  var sheetTransition: UIViewControllerTransitioningDelegate?
  override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }

  override func viewDidLoad() {
    super.viewDidLoad()
    hidesBarsOnSwipe = false
    hidesBarsOnTap = false
    navigationBar.prefersLargeTitles = false
    topViewController?.navigationItem.navigationBarMinimization.minimizationBehavior = .never
  }

  func hasHorizontalScroll(at point: CGPoint) -> Bool {
    var touched = view.hitTest(point, with: nil)
    while let candidate = touched, candidate !== view {
      if let strip = candidate as? UIScrollView, strip.isScrollEnabled,
         strip.contentSize.width > strip.bounds.width + 1 {
        let rtl = strip.effectiveUserInterfaceLayoutDirection == .rightToLeft
        if rtl {
          let maxOffset = max(0, strip.contentSize.width - strip.bounds.width)
          if strip.contentOffset.x < maxOffset - 0.5 { return true }
        } else if strip.contentOffset.x > 0.5 {
          return true
        }
      }
      touched = candidate.superview
    }
    return false
  }
}

private final class JHBrowseActiveTransition {
  let direction: UINavigationController.Operation
  let interactive: Bool
  let animator: UIViewPropertyAnimator
  weak var driver: UIPercentDrivenInteractiveTransition?
  weak var fromVC: UIViewController?
  weak var toVC: UIViewController?
  var wasInterrupted = false

  init(
    direction: UINavigationController.Operation,
    interactive: Bool,
    animator: UIViewPropertyAnimator,
    driver: UIPercentDrivenInteractiveTransition?,
    fromVC: UIViewController,
    toVC: UIViewController
  ) {
    self.direction = direction
    self.interactive = interactive
    self.animator = animator
    self.driver = driver
    self.fromVC = fromVC
    self.toVC = toVC
  }
}

/// Lightweight single-snapshot transition for hosted Flutter roots (e.g. Download):
/// snapshots only the outgoing surface once (without blocking `afterScreenUpdates: true`)
/// and animates the live incoming view via GPU transform.
private final class JHSectionSnapshot: UIView {
  private let outgoing: UIView

  init?(source: UIView) {
    let bounds = source.bounds
    guard bounds.width > 0, bounds.height > 0,
          let snapshot = source.snapshotView(afterScreenUpdates: false) else { return nil }
    self.outgoing = snapshot
    super.init(frame: source.frame)
    isUserInteractionEnabled = false
    accessibilityElementsHidden = true
    clipsToBounds = true
    snapshot.frame = bounds
    addSubview(snapshot)
  }

  required init?(coder: NSCoder) { nil }

  func slide(to incoming: UIView, forward: Bool) -> UIViewPropertyAnimator? {
    guard bounds.size == incoming.bounds.size else { return nil }
    let width = bounds.width * (incoming.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1)
    incoming.transform = CGAffineTransform(translationX: forward ? width : -width / 3, y: 0)
    let animator = JHSectionMotion.animator()
    animator.addAnimations { [weak self, weak incoming] in
      incoming?.transform = .identity
      self?.transform = CGAffineTransform(translationX: forward ? -width / 3 : width, y: 0)
    }
    return animator
  }
}

private enum JHSectionMotion {
  static let duration: TimeInterval = 0.22
  static func timing() -> UICubicTimingParameters {
    UICubicTimingParameters(controlPoint1: CGPoint(x: 0.22, y: 1.0), controlPoint2: CGPoint(x: 0.36, y: 1.0))
  }
  static func animator() -> UIViewPropertyAnimator {
    UIViewPropertyAnimator(duration: duration, timingParameters: timing())
  }
}

@available(iOS 27.1, *)
private final class JHBrowseSlideAnimator: NSObject, UIViewControllerAnimatedTransitioning {
  private let direction: UINavigationController.Operation
  fileprivate let interactive: Bool
  fileprivate let driver: UIPercentDrivenInteractiveTransition?
  private let bottomCovering: Bool?
  var onStart: ((JHBrowseActiveTransition) -> Void)?
  var onComplete: ((JHBrowseActiveTransition, Bool) -> Void)?
  var onBottomCover: ((JHBottomCoverPhase) -> Void)?
  private var active: JHBrowseActiveTransition?

  init(
    direction: UINavigationController.Operation,
    interactive: Bool = false,
    driver: UIPercentDrivenInteractiveTransition? = nil,
    bottomCovering: Bool? = nil
  ) {
    self.direction = direction
    self.interactive = interactive
    self.driver = driver
    self.bottomCovering = bottomCovering
  }

  func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
    interactive ? 0.24 : JHSectionMotion.duration
  }

  func interruptibleAnimator(using context: any UIViewControllerContextTransitioning) -> any UIViewImplicitlyAnimating {
    if let active { return active.animator }
    guard let outgoing = context.view(forKey: .from),
          let incoming = context.view(forKey: .to),
          let fromVC = context.viewController(forKey: .from),
          let destination = context.viewController(forKey: .to) else {
      let empty = UIViewPropertyAnimator(duration: 0, curve: .linear)
      empty.addCompletion { _ in context.completeTransition(false) }
      return empty
    }
    let container = context.containerView
    let width = container.bounds.width * (container.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1)
    let forward = direction == .push
    let endFrame = context.finalFrame(for: destination)
    let outgoingTransform = outgoing.transform
    let incomingStart = forward ? width : -width / 3
    let outgoingEnd = forward ? -width / 3 : width

    incoming.frame = endFrame.offsetBy(dx: incomingStart, dy: 0)
    if forward {
      container.insertSubview(incoming, aboveSubview: outgoing)
    } else {
      container.insertSubview(incoming, belowSubview: outgoing)
    }

    let bottomCoverCallback = onBottomCover
    let bottomCovering = self.bottomCovering
    if let bottomCovering {
      bottomCoverCallback?(.prepare(covering: bottomCovering, page: forward ? incoming : outgoing, fade: false))
    }

    let timing: any UITimingCurveProvider = interactive
      ? UICubicTimingParameters(animationCurve: .linear)
      : JHSectionMotion.timing()
    let animator = UIViewPropertyAnimator(duration: transitionDuration(using: context), timingParameters: timing)
    animator.isUserInteractionEnabled = true
    animator.addAnimations {
      incoming.frame = endFrame
      outgoing.transform = outgoingTransform.translatedBy(x: outgoingEnd, y: 0)
    }
    let record = JHBrowseActiveTransition(
      direction: direction,
      interactive: interactive,
      animator: animator,
      driver: driver,
      fromVC: fromVC,
      toVC: destination
    )
    active = record
    let finishCallback = onComplete
    animator.addCompletion { [weak self] position in
      let completed = (position == .end) && !context.transitionWasCancelled
      outgoing.transform = outgoingTransform
      if !completed {
        incoming.removeFromSuperview()
      } else {
        incoming.frame = endFrame
      }
      if let bottomCovering {
        bottomCoverCallback?(.complete(covered: completed ? bottomCovering : !bottomCovering))
      }
      context.completeTransition(completed)
      finishCallback?(record, completed)
      self?.active = nil
    }
    onStart?(record)
    return animator
  }

  func animateTransition(using context: any UIViewControllerContextTransitioning) {
    interruptibleAnimator(using: context).startAnimation()
  }
}

private final class JHBrowseCrossFadeAnimator: NSObject, UIViewControllerAnimatedTransitioning {
  private let direction: UINavigationController.Operation
  private let duration: TimeInterval
  fileprivate let driver: UIPercentDrivenInteractiveTransition?
  var onStart: ((JHBrowseActiveTransition) -> Void)?
  var onAlongside: (() -> Void)?
  var onComplete: ((JHBrowseActiveTransition, Bool) -> Void)?
  private var active: JHBrowseActiveTransition?

  init(
    direction: UINavigationController.Operation,
    duration: TimeInterval = 0.16,
    driver: UIPercentDrivenInteractiveTransition? = nil
  ) {
    self.direction = direction
    self.duration = duration
    self.driver = driver
  }

  func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
    duration
  }

  func interruptibleAnimator(using context: any UIViewControllerContextTransitioning) -> any UIViewImplicitlyAnimating {
    if let active { return active.animator }
    guard let outgoing = context.view(forKey: .from),
          let incoming = context.view(forKey: .to),
          let fromVC = context.viewController(forKey: .from),
          let destination = context.viewController(forKey: .to) else {
      let empty = UIViewPropertyAnimator(duration: 0, curve: .linear)
      empty.addCompletion { _ in context.completeTransition(false) }
      return empty
    }
    let container = context.containerView
    let endFrame = context.finalFrame(for: destination)
    incoming.frame = endFrame
    incoming.alpha = 0
    container.insertSubview(incoming, aboveSubview: outgoing)

    let animator = UIViewPropertyAnimator(
      duration: transitionDuration(using: context),
      timingParameters: UICubicTimingParameters(animationCurve: .easeInOut)
    )
    animator.isUserInteractionEnabled = true
    let alongside = onAlongside
    animator.addAnimations {
      incoming.alpha = 1
      alongside?()
    }
    let record = JHBrowseActiveTransition(
      direction: direction,
      interactive: false,
      animator: animator,
      driver: driver,
      fromVC: fromVC,
      toVC: destination
    )
    active = record
    let finishCallback = onComplete
    animator.addCompletion { [weak self] position in
      let completed = (position == .end) && !context.transitionWasCancelled
      if !completed {
        incoming.removeFromSuperview()
      } else {
        incoming.alpha = 1
        incoming.frame = endFrame
      }
      context.completeTransition(completed)
      finishCallback?(record, completed)
      self?.active = nil
    }
    onStart?(record)
    return animator
  }

  func animateTransition(using context: any UIViewControllerContextTransitioning) {
    interruptibleAnimator(using: context).startAnimation()
  }
}

private enum JHBrowseListCommand: String {
  case start, refresh, next
}

private enum JHBrowseSearchInput {
  case home
  case section(JHBrowseSection)
  case text(String)
  case tag(String)
  case history(String)
  case quickSearch(name: String, query: String)
  case configured([String: Any])
  case image(String)

  var query: String? {
    switch self {
    case .home, .section, .image: nil
    case .configured(let config): config["keyword"] as? String
    case let .quickSearch(name, value):
      value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : value
    case let .text(value), let .tag(value), let .history(value): value
    }
  }

  var editableQuery: String? {
    switch self {
    case let .quickSearch(_, value):
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    default:
      return query
    }
  }

  var request: [String: Any] {
    switch self {
    case .home: ["source": "home"]
    case .section(.history): ["source": "historyPage"]
    case .section(let section): ["source": section.rawValue]
    case .text(let value): ["source": "text", "keyword": value]
    case .tag(let value): ["source": "tag", "keyword": value]
    case .history(let value): ["source": "history", "keyword": value]
    case .quickSearch(let name, _): ["source": "quickSearch", "presetName": name]
    case .configured(let config): ["source": "text", "config": config]
    case .image(let url): ["source": "image", "imageUrl": url]
    }
  }
}

@available(iOS 27.1, *)
private final class JHListTitleBarView: UIView {
  enum SearchBoxMode {
    case hidden
    case display(query: String, count: String?)
    case edit(placeholder: String)
  }

  let titleLabel = UILabel()
  let searchBox = UIView()
  let searchTextField = UITextField()
  private let glassContainer: UIVisualEffectView
  private let searchGlass: UIVisualEffectView
  private let imageSearchGlass: UIVisualEffectView
  private let searchIcon = UIImageView()
  private let searchQueryLabel = UILabel()
  private let searchCountLabel = UILabel()
  private let displaySpacer = UIView()
  private let displayRow = UIStackView()
  private let onSearchTap: () -> Void
  private var searchBoxTrailing: NSLayoutConstraint?
  private var editingMode = false
  private var editorChromeVisible = false
  let imageSearchButton: UIButton
  let filterButton: UIButton

  init(onImageSearch: @escaping () -> Void, onFilter: @escaping () -> Void, onSearchTap: @escaping () -> Void) {
    self.onSearchTap = onSearchTap
    let containerEffect = UIGlassContainerEffect()
    containerEffect.spacing = 6
    glassContainer = UIVisualEffectView(effect: containerEffect)

    let glassEffect = UIGlassEffect(style: .regular)
    glassEffect.isInteractive = true
    searchGlass = UIVisualEffectView(effect: glassEffect)

    let imageGlassEffect = UIGlassEffect(style: .regular)
    imageGlassEffect.isInteractive = true
    imageSearchGlass = UIVisualEffectView(effect: imageGlassEffect)

    imageSearchButton = UIButton(type: .system, primaryAction: UIAction { _ in onImageSearch() })
    imageSearchButton.accessibilityIdentifier = "jhentai.attachment"
    imageSearchButton.translatesAutoresizingMaskIntoConstraints = false

    var filterConfig = UIButton.Configuration.glass()
    filterConfig.cornerStyle = .capsule
    filterConfig.contentInsets = .zero
    filterButton = UIButton(configuration: filterConfig, primaryAction: UIAction { _ in onFilter() })
    filterButton.accessibilityIdentifier = "jhentai.filter"
    filterButton.translatesAutoresizingMaskIntoConstraints = false

    super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    backgroundColor = .clear

    titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.accessibilityTraits = .header
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

    glassContainer.translatesAutoresizingMaskIntoConstraints = false
    glassContainer.isHidden = true

    searchBox.translatesAutoresizingMaskIntoConstraints = false
    searchBox.accessibilityIdentifier = "jhentai.searchBar"
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleSearchBoxTap))
    tap.cancelsTouchesInView = false
    searchBox.addGestureRecognizer(tap)

    searchGlass.cornerConfiguration = .capsule()
    searchGlass.translatesAutoresizingMaskIntoConstraints = false
    searchBox.addSubview(searchGlass)

    imageSearchGlass.cornerConfiguration = .capsule()
    imageSearchGlass.translatesAutoresizingMaskIntoConstraints = false
    imageSearchGlass.contentView.addSubview(imageSearchButton)

    searchIcon.image = UIImage(
      systemName: "magnifyingglass",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    )
    searchIcon.contentMode = .scaleAspectFit
    searchIcon.translatesAutoresizingMaskIntoConstraints = false
    searchIcon.setContentHuggingPriority(.required, for: .horizontal)
    searchIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

    // Match UIKit's default Liquid Glass navigation bar search capsule metrics
    // (44pt height flush with adjacent glass bar buttons, default body font).
    let systemSearchField = UISearchTextField()
    let systemSearchFont = systemSearchField.font ?? .preferredFont(forTextStyle: .body)
    let systemSearchHeight = max(44, systemSearchField.sizeThatFits(CGSize(width: 300, height: 100)).height)
    searchQueryLabel.font = systemSearchFont
    searchQueryLabel.adjustsFontForContentSizeCategory = true
    searchQueryLabel.lineBreakMode = .byTruncatingTail
    searchQueryLabel.translatesAutoresizingMaskIntoConstraints = false
    searchQueryLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    searchQueryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    searchCountLabel.font = .systemFont(ofSize: 12, weight: .regular)
    searchCountLabel.lineBreakMode = .byClipping
    searchCountLabel.translatesAutoresizingMaskIntoConstraints = false
    searchCountLabel.setContentHuggingPriority(.required, for: .horizontal)
    searchCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    displaySpacer.isUserInteractionEnabled = false
    displaySpacer.translatesAutoresizingMaskIntoConstraints = false
    displaySpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    displaySpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    searchTextField.font = systemSearchFont
    searchTextField.adjustsFontForContentSizeCategory = true
    searchTextField.borderStyle = .none
    searchTextField.returnKeyType = .search
    searchTextField.clearButtonMode = .whileEditing
    searchTextField.enablesReturnKeyAutomatically = false
    searchTextField.autocorrectionType = .no
    searchTextField.autocapitalizationType = .none
    searchTextField.translatesAutoresizingMaskIntoConstraints = false
    searchTextField.setContentHuggingPriority(.defaultLow, for: .horizontal)
    searchTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    searchTextField.isHidden = true

    displayRow.axis = .horizontal
    displayRow.alignment = .center
    displayRow.spacing = 6
    displayRow.translatesAutoresizingMaskIntoConstraints = false
    displayRow.addArrangedSubview(searchQueryLabel)
    displayRow.addArrangedSubview(searchCountLabel)
    displayRow.addArrangedSubview(displaySpacer)

    searchGlass.contentView.addSubview(searchIcon)
    searchGlass.contentView.addSubview(displayRow)
    searchGlass.contentView.addSubview(searchTextField)

    glassContainer.contentView.addSubview(imageSearchGlass)
    glassContainer.contentView.addSubview(searchBox)

    addSubview(titleLabel)
    addSubview(glassContainer)
    addSubview(filterButton)

    let boxTrailing = searchBox.trailingAnchor.constraint(equalTo: glassContainer.contentView.trailingAnchor, constant: 0)
    searchBoxTrailing = boxTrailing

    NSLayoutConstraint.activate([
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
      titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: filterButton.leadingAnchor, constant: -10),
      glassContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
      glassContainer.trailingAnchor.constraint(equalTo: filterButton.leadingAnchor, constant: -8),
      glassContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
      glassContainer.heightAnchor.constraint(equalToConstant: 44),
      searchBox.leadingAnchor.constraint(equalTo: glassContainer.contentView.leadingAnchor),
      boxTrailing,
      searchBox.centerYAnchor.constraint(equalTo: glassContainer.contentView.centerYAnchor),
      searchBox.heightAnchor.constraint(equalToConstant: systemSearchHeight),
      searchGlass.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor),
      searchGlass.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor),
      searchGlass.topAnchor.constraint(equalTo: searchBox.topAnchor),
      searchGlass.bottomAnchor.constraint(equalTo: searchBox.bottomAnchor),
      searchIcon.leadingAnchor.constraint(equalTo: searchGlass.contentView.leadingAnchor, constant: 14),
      searchIcon.centerYAnchor.constraint(equalTo: searchGlass.contentView.centerYAnchor),
      searchIcon.widthAnchor.constraint(equalToConstant: 18),
      searchIcon.heightAnchor.constraint(equalToConstant: 18),
      displayRow.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
      displayRow.trailingAnchor.constraint(equalTo: searchGlass.contentView.trailingAnchor, constant: -12),
      displayRow.topAnchor.constraint(equalTo: searchGlass.contentView.topAnchor),
      displayRow.bottomAnchor.constraint(equalTo: searchGlass.contentView.bottomAnchor),
      searchTextField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 8),
      searchTextField.trailingAnchor.constraint(equalTo: searchGlass.contentView.trailingAnchor, constant: -12),
      searchTextField.topAnchor.constraint(equalTo: searchGlass.contentView.topAnchor),
      searchTextField.bottomAnchor.constraint(equalTo: searchGlass.contentView.bottomAnchor),
      imageSearchGlass.trailingAnchor.constraint(equalTo: glassContainer.contentView.trailingAnchor),
      imageSearchGlass.centerYAnchor.constraint(equalTo: glassContainer.contentView.centerYAnchor),
      imageSearchGlass.widthAnchor.constraint(equalToConstant: 44),
      imageSearchGlass.heightAnchor.constraint(equalToConstant: 44),
      imageSearchButton.leadingAnchor.constraint(equalTo: imageSearchGlass.contentView.leadingAnchor),
      imageSearchButton.trailingAnchor.constraint(equalTo: imageSearchGlass.contentView.trailingAnchor),
      imageSearchButton.topAnchor.constraint(equalTo: imageSearchGlass.contentView.topAnchor),
      imageSearchButton.bottomAnchor.constraint(equalTo: imageSearchGlass.contentView.bottomAnchor),
      filterButton.trailingAnchor.constraint(equalTo: trailingAnchor),
      filterButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      filterButton.widthAnchor.constraint(equalToConstant: 44),
      filterButton.heightAnchor.constraint(equalToConstant: 44),
    ])
    setEditorChromeVisible(false)
  }

  required init?(coder: NSCoder) { nil }

  @objc private func handleSearchBoxTap() {
    if editingMode {
      searchTextField.becomeFirstResponder()
    } else {
      onSearchTap()
    }
  }

  func setEditorChromeVisible(_ visible: Bool) {
    editorChromeVisible = visible
    searchBoxTrailing?.constant = visible ? -52 : 0
    imageSearchGlass.alpha = visible ? 1 : 0
    imageSearchGlass.transform = visible ? .identity : CGAffineTransform(scaleX: 0.65, y: 0.65)
    imageSearchGlass.isUserInteractionEnabled = visible
    imageSearchButton.isAccessibilityElement = visible
  }

  func configureSearchBox(
    mode: SearchBoxMode,
    foreground: UIColor,
    secondary: UIColor,
    accent: UIColor,
    isDark: Bool
  ) {
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    glassContainer.overrideUserInterfaceStyle = style
    searchGlass.overrideUserInterfaceStyle = style
    imageSearchGlass.overrideUserInterfaceStyle = style
    searchIcon.tintColor = accent
    switch mode {
    case .hidden:
      editingMode = false
      titleLabel.isHidden = false
      glassContainer.isHidden = true
      displayRow.isHidden = true
      searchTextField.isHidden = true
    case let .display(query, count):
      editingMode = false
      titleLabel.isHidden = true
      glassContainer.isHidden = false
      searchBox.isAccessibilityElement = true
      searchBox.accessibilityTraits = .searchField
      searchTextField.isHidden = true
      displayRow.isHidden = false
      searchQueryLabel.text = query
      searchQueryLabel.textColor = foreground
      if let count, !count.isEmpty {
        searchCountLabel.text = count
        searchCountLabel.textColor = secondary
        searchCountLabel.isHidden = false
        searchBox.accessibilityLabel = "\(query) \(count)"
      } else {
        searchCountLabel.text = nil
        searchCountLabel.isHidden = true
        searchBox.accessibilityLabel = query
      }
    case let .edit(placeholder):
      editingMode = true
      titleLabel.isHidden = true
      glassContainer.isHidden = false
      searchBox.isAccessibilityElement = false
      displayRow.isHidden = true
      searchTextField.isHidden = false
      searchTextField.textColor = foreground
      searchTextField.tintColor = accent
      searchTextField.attributedPlaceholder = NSAttributedString(
        string: placeholder,
        attributes: [.foregroundColor: secondary]
      )
    }
  }

  func prepareMorph(fromEditor: Bool, toEditor: Bool) {
    guard !glassContainer.isHidden else { return }
    if !fromEditor && toEditor {
      setEditorChromeVisible(false)
      layoutIfNeeded()
    } else if fromEditor && !toEditor {
      setEditorChromeVisible(true)
      searchCountLabel.alpha = 0
      layoutIfNeeded()
    } else if toEditor {
      glassContainer.alpha = 0.25
      glassContainer.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
    }
  }

  func commitMorph() {
    setEditorChromeVisible(editingMode)
    glassContainer.alpha = 1
    glassContainer.transform = .identity
    searchCountLabel.alpha = 1
    layoutIfNeeded()
  }

  func resetMorph() {
    setEditorChromeVisible(editingMode)
    glassContainer.alpha = 1
    glassContainer.transform = .identity
    searchCountLabel.alpha = 1
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.layoutFittingExpandedSize.width, height: 44)
  }
}

@available(iOS 27.1, *)
private final class JHRankTitleBarView: UIView {
  let titleLabel = UILabel()
  let periodBar: JHRankPeriodBar

  init(
    title: String,
    items: [(id: String, title: String)],
    selected: String,
    foreground: UIColor,
    onSelect: @escaping (String) -> Void
  ) {
    periodBar = JHRankPeriodBar(
      items: items,
      selected: selected,
      onSelect: onSelect
    )
    periodBar.translatesAutoresizingMaskIntoConstraints = false

    super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    backgroundColor = .clear

    titleLabel.text = title
    titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.textColor = foreground
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.accessibilityTraits = .header
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    titleLabel.setContentHuggingPriority(.required, for: .horizontal)

    addSubview(titleLabel)
    addSubview(periodBar)

    // Give short period names breathing room without overriding UIKit's height
    // or compressing a longer localized title on a narrow pane.
    let minimumWidth = periodBar.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(items.count) * 48)
    minimumWidth.priority = UILayoutPriority(749)
    NSLayoutConstraint.activate([
      minimumWidth,
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
      titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      periodBar.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 10),
      periodBar.trailingAnchor.constraint(equalTo: trailingAnchor),
      periodBar.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.layoutFittingExpandedSize.width, height: 44)
  }
}

private final class JHSearchHistoryCell: UITableViewCell {
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private var trailingConstraint: NSLayoutConstraint!

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    insetsLayoutMarginsFromSafeArea = false
    contentView.insetsLayoutMarginsFromSafeArea = false
    iconView.contentMode = .scaleAspectFit
    iconView.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.numberOfLines = 1
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(iconView)
    contentView.addSubview(titleLabel)
    trailingConstraint = titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
    NSLayoutConstraint.activate([
      iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
      iconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 20),
      iconView.heightAnchor.constraint(equalToConstant: 20),
      titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),
      trailingConstraint,
      titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func configure(
    symbol: String,
    accent: UIColor,
    text: String,
    raw: String?,
    foreground: UIColor,
    secondary: UIColor,
    background: UIColor?,
    trailingClearance: CGFloat
  ) {
    backgroundColor = background
    contentView.backgroundColor = background
    iconView.image = UIImage(
      systemName: symbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
    )
    iconView.tintColor = accent
    if let raw, !raw.isEmpty, raw != text {
      let attributed = NSMutableAttributedString(
        string: text,
        attributes: [.foregroundColor: foreground, .font: UIFont.preferredFont(forTextStyle: .body)]
      )
      attributed.append(NSAttributedString(
        string: "  \(raw)",
        attributes: [.foregroundColor: secondary, .font: UIFont.preferredFont(forTextStyle: .footnote)]
      ))
      titleLabel.attributedText = attributed
    } else {
      titleLabel.attributedText = nil
      titleLabel.text = text
      titleLabel.font = .preferredFont(forTextStyle: .body)
      titleLabel.textColor = foreground
    }
    trailingConstraint.constant = -max(16, trailingClearance)
  }
}

@available(iOS 27.1, *)
private final class JHBrowseListPage: UIViewController, UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate {
  private weak var browse: JHNativeBrowse?
  fileprivate let id = UUID().uuidString
  private let home: Bool
  private var filterDraft: JHNativeBrowse.Packet?
  private var draftHasFilters: Bool?
  fileprivate private(set) var scrollPosition: (offset: CGFloat, towardTop: Bool) = (0, false)
  private var input: JHBrowseSearchInput?
  private var editingSearch: Bool
  private var hasCommittedResults: Bool
  private var searchEditorConfigured = false
  private var pending = false
  private var failedCommand: JHBrowseListCommand?
  private var sectionOptions: JHNativeBrowse.Packet = [:]
  private var rankType = "day"
  private var section: JHBrowseSection? {
    if case .section(let section) = input { return section }
    return nil
  }
  private var renderedPacket: JHNativeBrowse.Packet = [:]
  private var history: [JHNativeBrowse.Packet] = []
  private var completions: [JHNativeBrowse.Packet] = []
  private var completionRequest: DispatchWorkItem?
  private var completionRevision = 0
  fileprivate var isSearchEditor: Bool { editingSearch }
  fileprivate var isSearchResults: Bool { !home && section == nil && !editingSearch }
  fileprivate var canExitSearchEditorToResults: Bool { editingSearch && hasCommittedResults }
  fileprivate var isHome: Bool { home }
  fileprivate var isHistorySection: Bool { section == .history }
  fileprivate func refreshHistoryIfNeeded() {
    guard isHistorySection, isViewLoaded, !pending else { return }
    load(.refresh)
  }
  private var editorText: String {
    get { titleBarView?.searchTextField.text ?? pendingEditorText }
    set {
      pendingEditorText = newValue
      if titleBarView?.searchTextField.text != newValue {
        titleBarView?.searchTextField.text = newValue
      }
    }
  }
  private var pendingEditorText: String = ""
  private var morphPrepared = false
  private var isMorphingSearchBar = false
  private var searchMorphGeneration = 0
  private var typing: Bool { !editorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private let historyHeader = UITableView(frame: .zero, style: .plain)
  private let historyTitleContainer = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 30))
  private let historyTitleLabel = UILabel()
  private let emptyHistoryHeader = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 0.01))
  private var historyHeaderPositioned = false
  private var shelves: JHBrowseHomeShelves?
  private var rankBar: JHRankPeriodBar?
  private var rankTitleBarView: JHRankTitleBarView?
  private var titleBarView: JHListTitleBarView?
  private let initialSearchText: String?
  private var hasFilterButton: Bool { home || section == .favorite || section == .watched || section == nil }
  private var filterIsActive: Bool { draftHasFilters ?? (renderedPacket["filterActive"] as? Bool == true) }
  fileprivate var currentSearchQuery: String? {
    guard !home && section == nil else { return nil }
    if let query = renderedPacket["query"] as? String {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    if let query = input?.query {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    return nil
  }
  private var editableSearchQuery: String? {
    guard !home && section == nil else { return nil }
    if let query = renderedPacket["query"] as? String {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    if let query = input?.editableQuery {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    return nil
  }
  private var lastDrawnInsets: UIEdgeInsets?
  private lazy var gallery = JHNativeGalleryList(data: [:], connection: JHGallerySurfaceConnection { [weak self] method, args, result in
    self?.receive(method, args, result)
  })

  init(browse: JHNativeBrowse, input: JHBrowseSearchInput? = nil, initialSearchText: String? = nil) {
    self.browse = browse
    self.input = input
    self.initialSearchText = initialSearchText
    let isHomeInput: Bool
    if case .home? = input { isHomeInput = true } else { isHomeInput = false }
    home = isHomeInput
    let isSectionInput: Bool
    if case .section? = input { isSectionInput = true } else { isSectionInput = false }
    editingSearch = input == nil
    hasCommittedResults = input != nil && !isHomeInput && !isSectionInput
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }
  deinit {
    completionRequest?.cancel()
    browse?.request("closeList", ["id": id])
  }

  private func ensureSearchEditorConfigured() {
    guard !searchEditorConfigured, let browse else { return }
    searchEditorConfigured = true
    historyHeader.backgroundColor = browse.background
    historyHeader.dataSource = self
    historyHeader.delegate = self
    historyHeader.contentInsetAdjustmentBehavior = .never
    historyHeader.automaticallyAdjustsScrollIndicatorInsets = false
    historyHeader.insetsContentViewsToSafeArea = false
    historyHeader.insetsLayoutMarginsFromSafeArea = false
    historyHeader.bottomEdgeEffect.isHidden = true
    historyHeader.keyboardDismissMode = .onDrag
    historyHeader.sectionHeaderTopPadding = 0
    historyHeader.register(JHSearchHistoryCell.self, forCellReuseIdentifier: "suggestion")
    historyHeader.separatorInset = UIEdgeInsets(top: 0, left: 54, bottom: 0, right: 0)
    historyHeader.rowHeight = 52
    historyHeader.estimatedRowHeight = 52

    historyTitleContainer.backgroundColor = .clear
    historyTitleContainer.insetsLayoutMarginsFromSafeArea = false
    historyTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
    historyTitleLabel.translatesAutoresizingMaskIntoConstraints = false
    historyTitleContainer.addSubview(historyTitleLabel)
    NSLayoutConstraint.activate([
      historyTitleLabel.leadingAnchor.constraint(equalTo: historyTitleContainer.leadingAnchor, constant: 20),
      historyTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: historyTitleContainer.trailingAnchor, constant: -16),
      historyTitleLabel.centerYAnchor.constraint(equalTo: historyTitleContainer.centerYAnchor),
    ])
    historyHeader.tableHeaderView = emptyHistoryHeader
    historyHeader.isHidden = !editingSearch
    view.addSubview(historyHeader)
  }

  private func updateHistoryTableHeader() {
    guard searchEditorConfigured else { return }
    let showTitle = !showingCompletions && !searchRows.isEmpty
    if showTitle {
      historyTitleLabel.text = browse?.label("history")
      historyTitleLabel.textColor = jhDetailColor(browse?.palette["secondary"]) ?? .secondaryLabel
      let width = max(1, view.bounds.width)
      if historyTitleContainer.frame.size != CGSize(width: width, height: 30) {
        historyTitleContainer.frame = CGRect(x: 0, y: 0, width: width, height: 30)
      }
      if historyHeader.tableHeaderView !== historyTitleContainer {
        historyHeader.tableHeaderView = historyTitleContainer
      }
    } else if historyHeader.tableHeaderView !== emptyHistoryHeader {
      historyHeader.tableHeaderView = emptyHistoryHeader
    }
  }

  private static func sameSearchRows(_ lhs: [JHNativeBrowse.Packet], _ rhs: [JHNativeBrowse.Packet]) -> Bool {
    guard lhs.count == rhs.count else { return false }
    for (a, b) in zip(lhs, rhs) {
      if (a["query"] as? String) != (b["query"] as? String)
        || (a["title"] as? String) != (b["title"] as? String)
        || (a["raw"] as? String) != (b["raw"] as? String) {
        return false
      }
    }
    return true
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    guard let browse else { return }
    view.backgroundColor = browse.background
    title = browse.label(section?.rawValue ?? (home ? "home" : "search"))
    view.addSubview(gallery)
    updateHeader(expanded: browse.wide)

    if home {
      applySimpleDashboardMode(browse.simpleDashboardMode)
      load(.start)
      return
    }

    guard isSearchEditor else {
      if section == nil {
        navigationItem.title = input?.query?.isEmpty == false ? input?.query : browse.label("search")
        navigationItem.subtitle = nil
        updateFilterBarButton()
      }
      if section == .ranklist {
        let titleText = browse.label("ranklist")
        navigationItem.title = titleText
        let periods = ["day", "month", "year", "allTime"]
        let foreground = jhDetailColor(browse.palette["foreground"]) ?? .label
        let titleBar = JHRankTitleBarView(
          title: titleText,
          items: periods.map { ($0, browse.label($0)) },
          selected: rankType,
          foreground: foreground
        ) { [weak self] choice in
          self?.selectRankPeriod(choice)
        }
        rankTitleBarView = titleBar
        rankBar = titleBar.periodBar
        navigationItem.titleView = titleBar
      }
      load(.start)
      return
    }
    gallery.isHidden = true
    ensureSearchEditorConfigured()
    if !browse.cachedSearchHistory.isEmpty {
      history = browse.cachedSearchHistory
    }
    updateHistoryTableHeader()
    showHistory()
    if let initialSearchText, !initialSearchText.isEmpty {
      editorText = initialSearchText
    }
  }

  fileprivate func enterSearchEditing() {
    guard !editingSearch, isSearchResults, let browse else { return }
    editingSearch = true
    ensureSearchEditorConfigured()
    let prefill = editableSearchQuery ?? ""
    editorText = prefill
    completionRequest?.cancel()
    completionRevision += 1
    completions = []
    if !browse.cachedSearchHistory.isEmpty {
      history = browse.cachedSearchHistory
    }
    UIView.performWithoutAnimation {
      if let navBar = navigationController?.navigationBar {
        for edge in navBar.interactions.compactMap({ $0 as? UIScrollEdgeElementContainerInteraction }) {
          navBar.removeInteraction(edge)
        }
        installSoftHeader(on: navBar)
      }
      browse.refreshRail(for: self)
      layoutHistoryHeader()
      updateHistoryTableHeader()
      historyHeader.reloadData()
      historyHeader.layoutIfNeeded()
      historyHeader.setContentOffset(CGPoint(x: 0, y: -historyHeader.contentInset.top), animated: false)
      historyHeader.isHidden = false
      historyHeader.alpha = 0
      historyHeader.transform = CGAffineTransform(translationX: 0, y: 10)
    }
    updateFilterBarButton(animatedSearchMorph: true)
    focusSearch()
    let animate = !UIAccessibility.isReduceMotionEnabled
    UIView.animate(
      withDuration: animate ? 0.28 : 0,
      delay: 0,
      usingSpringWithDamping: 0.92,
      initialSpringVelocity: 0.2,
      options: [.beginFromCurrentState, .allowUserInteraction]
    ) {
      self.historyHeader.alpha = 1
      self.historyHeader.transform = .identity
      self.gallery.alpha = 0
    } completion: { [weak self] _ in
      guard let self else { return }
      if self.editingSearch {
        self.gallery.isHidden = true
        self.gallery.alpha = 1
      }
    }
    showHistory()
  }

  fileprivate func cancelSearchEditing() {
    guard canExitSearchEditorToResults, let browse else { return }
    titleBarView?.searchTextField.resignFirstResponder()
    editingSearch = false
    UIView.performWithoutAnimation {
      if let navBar = navigationController?.navigationBar {
        for edge in navBar.interactions.compactMap({ $0 as? UIScrollEdgeElementContainerInteraction }) {
          navBar.removeInteraction(edge)
        }
        installSoftHeader(on: navBar)
      }
      browse.refreshRail(for: self)
      gallery.isHidden = false
      gallery.alpha = 0
    }
    updateFilterBarButton(animatedSearchMorph: true)
    let animate = !UIAccessibility.isReduceMotionEnabled
    UIView.animate(
      withDuration: animate ? 0.24 : 0,
      delay: 0,
      options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]
    ) {
      self.gallery.alpha = 1
      self.historyHeader.alpha = 0
      self.historyHeader.transform = CGAffineTransform(translationX: 0, y: 8)
    } completion: { [weak self] _ in
      guard let self else { return }
      if !self.editingSearch {
        self.historyHeader.isHidden = true
        self.historyHeader.alpha = 1
        self.historyHeader.transform = .identity
      }
    }
  }

  fileprivate func commitSearch(_ nextInput: JHBrowseSearchInput, seek: String? = nil) {
    guard let browse else { return }
    titleBarView?.searchTextField.resignFirstResponder()
    completionRequest?.cancel()
    input = nextInput
    editingSearch = false
    hasCommittedResults = true
    pending = false
    sectionOptions = seek.map { ["seek": $0] } ?? [:]
    renderedPacket = [:]
    navigationItem.title = nextInput.query?.isEmpty == false ? nextInput.query : browse.label("search")
    navigationItem.subtitle = nil
    UIView.performWithoutAnimation {
      if let navBar = navigationController?.navigationBar {
        for edge in navBar.interactions.compactMap({ $0 as? UIScrollEdgeElementContainerInteraction }) {
          navBar.removeInteraction(edge)
        }
        installSoftHeader(on: navBar)
      }
      browse.refreshRail(for: self)
      gallery.isHidden = false
      gallery.alpha = 0
    }
    updateFilterBarButton(animatedSearchMorph: true)
    let animate = !UIAccessibility.isReduceMotionEnabled
    UIView.animate(
      withDuration: animate ? 0.24 : 0,
      delay: 0,
      options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]
    ) {
      self.gallery.alpha = 1
      self.historyHeader.alpha = 0
      self.historyHeader.transform = CGAffineTransform(translationX: 0, y: 8)
    } completion: { [weak self] _ in
      guard let self else { return }
      if !self.editingSearch {
        self.historyHeader.isHidden = true
        self.historyHeader.alpha = 1
        self.historyHeader.transform = .identity
      }
    }
    load(.start)
    browse.clearSecondaryForSearch()
    browse.prefetchSearchHistory(delay: 0.25)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    if isSearchEditor, animated, !morphPrepared, !UIAccessibility.isReduceMotionEnabled,
       let coordinator = transitionCoordinator {
      titleBarView?.prepareMorph(fromEditor: true, toEditor: true)
      coordinator.animate(alongsideTransition: { [weak self] _ in
        self?.titleBarView?.commitMorph()
      }, completion: { [weak self] _ in
        self?.titleBarView?.resetMorph()
      })
    }
  }

  fileprivate func prepareSearchBoxMorph(fromEditor: Bool) {
    loadViewIfNeeded()
    updateFilterBarButton()
    morphPrepared = true
    titleBarView?.prepareMorph(fromEditor: fromEditor, toEditor: isSearchEditor)
  }

  fileprivate func commitSearchBoxMorph() {
    titleBarView?.commitMorph()
  }

  fileprivate func resetSearchBoxMorph() {
    morphPrepared = false
    titleBarView?.resetMorph()
  }

  private func selectRankPeriod(_ choice: String) {
    guard choice != rankType else { return }
    if pending {
      rankBar?.setSelected(rankType)
      return
    }
    rankType = choice
    sectionOptions = [:]
    rankBar?.setSelected(choice)
    load(.start)
  }

  fileprivate func applySimpleDashboardMode(_ enabled: Bool) {
    guard home, let browse, isViewLoaded else { return }
    if enabled {
      shelves = nil
      gallery.installListHeader(nil, height: 0)
    } else if shelves == nil {
      let shelves = JHBrowseHomeShelves(browse: browse, listId: id)
      self.shelves = shelves
      gallery.installListHeader(shelves, height: JHBrowseHomeShelves.height)
      shelves.reload()
    }
  }

  fileprivate func applyTheme() {
    guard let browse, isViewLoaded else { return }
    view.backgroundColor = browse.background
    historyHeader.backgroundColor = browse.background
    if isSearchEditor {
      updateHistoryTableHeader()
      historyHeader.reloadData()
    }
    shelves?.applyTheme()
    let foreground = jhDetailColor(browse.palette["foreground"]) ?? .label
    rankTitleBarView?.titleLabel.textColor = foreground
    updateFilterBarButton()
    if !renderedPacket.isEmpty { draw(renderedPacket) }
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
  }

  private func layoutHistoryHeader() {
    guard searchEditorConfigured else { return }
    let insets = browse?.contentInsets(in: view) ?? view.safeAreaInsets
    let top = insets.top
    let targetSize = view.bounds.size
    let targetCenter = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
    if historyHeader.bounds.size != targetSize {
      historyHeader.bounds = CGRect(origin: .zero, size: targetSize)
    }
    if historyHeader.center != targetCenter {
      historyHeader.center = targetCenter
    }
    let keyboardOverlap = max(0, view.bounds.height - view.keyboardLayoutGuide.layoutFrame.minY)
    let bottomInset = max(insets.bottom, keyboardOverlap)
    let targetInset = UIEdgeInsets(top: top, left: 0, bottom: bottomInset + 8, right: 0)
    if historyHeader.contentInset != targetInset {
      let wasAtTop = !historyHeaderPositioned || historyHeader.contentOffset.y <= -historyHeader.contentInset.top + 1
      historyHeader.contentInset = targetInset
      historyHeader.verticalScrollIndicatorInsets = UIEdgeInsets(top: top, left: 0, bottom: bottomInset, right: 0)
      if wasAtTop {
        historyHeader.contentOffset.y = -top
      }
      historyHeaderPositioned = true
    }
    let trailing = max(16, insets.right)
    if abs(historyHeader.directionalLayoutMargins.trailing - trailing) > 0.5
      || abs(historyHeader.directionalLayoutMargins.leading - 16) > 0.5 {
      historyHeader.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: trailing)
    }
    updateHistoryTableHeader()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    gallery.frame = view.bounds
    layoutHistoryHeader()
    if !isSearchEditor, !renderedPacket.isEmpty,
       let insets = browse?.contentInsets(in: view), insets != lastDrawnInsets {
      draw(renderedPacket)
    }
  }

  fileprivate func updateHeader(expanded: Bool) {
    updateFilterBarButton()
  }

  private func updateFilterBarButton(animatedSearchMorph: Bool = false) {
    if navigationItem.rightBarButtonItems != nil { navigationItem.rightBarButtonItems = nil }
    if section == .ranklist {
      if let rankTitleBarView, navigationItem.titleView !== rankTitleBarView {
        navigationItem.titleView = rankTitleBarView
      }
      return
    }
    guard hasFilterButton, let browse else {
      titleBarView = nil
      if navigationItem.titleView != nil { navigationItem.titleView = nil }
      return
    }
    let bar: JHListTitleBarView
    if let existing = titleBarView {
      bar = existing
    } else {
      bar = JHListTitleBarView(
        onImageSearch: { [weak self] in self?.openImageSearch() },
        onFilter: { [weak self] in self?.openFilter() },
        onSearchTap: { [weak self] in self?.enterSearchEditing() }
      )
      bar.searchTextField.delegate = self
      bar.searchTextField.addTarget(self, action: #selector(searchFieldEditingChanged(_:)), for: .editingChanged)
      if isSearchEditor && !pendingEditorText.isEmpty {
        bar.searchTextField.text = pendingEditorText
      }
      titleBarView = bar
    }
    let active = filterIsActive
    let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
    let accent = jhDetailColor(browse.palette["accent"]) ?? .tintColor
    let foreground = jhDetailColor(browse.palette["foreground"]) ?? .label
    let secondary = jhDetailColor(browse.palette["secondary"]) ?? .secondaryLabel
    bar.titleLabel.text = navigationItem.title ?? title
    bar.titleLabel.textColor = foreground

    var filterConfig = UIButton.Configuration.glass()
    filterConfig.cornerStyle = .capsule
    filterConfig.contentInsets = .zero
    if active {
      filterConfig.image = Self.highlightedFilterImage(color: accent)
    } else {
      filterConfig.image = UIImage(
        systemName: "line.3.horizontal.decrease",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
      )
      filterConfig.baseForegroundColor = foreground
    }
    bar.filterButton.configuration = filterConfig
    bar.filterButton.tintColor = active ? accent : foreground
    bar.filterButton.accessibilityLabel = browse.label("filter")

    let photoImage = UIImage(
      systemName: "photo.fill",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    )
    bar.imageSearchButton.setImage(photoImage, for: .normal)
    bar.imageSearchButton.tintColor = foreground
    bar.imageSearchButton.accessibilityLabel = browse.label("image")

    let applyMode = {
      if self.isSearchResults {
        let queryText = self.currentSearchQuery ?? browse.label("search")
        let countText = (self.renderedPacket["count"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        bar.configureSearchBox(
          mode: .display(query: queryText, count: countText),
          foreground: foreground,
          secondary: secondary,
          accent: accent,
          isDark: isDark
        )
      } else if self.isSearchEditor {
        bar.configureSearchBox(
          mode: .edit(placeholder: browse.label("search")),
          foreground: foreground,
          secondary: secondary,
          accent: accent,
          isDark: isDark
        )
      } else {
        bar.configureSearchBox(
          mode: .hidden,
          foreground: foreground,
          secondary: secondary,
          accent: accent,
          isDark: isDark
        )
      }
    }

    if navigationItem.titleView !== bar {
      bar.setEditorChromeVisible(isSearchEditor)
      applyMode()
      navigationItem.titleView = bar
      return
    }

    if animatedSearchMorph && !UIAccessibility.isReduceMotionEnabled {
      searchMorphGeneration += 1
      let generation = searchMorphGeneration
      isMorphingSearchBar = true
      UIView.performWithoutAnimation {
        applyMode()
        bar.layoutIfNeeded()
      }
      UIView.animate(
        withDuration: 0.36,
        delay: 0,
        usingSpringWithDamping: 0.86,
        initialSpringVelocity: 0.25,
        options: [.beginFromCurrentState, .allowUserInteraction]
      ) {
        bar.setEditorChromeVisible(self.isSearchEditor)
        bar.layoutIfNeeded()
      } completion: { [weak self] _ in
        guard let self, self.searchMorphGeneration == generation else { return }
        self.isMorphingSearchBar = false
      }
    } else if !isMorphingSearchBar {
      bar.setEditorChromeVisible(isSearchEditor)
      applyMode()
    }
  }

  private static func highlightedFilterImage(color: UIColor) -> UIImage {
    let size = CGSize(width: 34, height: 34)
    let glyph = UIImage(
      systemName: "line.3.horizontal.decrease",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
    )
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

  fileprivate func focusSearch() { titleBarView?.searchTextField.becomeFirstResponder() }
  fileprivate func scrollToTop() { gallery.scrollToTop(animated: true) }
  fileprivate func installSoftHeader(on header: UIView) {
    if isSearchEditor {
      setContentScrollView(historyHeader, for: .top)
      historyHeader.topEdgeEffect.isHidden = false
      jhInstallSoftEdge(on: header, for: historyHeader)
    } else {
      gallery.installSoftEdge(for: header, in: self)
    }
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    let text = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    submitKeyword(text)
    return true
  }

  @objc private func searchFieldEditingChanged(_ textField: UITextField) {
    let text = textField.text ?? ""
    pendingEditorText = text
    searchTextDidChange(text)
  }

  private func submitKeyword(_ text: String) {
    titleBarView?.searchTextField.resignFirstResponder()
    if var draft = filterDraft {
      draft["keyword"] = text
      browse?.submitSearch(.configured(draft), from: self)
    } else {
      browse?.submitSearch(.text(text), from: self)
    }
  }

  private func searchTextDidChange(_ searchText: String) {
    completionRequest?.cancel()
    completionRevision += 1
    let revision = completionRevision
    let hadCompletions = showingCompletions
    completions = []
    if hadCompletions {
      UIView.performWithoutAnimation {
        self.updateHistoryTableHeader()
        self.historyHeader.reloadData()
      }
    }
    guard typing, let browse else { return }
    let work = DispatchWorkItem { [weak self, weak browse] in
      guard self?.completionRevision == revision else { return }
      browse?.request("searchCompletions", ["keyword": searchText]) { [weak self] result in
        guard let self, self.completionRevision == revision, self.editorText == searchText else { return }
        let next = result as? [JHNativeBrowse.Packet] ?? []
        let changed = !Self.sameSearchRows(self.completions, next)
        self.completions = next
        if changed {
          UIView.performWithoutAnimation {
            self.updateHistoryTableHeader()
            self.historyHeader.reloadData()
          }
        }
      }
    }
    completionRequest = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
  }

  private func showHistory() {
    browse?.request("searchHistory", [:]) { [weak self] result in
      guard let self else { return }
      let next = result as? [JHNativeBrowse.Packet] ?? []
      self.browse?.cachedSearchHistory = next
      let changed = !Self.sameSearchRows(self.history, next)
      self.history = next
      if changed && !self.showingCompletions {
        UIView.performWithoutAnimation {
          self.updateHistoryTableHeader()
          self.historyHeader.reloadData()
        }
      }
    }
  }

  private var showingCompletions: Bool { typing && !completions.isEmpty }
  private var searchRows: [JHNativeBrowse.Packet] { showingCompletions ? completions : history }

  func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
    nil
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { searchRows.count }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "suggestion", for: indexPath) as? JHSearchHistoryCell
      ?? JHSearchHistoryCell(style: .default, reuseIdentifier: "suggestion")
    let row = searchRows[indexPath.row]
    let foreground = jhDetailColor(browse?.palette["foreground"]) ?? .label
    let secondary = jhDetailColor(browse?.palette["secondary"]) ?? .secondaryLabel
    let accent = jhDetailColor(browse?.palette["accent"]) ?? .tintColor
    let title = row["title"] as? String ?? ""
    let raw = showingCompletions ? (row["raw"] as? String) : nil
    let insets = browse?.contentInsets(in: view) ?? view.safeAreaInsets
    cell.configure(
      symbol: showingCompletions ? "magnifyingglass" : "clock.fill",
      accent: accent,
      text: title,
      raw: raw,
      foreground: foreground,
      secondary: secondary,
      background: browse?.background,
      trailingClearance: insets.right
    )
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    guard let query = searchRows[indexPath.row]["query"] as? String else { return }
    if showingCompletions {
      editorText = query
      searchTextDidChange(query)
      focusSearch()
    } else {
      titleBarView?.searchTextField.resignFirstResponder()
      if filterDraft != nil { submitKeyword(query) }
      else { browse?.submitSearch(.history(query), from: self) }
    }
  }

  private func draw(_ packet: JHNativeBrowse.Packet) {
    guard let browse else { return }
    var parameters = browse.palette
    parameters.merge(packet) { _, new in new }
    let insets = browse.contentInsets(in: view)
    lastDrawnInsets = insets
    parameters["top"] = insets.top
    parameters["right"] = insets.right
    parameters["bottom"] = insets.bottom
    shelves?.setTrailingClearance(insets.right)
    parameters["cardHeight"] = UIConfig.cardHeight
    parameters["coverWidth"] = UIConfig.coverWidth
    parameters["titleSize"] = 15
    parameters["bodySize"] = 12
    parameters["tagSize"] = 12
    parameters["categorySize"] = 13
    parameters["emptyLabel"] = packet["emptyLabel"] as? String ?? browse.label("noData")
    parameters["retryLabel"] = browse.label("retry")
    updateFilterBarButton()
    gallery.display(parameters)
  }

  private enum UIConfig {
    static let cardHeight = 170
    static let coverWidth = 110
  }

  fileprivate func sectionActions() -> [JHNativeBrowse.Packet] {
    guard let browse else { return [] }
    func item(_ id: String, _ symbol: String, _ label: String) -> JHNativeBrowse.Packet {
      ["id": id, "symbol": symbol, "label": browse.label(label)]
    }
    func option(_ id: String, title: String, selected: Bool) -> JHNativeBrowse.Packet {
      ["id": id, "title": title, "selected": selected]
    }
    if home { return [] }
    switch section {
    case .ranklist:
      return [item("rankJump", "location.fill", "jump")]
    case .favorite:
      let order = renderedPacket["favoriteOrder"] as? String
      var sort = item("favoriteSort", "arrow.up.arrow.down", "orderBy")
      sort["menu"] = ["favoritedTime", "publishedTime"].map {
        option($0, title: browse.label($0), selected: order == $0)
      }
      return [sort, item("favoriteJump", "calendar.badge.clock", "jump")]
    case .watched:
      return [item("watchedJump", "calendar.badge.clock", "jump")]
    case .history:
      return [item("historyJump", "location.fill", "jump"), item("historyClear", "trash.fill", "delete")]
    case .popular: return []
    default:
      if isSearchEditor {
        return []
      }
      return [item("searchJump", "calendar.badge.clock", "jump")]
    }
  }

  fileprivate func tapSectionAction(_ action: String) {
    guard !pending, let browse, viewIfLoaded?.window != nil, presentedViewController == nil else { return }
    let parts = action.components(separatedBy: ":menu:")
    let choice = parts.count == 2 ? parts[1] : ""
    switch parts[0] {
    case "rankSort":
      guard ["allTime", "year", "month", "day"].contains(choice), choice != rankType else { return }
      rankType = choice
      sectionOptions = [:]
      updateRankTitle()
      browse.refreshRail(for: self)
      load(.start)
    case "rankJump":
      guard let pages = renderedPacket["rankPageCount"] as? Int, pages > 0 else { return }
      let page = (renderedPacket["rankPage"] as? Int ?? 0) + 1
      showPageJump(currentPage: page, pageCount: pages) { [weak self] selected in
        self?.reloadSection(with: ["rankPage": selected - 1])
      }
    case "favoriteSort":
      guard renderedPacket["favoriteOrder"] as? String != choice else { return }
      reloadSection(with: ["favoriteOrder": choice])
    case "filter":
      openFilter()
    case "attachment":
      openImageSearch()
    case "favoriteJump", "watchedJump", "searchJump":
      guard renderedPacket["emptyLabel"] == nil else { return }
      showDatePicker()
    case "historyJump":
      guard let pages = renderedPacket["historyPageCount"] as? Int, pages > 0 else { return }
      let page = (renderedPacket["historyPage"] as? Int ?? 0) + 1
      showPageJump(currentPage: page, pageCount: pages) { [weak self] selected in
        self?.reloadSection(with: ["historyPage": selected - 1])
      }
    case "historyClear":
      let alert = UIAlertController(title: "\(browse.label("delete"))?", message: nil, preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
      alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .destructive) { [weak self, weak browse] _ in
        guard let self, let browse else { return }
        browse.request("clearHistory", ["id": self.id]) { [weak self] result in
          guard let self, let packet = result as? JHNativeBrowse.Packet else { return }
          self.renderedPacket = packet
          self.draw(packet)
          self.browse?.refreshRail(for: self)
        }
      })
      jhPresentAlert(alert)
    default: break
    }
  }

  private func openImageSearch() {
    guard !pending, presentedViewController == nil, let browse else { return }
    browse.request("imageSearch", [:]) { [weak self, weak browse] result in
      guard let self, let browse else { return }
      if let url = result as? String {
        if self.isSearchEditor { browse.submitSearch(.image(url), from: self) }
        else { browse.showSearchResults(.image(url)) }
      } else if result is FlutterError {
        self.showTextMessage(browse.label("fileSearchFailed"))
      }
    }
  }

  private func openFilter() {
    guard !pending, presentedViewController == nil, let browse else { return }
    browse.request("filterForm", ["id": id]) { [weak self, weak browse] response in
      guard let self, let browse, let packet = response as? JHNativeBrowse.Packet,
            self.viewIfLoaded?.window != nil else { return }
      var form = packet
      if self.isSearchEditor {
        var config = self.filterDraft ?? packet["config"] as? JHNativeBrowse.Packet ?? [:]
        config["keyword"] = self.editorText
        form["config"] = config
      }
      browse.presentForm(form) { [weak self, weak browse] _, draft, done in
        if let self {
          let defaults = packet["defaults"] as? JHNativeBrowse.Packet ?? [:]
          self.draftHasFilters = draft.contains { key, value in
            if key == "keyword" { return false }
            if key == "tags" { return (value as? [Any])?.isEmpty == false }
            return (value as? NSObject)?.isEqual(defaults[key] ?? NSNull()) == false
          }
          self.updateFilterBarButton()
          browse?.refreshRail(for: self)
          if self.isSearchEditor {
            self.filterDraft = draft
            self.editorText = draft["keyword"] as? String ?? ""
          } else {
            self.reloadSection(with: ["config": draft])
          }
        }
        done(nil)
      }
    }
  }

  private func showTextMessage(_ message: String) {
    let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: browse?.label("confirm"), style: .default))
    jhPresentAlert(alert)
  }

  private func updateRankTitle() {
    guard let browse else { return }
    navigationItem.title = "\(browse.label(rankType)) \(browse.label("ranklist"))"
  }

  private func reloadSection(with options: JHNativeBrowse.Packet) {
    guard !pending else { return }
    sectionOptions = options
    gallery.scrollToTop(animated: false)
    load(.refresh)
  }

  private func showTextPrompt(
    title: String, message: String? = nil, text: String, keyboard: UIKeyboardType = .default,
    commit: @escaping (String) -> Void
  ) {
    guard let browse else { return }
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addTextField {
      $0.text = text
      $0.keyboardType = keyboard
      $0.clearButtonMode = .whileEditing
    }
    alert.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
    alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .default) { [weak alert] _ in
      guard let input = alert?.textFields?.first?.text else { return }
      commit(input.trimmingCharacters(in: .whitespacesAndNewlines))
    })
    jhPresentAlert(alert)
  }

  private func showPageJump(currentPage: Int, pageCount: Int, commit: @escaping (Int) -> Void) {
    guard let browse else { return }
    let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
    let accent = jhDetailColor(browse.palette["accent"]) ?? .tintColor
    let foreground = jhDetailColor(browse.palette["foreground"]) ?? (isDark ? .white : .label)
    let secondary = jhDetailColor(browse.palette["secondary"]) ?? .secondaryLabel
    let controller = JHPageJumpController(
      currentPage: currentPage,
      pageCount: pageCount,
      isDark: isDark,
      accent: accent,
      foreground: foreground,
      secondary: secondary,
      submit: commit
    )
    browse.presentUnifiedSheet(
      from: self,
      content: controller,
      title: browse.label("jump"),
      leadingButtons: [JHSheetHeaderButton(title: browse.cancelLabel) { [weak controller] in controller?.cancel() }],
      trailingButtons: [JHSheetHeaderButton(title: browse.label("confirm"), prominent: true) { [weak controller] in controller?.commit() }],
      compactHeight: JHSheetContainerController.headerHeight + JHPageJumpController.contentHeight,
      wideSize: CGSize(width: 310, height: JHSheetContainerController.headerHeight + JHPageJumpController.contentHeight),
      expandable: false
    )
  }

  private func showDatePicker() {
    guard let browse else { return }
    let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
    let accent = jhDetailColor(browse.palette["accent"]) ?? .tintColor
    let sheetBg = isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
    let page = UIViewController()
    page.overrideUserInterfaceStyle = isDark ? .dark : .light
    page.view.backgroundColor = sheetBg
    let picker = UIDatePicker()
    picker.datePickerMode = .date
    picker.preferredDatePickerStyle = .inline
    picker.locale = Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
    picker.tintColor = accent
    picker.overrideUserInterfaceStyle = isDark ? .dark : .light
    picker.minimumDate = Calendar.current.date(from: DateComponents(year: 2007))
    picker.maximumDate = Date()
    picker.translatesAutoresizingMaskIntoConstraints = false
    page.view.addSubview(picker)
    NSLayoutConstraint.activate([
      picker.topAnchor.constraint(equalTo: page.view.topAnchor, constant: 4),
      picker.centerXAnchor.constraint(equalTo: page.view.centerXAnchor),
      picker.widthAnchor.constraint(lessThanOrEqualTo: page.view.widthAnchor, constant: -24),
    ])
    browse.presentUnifiedSheet(
      from: self,
      content: page,
      title: browse.label("jump"),
      leadingButtons: [JHSheetHeaderButton(title: browse.cancelLabel) { [weak page] in (page?.parent ?? page)?.dismiss(animated: true) }],
      trailingButtons: [JHSheetHeaderButton(title: browse.label("confirm"), prominent: true) { [weak self, weak page, weak picker] in
        guard let picker else { return }
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let date = format.string(from: picker.date)
        (page?.parent ?? page)?.dismiss(animated: true) {
          guard let self else { return }
          if self.isSearchEditor {
            var draft = self.filterDraft ?? [:]
            draft["keyword"] = self.editorText
            let input: JHBrowseSearchInput = self.filterDraft == nil ? .text(self.editorText) : .configured(draft)
            self.commitSearch(input, seek: date)
          } else {
            self.reloadSection(with: ["seek": date])
          }
        }
      }],
      compactHeight: JHSheetContainerController.headerHeight + 344,
      wideSize: CGSize(width: 360, height: JHSheetContainerController.headerHeight + 348),
      expandable: false
    )
  }

  private func load(_ command: JHBrowseListCommand, completed: FlutterResult? = nil) {
    guard !pending, let browse, let input else { completed?(nil); return }
    gallery.isHidden = false
    historyHeader.isHidden = true
    let starting = command == .start
    if starting {
      renderedPacket = [:]
      gallery.scrollToTop(animated: false)
    }
    pending = true
    failedCommand = nil
    if command == .refresh {
      renderedPacket["refreshing"] = true
    } else {
      renderedPacket["loading"] = "loading"
    }
    draw(renderedPacket)
    var args: JHNativeBrowse.Packet = ["id": id, "command": command.rawValue]
    args.merge(input.request) { _, new in new }
    if section == .ranklist { args["rankType"] = rankType }
    if command != .next { args.merge(sectionOptions) { _, new in new } }
    browse.request("list", args) { [weak self] result in
      defer { completed?(nil) }
      guard let self else { return }
      self.pending = false
      if let packet = result as? JHNativeBrowse.Packet {
        self.renderedPacket = packet
        self.draftHasFilters = nil
        if command != .next { self.sectionOptions = [:] }
        if !self.home && self.section == nil {
          let base = (packet["query"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? self.browse?.label("search") ?? ""
          if let count = packet["count"] as? String, !count.isEmpty {
            self.navigationItem.title = "\(base) · \(count)"
          } else {
            self.navigationItem.title = base
          }
          self.navigationItem.subtitle = nil
        }
      } else {
        self.failedCommand = command
        self.renderedPacket["loading"] = "error"
        self.renderedPacket.removeValue(forKey: "refreshing")
      }
      self.draw(self.renderedPacket)
      self.browse?.refreshRail(for: self)
    }
  }

  private func receive(_ method: String, _ args: Any?, _ result: FlutterResult?) {
    switch method {
    case "loadMore":
      load(failedCommand ?? .next)
    case "scrollPosition":
      guard let values = args as? [NSNumber], values.count == 2 else { return }
      let wasShowing = browse?.shouldShowReturn(for: self) ?? false
      scrollPosition = (CGFloat(truncating: values[0]), values[1].boolValue)
      if wasShowing != (browse?.shouldShowReturn(for: self) ?? false) {
        browse?.refreshRail(for: self)
      }
    case "refresh":
      shelves?.reload()
      load(failedCommand == .start ? .start : .refresh, completed: result)
    case "open":
      guard let item = args as? [Any], let url = item.first as? String else { return }
      let row = (renderedPacket["cards"] as? [JHNativeBrowse.Packet])?.first { $0["id"] as? String == url }
      browse?.showDetail(from: id, url: url,
                         cover: item.last as? FlutterStandardTypedData, title: row?["title"] as? String,
                         source: { [weak self] in self?.gallery.coverView(for: url) })
    case "menu":
      guard section == .history, let browse, presentedViewController == nil,
            let item = args as? [Any], let url = item.first as? String,
            let row = (renderedPacket["cards"] as? [JHNativeBrowse.Packet])?.first(where: { $0["id"] as? String == url }),
            let gid = row["gid"] as? Int else { return }
      let alert = UIAlertController(title: row["title"] as? String, message: nil, preferredStyle: .actionSheet)
      alert.addAction(UIAlertAction(title: browse.label("delete"), style: .destructive) { [weak self, weak browse] _ in
        guard let self, let browse else { return }
        browse.request("deleteHistory", ["id": self.id, "gid": gid]) { [weak self] result in
          guard let self, let packet = result as? JHNativeBrowse.Packet else { return }
          self.renderedPacket = packet
          self.draw(packet)
        }
      })
      alert.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
      if let popover = alert.popoverPresentationController {
        popover.sourceView = view
        popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = []
      }
      jhPresentAlert(alert)
    case "image":
      guard let args, let browse else { result?(nil); return }
      browse.request("image", ["id": id, "source": args], completion: result)
    default:
      result?(nil)
    }
  }
}

@available(iOS 27.1, *)
private final class JHDetailTitleBarView: UIView {
  let titleLabel = UILabel()
  let moreButton: UIButton

  init(menuProvider: @escaping () -> [UIMenuElement]) {
    var config = UIButton.Configuration.glass()
    config.cornerStyle = .capsule
    config.contentInsets = .zero
    config.image = UIImage(
      systemName: "ellipsis",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    )
    moreButton = UIButton(configuration: config)
    moreButton.showsMenuAsPrimaryAction = true
    moreButton.accessibilityIdentifier = "jhentai.detailMore"
    moreButton.translatesAutoresizingMaskIntoConstraints = false
    moreButton.menu = UIMenu(children: [
      UIDeferredMenuElement.uncached { finish in
        finish(menuProvider())
      },
    ])

    super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    backgroundColor = .clear

    titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.accessibilityTraits = .header
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

    addSubview(titleLabel)
    addSubview(moreButton)

    NSLayoutConstraint.activate([
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
      titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -10),
      moreButton.trailingAnchor.constraint(equalTo: trailingAnchor),
      moreButton.centerYAnchor.constraint(equalTo: centerYAnchor),
      moreButton.widthAnchor.constraint(equalToConstant: 44),
      moreButton.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.layoutFittingExpandedSize.width, height: 44)
  }
}

@available(iOS 27.1, *)
private final class JHBrowseDetailPage: UIViewController {
  private weak var browse: JHNativeBrowse?
  private let id = UUID().uuidString
  private let list: String
  fileprivate let url: String
  private var preview: FlutterStandardTypedData?
  private var renderedPacket: JHNativeBrowse.Packet = [:]
  private var titleBarView: JHDetailTitleBarView?
  fileprivate var returnPosition = (pastThreshold: false, towardTop: false)
  fileprivate func scrollToTop() { detail.scrollToTop() }
  private var loading = false
  private var handlingAction = false
  private lazy var detail = JHSoftDetailSurface(
    data: preview.map { ["coverPreview": $0] } ?? [:],
    connection: JHGallerySurfaceConnection { [weak self] method, args, result in
      self?.receive(method, args, result)
    }
  )

  init(browse: JHNativeBrowse, list: String, url: String, cover: FlutterStandardTypedData?) {
    self.browse = browse
    self.list = list
    self.url = url
    self.preview = cover
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }
  deinit { browse?.request("closeDetail", ["id": id]) }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = browse?.background
    view.addSubview(detail)
    if let title = navigationItem.title { renderedPacket["title"] = title }
    updateTitleBar()
    load()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    detail.frame = view.bounds
    draw()
  }

  fileprivate func applyTheme() {
    guard let browse, isViewLoaded else { return }
    view.backgroundColor = browse.background
    updateTitleBar()
    draw()
  }

  private func updateTitleBar() {
    guard let browse else { return }
    let bar: JHDetailTitleBarView
    if let existing = titleBarView {
      bar = existing
    } else {
      bar = JHDetailTitleBarView { [weak self] in
        self?.buildMoreMenuElements() ?? []
      }
      titleBarView = bar
    }
    let foreground = jhDetailColor(browse.palette["foreground"]) ?? .label
    bar.titleLabel.text = navigationItem.title ?? (renderedPacket["title"] as? String)
    bar.titleLabel.textColor = foreground
    bar.moreButton.configuration?.baseForegroundColor = foreground
    bar.moreButton.tintColor = foreground
    bar.moreButton.accessibilityLabel = browse.label("more")
    if navigationItem.titleView !== bar {
      navigationItem.titleView = bar
    }
  }

  private func buildMoreMenuElements() -> [UIMenuElement] {
    menuActions().compactMap { data -> UIAction? in
      guard let key = data["id"] as? String, let label = data["title"] as? String else { return nil }
      var attributes: UIMenuElement.Attributes = []
      if data["destructive"] as? Bool == true { attributes.insert(.destructive) }
      if data["enabled"] as? Bool == false { attributes.insert(.disabled) }
      let image = (data["symbol"] as? String).flatMap { jhFilledSymbol($0) }
      return UIAction(title: label, image: image, attributes: attributes) { [weak self] _ in
        self?.tapDetailMenu(key)
      }
    }
  }

  private func draw() {
    guard let browse else { return }
    var parameters = browse.palette
    parameters.merge(renderedPacket) { _, new in new }
    let insets = browse.contentInsets(in: view)
    parameters["height"] = insets.top
    parameters["bodyRight"] = insets.right
    parameters["bodyBottom"] = insets.bottom
    parameters["localHeader"] = false
    parameters["hideTitleBar"] = true
    parameters["coverWidth"] = 140
    parameters["coverHeight"] = 200
    parameters["commentBackground"] = browse.palette["surface"]
    detail.display(parameters)
  }

  private var compact: Bool {
    guard let size = view.window?.bounds.size else { return true }
    return min(size.width, size.height) < 600
  }

  private func showDetailPacket(_ packet: JHNativeBrowse.Packet) {
    renderedPacket = packet
    navigationItem.title = packet["title"] as? String ?? navigationItem.title
    updateTitleBar()
    draw()
    browse?.refreshRail(for: self)
  }

  private func load(refresh: Bool = false, more: Bool = false) {
    guard !loading, let browse else { return }
    loading = true
    if !more {
      renderedPacket.removeValue(forKey: "error")
      renderedPacket["loading"] = true
    } else {
      renderedPacket.removeValue(forKey: "thumbnailError")
      renderedPacket["thumbnailLoading"] = true
    }
    draw()
    browse.request("detail", ["id": id, "list": list, "url": url, "refresh": refresh, "more": more, "compact": compact]) { [weak self] result in
      guard let self else { return }
      self.loading = false
      if let packet = result as? JHNativeBrowse.Packet {
        self.showDetailPacket(packet)
        return
      } else {
        self.renderedPacket["loading"] = false
        self.renderedPacket["thumbnailLoading"] = false
        self.renderedPacket[more ? "thumbnailError" : "error"] = browse.label("retry")
      }
      self.draw()
    }
  }

  private var options: JHNativeBrowse.Packet { renderedPacket["actionOptions"] as? JHNativeBrowse.Packet ?? [:] }

  fileprivate func menuActions() -> [JHNativeBrowse.Packet] {
    guard let browse else { return [] }
    func item(_ id: String, _ symbol: String, _ title: String, destructive: Bool = false) -> JHNativeBrowse.Packet {
      ["id": id, "symbol": symbol, "title": browse.label(title), "destructive": destructive]
    }
    var actions = [item("refresh", "arrow.clockwise", "refresh"), item("share", "square.and.arrow.up.fill", "share")]
    if options["thumbnailPages"] as? Int != nil { actions.append(item("jump", "paperplane.fill", "jump")) }
    if options["canTag"] as? Bool == true { actions.append(item("tag", "bookmark.fill", "addTag")) }
    if options["canDelete"] as? Bool == true { actions.append(item("delete", "trash.fill", "delete", destructive: true)) }
    if options["hasHistory"] as? Bool == true { actions.append(item("history", "clock.arrow.circlepath", "history")) }
    if options["hasDetails"] as? Bool == true {
      actions.append(item("block", "nosign", "blockThisGallery", destructive: true))
      actions.append(item("reset", "arrow.counterclockwise", "resetReadProgress", destructive: true))
    }
    return actions
  }

  fileprivate func tapDetailMenu(_ action: String) {
    guard let browse, !handlingAction, presentedViewController == nil else { return }
    switch action {
    case "refresh": refreshDetail()
    case "share": shareDetail()
    case "tag":
      guard options["loggedIn"] as? Bool == true else { showMessage(browse.label("loginRequired")); return }
      let alert = UIAlertController(title: browse.label("addTag"), message: nil, preferredStyle: .alert)
      alert.addTextField()
      alert.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
      alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .default) { [weak self, weak alert] _ in
        guard let text = alert?.textFields?.first?.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        self?.auxiliary("tag", ["text": text])
      })
      jhPresentAlert(alert)
    case "delete", "block", "reset":
      let key = action == "delete" ? "delete" : action == "block" ? "blockThisGallery" : "resetReadProgress"
      let message = action == "delete" && options["isUpdatingDependent"] as? Bool == true ? browse.label("deleteUpdatingDependentHint") : nil
      let alert = UIAlertController(title: browse.label(key), message: message, preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
      alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .destructive) { [weak self] _ in
        self?.auxiliary(action, ["confirmed": true])
      })
      jhPresentAlert(alert)
    case "history", "torrent", "hh":
      openAuxiliaryList(action)
    case "jump":
      guard let pageCount = options["thumbnailPages"] as? Int, pageCount > 0 else { return }
      let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
      let accent = jhDetailColor(browse.palette["accent"]) ?? .tintColor
      let foreground = jhDetailColor(browse.palette["foreground"]) ?? (isDark ? .white : .label)
      let secondary = jhDetailColor(browse.palette["secondary"]) ?? .secondaryLabel
      let controller = JHPageJumpController(
        currentPage: 1,
        pageCount: pageCount,
        isDark: isDark,
        accent: accent,
        foreground: foreground,
        secondary: secondary
      ) { [weak self] page in
        self?.openAuxiliaryList("jump", ["page": page - 1])
      }
      browse.presentUnifiedSheet(
        from: self,
        content: controller,
        title: browse.label("jump"),
        leadingButtons: [JHSheetHeaderButton(title: browse.cancelLabel) { [weak controller] in controller?.cancel() }],
        trailingButtons: [JHSheetHeaderButton(title: browse.label("confirm"), prominent: true) { [weak controller] in controller?.commit() }],
        compactHeight: JHSheetContainerController.headerHeight + JHPageJumpController.contentHeight,
        wideSize: CGSize(width: 310, height: JHSheetContainerController.headerHeight + JHPageJumpController.contentHeight),
        expandable: false
      )
    default: break
    }
  }

  private func auxiliary(_ action: String, _ arguments: JHNativeBrowse.Packet = [:], completed: FlutterResult? = nil) {
    guard let browse, !handlingAction else { return }
    handlingAction = true
    var packet: JHNativeBrowse.Packet = ["id": id, "action": action, "compact": compact]
    packet.merge(arguments) { _, value in value }
    browse.request("detailAuxiliary", packet) { [weak self] reply in
      guard let self else { return }
      self.handlingAction = false
      if let detail = (reply as? JHNativeBrowse.Packet)?["detail"] as? JHNativeBrowse.Packet {
        self.showDetailPacket(detail)
      }
      if let completed { completed(reply); return }
      if let message = (reply as? JHNativeBrowse.Packet)?["error"] as? String ??
          (reply as? JHNativeBrowse.Packet)?["message"] as? String {
        self.showMessage(message)
      } else if reply is FlutterError {
        self.showMessage(browse.label("retry"))
      }
    }
  }

  private func openAuxiliaryList(_ action: String, _ arguments: JHNativeBrowse.Packet = [:]) {
    guard let browse else { return }
    auxiliary(action, arguments) { [weak self, weak browse] reply in
      guard let self, let browse, self.viewIfLoaded?.window != nil else { return }
      guard let rows = reply as? [JHNativeBrowse.Packet] else {
        self.showMessage((reply as? JHNativeBrowse.Packet)?["error"] as? String ?? browse.label("retry"))
        return
      }
      guard !rows.isEmpty else { self.showMessage(browse.label("noData")); return }
      let title = action == "hh" ? "H@H" : browse.label(action)
      let table = JHBrowseActionList(title: title, rows: rows)
      if action == "jump" {
        table.loadImage = { [weak self, weak browse] item, done in
          guard let self, let browse, let url = item["url"] as? String else { done(nil); return }
          browse.request("detailAuxiliary", ["id": self.id, "action": "jumpImage", "url": url]) { result in
            guard let bytes = (result as? FlutterStandardTypedData)?.data, let image = UIImage(data: bytes) else { done(nil); return }
            if let rect = item["crop"] as? [CGFloat], rect.count == 3,
               let cropped = image.cgImage?.cropping(to: CGRect(x: rect[0], y: 0, width: rect[1], height: rect[2])) {
              done(UIImage(cgImage: cropped))
            } else { done(image) }
          }
        }
      }
      table.select = { [weak self, weak browse, weak table] item, source in
        guard let self, let browse else { return }
        switch action {
        case "jump":
          if let index = item["index"] as? Int { self.openReader(index: index) }
        case "history":
          if let url = item["url"] as? String {
            browse.showDetail(from: self.list, url: url, cover: nil, title: item["title"] as? String)
          }
        case "torrent":
          let links = ["url", "magnet"].compactMap { (item[$0] as? String).flatMap(URL.init(string:)) }
          if !links.isEmpty {
            let share = UIActivityViewController(activityItems: links, applicationActivities: nil)
            share.popoverPresentationController?.sourceView = source
            share.popoverPresentationController?.sourceRect = source.bounds
            table?.present(share, animated: true)
          }
        case "hh":
          guard let resolution = item["id"] as? String else { return }
          let confirm = UIAlertController(title: item["title"] as? String, message: item["detail"] as? String, preferredStyle: .alert)
          confirm.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
          confirm.addAction(UIAlertAction(title: browse.label("download"), style: .default) { [weak self, weak table] _ in
            self?.auxiliary("sendHH", ["resolution": resolution]) { response in
              let packet = response as? JHNativeBrowse.Packet
              let message = packet?["message"] as? String ?? packet?["error"] as? String ?? browse.label("retry")
              let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
              alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .default))
              table?.jhPresentAlert(alert)
            }
          })
          table?.jhPresentAlert(confirm)
        default: break
        }
      }
      browse.pushPage(table)
    }
  }

  fileprivate func refreshDetail() { load(refresh: true) }
  fileprivate func installSoftHeader(on header: UIView) { detail.installSoftHeader(on: header) }

  fileprivate func shareDetail() {
    guard let link = URL(string: url) else { return }
    let activity = UIActivityViewController(activityItems: [link], applicationActivities: nil)
    activity.popoverPresentationController?.sourceView = view
    activity.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 0, width: 1, height: 1)
    present(activity, animated: true)
  }

  private func openReader(index: Int? = nil, prepared: Bool = false) {
    browse?.read(id: id, index: index, prepared: prepared, compact: compact) { [weak self] result in
      if let packet = result as? JHNativeBrowse.Packet {
        self?.showDetailPacket(packet)
      }
    }
  }

  private func perform(_ action: String, arguments: JHNativeBrowse.Packet = [:]) {
    guard !handlingAction, let browse else { return }
    handlingAction = true
    var args: JHNativeBrowse.Packet = ["id": id, "action": action, "compact": compact]
    args.merge(arguments) { _, new in new }
    browse.request("detailAction", args) { [weak self] result in
      guard let self else { return }
      self.handlingAction = false
      guard let response = result as? JHNativeBrowse.Packet else {
        self.showMessage(browse.label("retry"))
        return
      }
      if let packet = response["detail"] as? JHNativeBrowse.Packet {
        self.showDetailPacket(packet)
      }
      if let error = response["error"] as? String {
        self.showMessage(error)
      } else if response["openReader"] as? Bool == true {
        self.openReader(prepared: true)
      }
    }
  }

  private func showMessage(_ text: String) {
    guard let browse, presentedViewController == nil, view.window != nil else { return }
    let alert = UIAlertController(title: text, message: nil, preferredStyle: .alert)
    styleDetailModal(alert, browse: browse)
    alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .cancel))
    jhPresentAlert(alert)
  }

  private func styleDetailModal(_ controller: UIViewController, browse: JHNativeBrowse) {
    let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
    controller.overrideUserInterfaceStyle = isDark ? .dark : .light
    controller.view.tintColor = jhDetailColor(browse.palette["accent"])
  }

  private func showChoices(
    title: String, choices: [String], selected: Int = 0,
    note: String? = nil, toggle: (String, Bool)? = nil, remove: (() -> Void)? = nil,
    submit: @escaping (Int, String, Bool) -> Void
  ) {
    guard let browse, !choices.isEmpty, presentedViewController == nil, view.window != nil else { return }
    let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
    let controller = JHDetailChoiceController(
      title: title, choices: choices, selected: selected, note: note,
      noteLabel: browse.label("favoriteNote"), toggle: toggle,
      cancelLabel: browse.label("cancel"), submitLabel: browse.label("submit"),
      removeLabel: browse.label("removeFavorite"), isDark: isDark,
      accent: jhDetailColor(browse.palette["accent"]) ?? .tintColor,
      foreground: jhDetailColor(browse.palette["foreground"]) ?? .label,
      secondary: jhDetailColor(browse.palette["secondary"]) ?? .secondaryLabel,
      remove: remove, submit: submit
    )
    let estimatedContent: CGFloat = 20 + CGFloat(choices.count) * 38 + (note != nil ? 54 : 0) + (toggle != nil ? 54 : 0)
    let totalHeight = JHSheetContainerController.headerHeight + estimatedContent
    var leading = [JHSheetHeaderButton(title: browse.label("cancel")) { [weak controller] in controller?.cancel() }]
    if remove != nil {
      leading.append(JHSheetHeaderButton(title: browse.label("removeFavorite"), destructive: true) { [weak controller] in controller?.triggerRemove() })
    }
    browse.presentUnifiedSheet(
      from: self,
      content: controller,
      title: title,
      leadingButtons: leading,
      trailingButtons: [JHSheetHeaderButton(title: browse.label("submit"), prominent: true) { [weak controller] in controller?.commit() }],
      compactHeight: totalHeight,
      wideSize: CGSize(width: 350, height: min(440, max(200, totalHeight))),
      expandable: true
    )
  }

  private func chooseDownload(_ options: JHNativeBrowse.Packet) {
    guard let browse else { return }
    if options["downloadStatus"] is String {
      perform("download")
      return
    }
    let groups = options["downloadGroups"] as? [String] ?? []
    let toggle = options["loggedIn"] as? Bool == true
      ? (browse.label("originalImages"), options["originalImages"] as? Bool == true) : nil
    showChoices(title: browse.label("chooseGroup"), choices: groups, toggle: toggle) { [weak self] index, _, original in
      self?.perform("download", arguments: ["group": groups[index], "originalImages": original])
    }
  }

  private func chooseFavorite(_ options: JHNativeBrowse.Packet, useDefault: Bool) {
    guard let browse else { return }
    guard options["loggedIn"] as? Bool == true else { showMessage(browse.label("loginRequired")); return }
    if useDefault && options["usesDefaultFavorite"] as? Bool == true {
      perform("favorite", arguments: ["useDefault": true])
      return
    }
    let current = options["favoriteIndex"] as? Int
    let groups = options["favoriteNames"] as? [String] ?? []
    guard !groups.isEmpty else { return }
    let toggle = options["canRememberFavorite"] as? Bool == true ? (browse.label("rememberFavorite"), false) : nil
    let showForm: (String) -> Void = { [weak self] note in
      guard let self, let browse = self.browse, self.presentedViewController == nil, self.view.window != nil else { return }
      let isDark = browse.palette["dark"] as? Bool ?? (self.traitCollection.userInterfaceStyle == .dark)
      let remove: (() -> Void)? = current.map { index in
        { [weak self] in self?.perform("favorite", arguments: ["favoriteIndex": index, "remove": true]) }
      }
      let controller = JHDetailFavoriteController(
        title: browse.label("chooseFavorite"),
        choices: groups,
        selected: current ?? 0,
        note: note,
        noteLabel: browse.label("favoriteNote"),
        toggle: toggle,
        cancelLabel: browse.label("cancel"),
        submitLabel: browse.label("submit"),
        removeLabel: browse.label("removeFavorite"),
        isDark: isDark,
        accent: jhDetailColor(browse.palette["accent"]) ?? .tintColor,
        foreground: jhDetailColor(browse.palette["foreground"]) ?? .label,
        secondary: jhDetailColor(browse.palette["secondary"]) ?? .secondaryLabel,
        remove: remove
      ) { [weak self] index, note, remember in
        self?.perform("favorite", arguments: ["favoriteIndex": index, "note": note, "remember": remember])
      }
      let gridRows = (groups.count + 1) / 2
      let contentHeight: CGFloat = 18 + CGFloat(gridRows) * 34 + CGFloat(max(0, gridRows - 1)) * 6 + 10 + 36 + (toggle != nil ? 48 : 0) + (remove != nil ? 44 : 0)
      let totalHeight = JHSheetContainerController.headerHeight + contentHeight
      browse.presentUnifiedSheet(
        from: self,
        content: controller,
        title: browse.label("chooseFavorite"),
        leadingButtons: [JHSheetHeaderButton(title: browse.label("cancel")) { [weak controller] in controller?.cancel() }],
        trailingButtons: [JHSheetHeaderButton(title: browse.label("submit"), prominent: true) { [weak controller] in controller?.commit() }],
        compactHeight: totalHeight,
        wideSize: CGSize(width: 370, height: min(440, max(260, totalHeight))),
        expandable: true
      )
    }
    if current == nil {
      showForm("")
    } else {
      handlingAction = true
      browse.request("detailFavoriteNote", ["id": id]) { [weak self] result in
        guard let self else { return }
        self.handlingAction = false
        if let note = result as? String {
          showForm(note)
        } else {
          self.showMessage(browse.label("retry"))
        }
      }
    }
  }

  private func chooseRating(_ options: JHNativeBrowse.Packet) {
    guard let browse, presentedViewController == nil, view.window != nil else { return }
    guard options["loggedIn"] as? Bool == true else { showMessage(browse.label("loginRequired")); return }
    let current = renderedPacket["rating"] as? Double ?? 0
    let initial = min(5.0, max(0.5, (current * 2).rounded() / 2))
    let isDark = browse.palette["dark"] as? Bool ?? (traitCollection.userInterfaceStyle == .dark)
    let controller = JHDetailRatingController(
      title: browse.label("rating"),
      initialRating: initial,
      cancelLabel: browse.label("cancel"),
      submitLabel: browse.label("submit"),
      isDark: isDark,
      accent: jhDetailColor(browse.palette["accent"]) ?? .tintColor,
      foreground: jhDetailColor(browse.palette["foreground"]) ?? .label,
      secondary: jhDetailColor(browse.palette["secondary"]) ?? .secondaryLabel
    ) { [weak self] rating in
      self?.perform("rating", arguments: ["rating": rating])
    }
    let totalHeight = JHSheetContainerController.headerHeight + JHDetailRatingController.contentHeight
    browse.presentUnifiedSheet(
      from: self,
      content: controller,
      title: browse.label("rating"),
      leadingButtons: [JHSheetHeaderButton(title: browse.label("cancel")) { [weak controller] in controller?.cancel() }],
      trailingButtons: [JHSheetHeaderButton(title: browse.label("submit"), prominent: true) { [weak controller] in controller?.commit() }],
      compactHeight: totalHeight,
      wideSize: CGSize(width: 300, height: totalHeight),
      expandable: false
    )
  }

  private func useArchive(_ options: JHNativeBrowse.Packet) {
    guard let browse else { return }
    guard options["archiveStatus"] as? String == "needReUnlock" else { perform("archive"); return }
    let alert = UIAlertController(title: browse.label("reUnlock"), message: nil, preferredStyle: .alert)
    styleDetailModal(alert, browse: browse)
    alert.addAction(UIAlertAction(title: browse.label("cancel"), style: .cancel))
    alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .default) { [weak self] _ in
      self?.perform("archive", arguments: ["confirmed": true])
    })
    jhPresentAlert(alert)
  }

  private func receive(_ method: String, _ args: Any?, _ result: FlutterResult?) {
    if method == "returnPosition", let values = args as? [Bool], values.count == 2 {
      browse?.detailReturnPositionChanged(self, pastThreshold: values[0], towardTop: values[1])
      return
    }
    guard let args = args as? String, let browse else { result?(nil); return }
    if method == "image" {
      browse.request("image", ["id": id, "source": args], completion: result)
      return
    }
    guard method == "action", !handlingAction, presentedViewController == nil else { return }
    if let searches = renderedPacket["searches"] as? [String: String], let keyword = searches[args] {
      browse.showSearchResults(.tag(keyword))
      return
    }

    let options = renderedPacket["actionOptions"] as? JHNativeBrowse.Packet ?? [:]
    switch args {
    case "refresh":
      load(refresh: true)
    case "nextThumbnails":
      load(more: true)
    case "read":
      openReader()
    case "download":
      chooseDownload(options)
    case "favorite", "hold:favorite":
      chooseFavorite(options, useDefault: args == "favorite")
    case "rating":
      chooseRating(options)
    case "archive":
      useArchive(options)
    case "hh", "torrent":
      openAuxiliaryList(args)
    case "comments":
      let comments = renderedPacket["comments"] as? [JHNativeBrowse.Packet] ?? []
      let page = JHBrowseCommentPreview(browse: browse, comments: comments, loggedIn: options["loggedIn"] as? Bool == true)
      page.action = { [weak self, weak page] action, packet, done in
        self?.auxiliary(action, packet) { result in
          let reply = result as? JHNativeBrowse.Packet
          if let url = reply?["galleryUrl"] as? String, let self, let page,
             page.viewIfLoaded?.window != nil {
            browse.showDetail(from: self.list, url: url, cover: nil, title: nil)
          }
          if let detail = reply?["detail"] as? JHNativeBrowse.Packet,
             let comments = detail["comments"] as? [JHNativeBrowse.Packet] { page?.display(comments) }
          done(reply?["error"] as? String ?? (result is FlutterError ? browse.label("retry") : nil))
        }
      }
      browse.pushPage(page)
    case "newVersion":
      if let url = renderedPacket["newVersionUrl"] as? String {
        browse.showDetail(from: list, url: url, cover: nil, title: nil)
      }
    case let action where action.hasPrefix("thumb:"):
      if let index = Int(action.dropFirst("thumb:".count)) {
        openReader(index: index)
      }
    default:
      break
    }
  }
}

private final class JHDetailChoiceController: UITableViewController {
  private let choices: [String]
  private var selected: Int
  private let toggle: (String, Bool)?
  private let noteField: UITextField?
  private let toggleControl = UISwitch()
  private let isDark: Bool
  private let accent: UIColor
  private let foreground: UIColor
  private let secondary: UIColor
  private let removeAction: (() -> Void)?
  private let submit: (Int, String, Bool) -> Void

  init(
    title: String, choices: [String], selected: Int, note: String?, noteLabel: String,
    toggle: (String, Bool)?, cancelLabel: String, submitLabel: String,
    removeLabel: String, isDark: Bool, accent: UIColor, foreground: UIColor, secondary: UIColor,
    remove: (() -> Void)?, submit: @escaping (Int, String, Bool) -> Void
  ) {
    self.choices = choices
    self.selected = min(max(selected, 0), choices.count - 1)
    self.toggle = toggle
    self.isDark = isDark
    self.accent = accent
    self.foreground = foreground
    self.secondary = secondary
    self.removeAction = remove
    self.submit = submit
    noteField = note.map { value in
      let field = UITextField()
      field.text = value
      field.font = .systemFont(ofSize: 13.5)
      field.textColor = foreground
      field.tintColor = accent
      field.attributedPlaceholder = NSAttributedString(string: noteLabel, attributes: [.foregroundColor: secondary])
      field.accessibilityLabel = noteLabel
      field.clearButtonMode = .whileEditing
      return field
    }
    super.init(style: .insetGrouped)
    self.title = title
    toggleControl.isOn = toggle?.1 ?? false
    toggleControl.onTintColor = accent
    toggleControl.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)
    if let toggle { toggleControl.accessibilityLabel = toggle.0 }
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    let sheetBg = isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
    view.backgroundColor = sheetBg
    tableView.backgroundColor = sheetBg
    tableView.rowHeight = 38
    tableView.sectionHeaderTopPadding = 0
    tableView.sectionHeaderHeight = 6
    tableView.sectionFooterHeight = 2
    tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 4))
  }

  func cancel() {
    (parent ?? self).dismiss(animated: true)
  }

  func triggerRemove() {
    guard let removeAction else { return }
    (parent ?? self).dismiss(animated: true, completion: removeAction)
  }

  @objc func commit() {
    let index = selected
    let note = noteField?.text ?? ""
    let toggle = toggleControl.isOn
    (parent ?? self).dismiss(animated: true) { [submit] in submit(index, note, toggle) }
  }

  override func numberOfSections(in tableView: UITableView) -> Int {
    1 + (noteField == nil ? 0 : 1) + (toggle == nil ? 0 : 1)
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    section == 0 ? choices.count : 1
  }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    let cardBg = isDark ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1) : .secondarySystemGroupedBackground
    var background = UIBackgroundConfiguration.listGroupedCell()
    background.backgroundColor = cardBg
    cell.backgroundConfiguration = background
    cell.tintColor = accent
    if indexPath.section == 0 {
      var content = cell.defaultContentConfiguration()
      content.text = choices[indexPath.row]
      content.textProperties.font = .systemFont(ofSize: 13.5, weight: indexPath.row == selected ? .semibold : .regular)
      content.textProperties.color = foreground
      cell.contentConfiguration = content
      cell.accessoryType = indexPath.row == selected ? .checkmark : .none
    } else if indexPath.section == 1, let noteField {
      cell.selectionStyle = .none
      noteField.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(noteField)
      NSLayoutConstraint.activate([
        noteField.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
        noteField.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
        noteField.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
        noteField.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
        noteField.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
      ])
    } else if let toggle {
      var content = cell.defaultContentConfiguration()
      content.text = toggle.0
      content.textProperties.font = .systemFont(ofSize: 13.5)
      content.textProperties.color = foreground
      cell.contentConfiguration = content
      cell.accessoryView = toggleControl
      cell.selectionStyle = .none
    }
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    guard indexPath.section == 0 else { return }
    let previous = selected
    selected = indexPath.row
    tableView.deselectRow(at: indexPath, animated: true)
    tableView.reloadRows(at: [IndexPath(row: previous, section: 0), indexPath], with: .none)
  }
}

private final class JHDetailFavoriteController: UIViewController {
  private let choices: [String]
  private var selected: Int
  private let initialNote: String
  private let noteLabel: String
  private let toggle: (String, Bool)?
  private let removeLabel: String
  private let isDark: Bool
  private let accent: UIColor
  private let foreground: UIColor
  private let secondary: UIColor
  private let removeAction: (() -> Void)?
  private let submit: (Int, String, Bool) -> Void

  private let scrollView = UIScrollView()
  private let stack = UIStackView()
  private var groupButtons: [UIButton] = []
  private let noteField = UITextField()
  private let toggleControl = UISwitch()

  init(
    title: String,
    choices: [String],
    selected: Int,
    note: String,
    noteLabel: String,
    toggle: (String, Bool)?,
    cancelLabel: String,
    submitLabel: String,
    removeLabel: String,
    isDark: Bool,
    accent: UIColor,
    foreground: UIColor,
    secondary: UIColor,
    remove: (() -> Void)?,
    submit: @escaping (Int, String, Bool) -> Void
  ) {
    self.choices = choices
    self.selected = min(max(selected, 0), max(0, choices.count - 1))
    self.initialNote = note
    self.noteLabel = noteLabel
    self.toggle = toggle
    self.removeLabel = removeLabel
    self.isDark = isDark
    self.accent = accent
    self.foreground = foreground
    self.secondary = secondary
    self.removeAction = remove
    self.submit = submit
    super.init(nibName: nil, bundle: nil)
    self.title = title
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      title: cancelLabel,
      primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
    )
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      title: submitLabel,
      style: .done,
      target: self,
      action: #selector(commit)
    )
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    let sheetBg = isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
    let cardBg = isDark ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1) : .secondarySystemGroupedBackground
    view.backgroundColor = sheetBg

    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.keyboardDismissMode = .interactive
    scrollView.alwaysBounceVertical = false
    view.addSubview(scrollView)

    stack.axis = .vertical
    stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(stack)

    NSLayoutConstraint.activate([
      scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scrollView.topAnchor.constraint(equalTo: view.topAnchor),
      scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 4),
      stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -12),
    ])

    // Compact 2-column favorite group grid
    let grid = UIStackView()
    grid.axis = .vertical
    grid.spacing = 6
    var index = 0
    while index < choices.count {
      let row = UIStackView()
      row.axis = .horizontal
      row.distribution = .fillEqually
      row.spacing = 6
      for col in 0..<2 {
        let itemIndex = index + col
        if itemIndex < choices.count {
          let button = makeGroupButton(title: choices[itemIndex], index: itemIndex)
          groupButtons.append(button)
          row.addArrangedSubview(button)
        } else {
          row.addArrangedSubview(UIView())
        }
      }
      grid.addArrangedSubview(row)
      index += 2
    }
    stack.addArrangedSubview(grid)
    refreshGroupSelection()

    // Compact note input card
    let noteBox = UIView()
    noteBox.backgroundColor = cardBg
    noteBox.layer.cornerRadius = 10
    noteBox.translatesAutoresizingMaskIntoConstraints = false
    noteField.translatesAutoresizingMaskIntoConstraints = false
    noteField.text = initialNote
    noteField.font = .systemFont(ofSize: 13)
    noteField.textColor = foreground
    noteField.attributedPlaceholder = NSAttributedString(string: noteLabel, attributes: [.foregroundColor: secondary])
    noteField.accessibilityLabel = noteLabel
    noteField.clearButtonMode = .whileEditing
    noteField.returnKeyType = .done
    noteField.addTarget(self, action: #selector(dismissKeyboard), for: .editingDidEndOnExit)
    noteBox.addSubview(noteField)
    NSLayoutConstraint.activate([
      noteBox.heightAnchor.constraint(equalToConstant: 36),
      noteField.leadingAnchor.constraint(equalTo: noteBox.leadingAnchor, constant: 12),
      noteField.trailingAnchor.constraint(equalTo: noteBox.trailingAnchor, constant: -10),
      noteField.topAnchor.constraint(equalTo: noteBox.topAnchor),
      noteField.bottomAnchor.constraint(equalTo: noteBox.bottomAnchor),
    ])
    stack.addArrangedSubview(noteBox)

    // Optional compact remember switch card
    if let toggle {
      let toggleBox = UIView()
      toggleBox.backgroundColor = cardBg
      toggleBox.layer.cornerRadius = 10
      let label = UILabel()
      label.text = toggle.0
      label.font = .systemFont(ofSize: 13)
      label.textColor = foreground
      toggleControl.isOn = toggle.1
      toggleControl.onTintColor = accent
      toggleControl.accessibilityLabel = toggle.0
      toggleControl.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
      let row = UIStackView(arrangedSubviews: [label, UIView(), toggleControl])
      row.alignment = .center
      row.translatesAutoresizingMaskIntoConstraints = false
      toggleBox.addSubview(row)
      NSLayoutConstraint.activate([
        toggleBox.heightAnchor.constraint(equalToConstant: 38),
        row.leadingAnchor.constraint(equalTo: toggleBox.leadingAnchor, constant: 12),
        row.trailingAnchor.constraint(equalTo: toggleBox.trailingAnchor, constant: -8),
        row.centerYAnchor.constraint(equalTo: toggleBox.centerYAnchor),
      ])
      stack.addArrangedSubview(toggleBox)
    }

    // Optional compact remove favorite action
    if let removeAction {
      var config = UIButton.Configuration.filled()
      config.title = removeLabel
      config.baseBackgroundColor = UIColor.systemRed.withAlphaComponent(isDark ? 0.18 : 0.12)
      config.baseForegroundColor = .systemRed
      config.cornerStyle = .medium
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
        var out = $0
        out.font = .systemFont(ofSize: 13, weight: .semibold)
        return out
      }
      let removeButton = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
        (self?.parent ?? self)?.dismiss(animated: true, completion: removeAction)
      })
      removeButton.heightAnchor.constraint(equalToConstant: 34).isActive = true
      stack.addArrangedSubview(removeButton)
    }
  }

  private func makeGroupButton(title: String, index: Int) -> UIButton {
    let button = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in
      self?.selected = index
      self?.refreshGroupSelection()
    })
    button.tag = index
    button.layer.cornerRadius = 10
    button.layer.cornerCurve = .continuous
    button.clipsToBounds = true
    button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    return button
  }

  private func refreshGroupSelection() {
    let cardBg = isDark ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1) : .secondarySystemGroupedBackground
    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    for button in groupButtons {
      let active = button.tag == selected
      var config = UIButton.Configuration.plain()
      config.title = choices[button.tag]
      config.titleLineBreakMode = .byTruncatingTail
      config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
      config.image = active ? UIImage(systemName: "checkmark.circle.fill", withConfiguration: symbolConfig) : nil
      config.imagePlacement = .trailing
      config.imagePadding = 4
      config.baseForegroundColor = active ? accent : foreground
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
        var out = $0
        out.font = .systemFont(ofSize: 13, weight: active ? .semibold : .regular)
        return out
      }
      button.configuration = config
      button.contentHorizontalAlignment = .leading
      button.backgroundColor = active ? accent.withAlphaComponent(isDark ? 0.22 : 0.14) : cardBg
      button.layer.borderWidth = active ? 1.2 : 0
      button.layer.borderColor = active ? accent.cgColor : nil
    }
  }

  @objc private func dismissKeyboard() {
    noteField.resignFirstResponder()
  }

  func cancel() {
    (parent ?? self).dismiss(animated: true)
  }

  @objc func commit() {
    let index = selected
    let note = noteField.text ?? ""
    let remember = toggleControl.isOn
    (parent ?? self).dismiss(animated: true) { [submit] in submit(index, note, remember) }
  }
}

// Drop repeated ticks, including repeated samples at either end of the track.
struct JHStepFeedbackGate {
  private var lastStep: Int?
  private var lastTime = -Double.infinity
  mutating func accept(_ step: Int, at time: Double) -> Bool {
    guard lastStep != step else { return false }
    lastStep = step
    guard time - lastTime >= 0.060 else { return false }
    lastTime = time
    return true
  }
}

// Keep the native thumb continuous. Writing a snapped position during tracking
// can drive it back into the same end stop on every sample.
final class JHStepSlider: UISlider {
  private let feedback = UISelectionFeedbackGenerator()
  private var gate = JHStepFeedbackGate()
  private let step: Float

  init(step: Float) {
    self.step = step
    super.init(frame: .zero)
    addTarget(self, action: #selector(snapThumb), for: [.touchUpInside, .touchUpOutside, .touchCancel])
  }

  required init?(coder: NSCoder) { nil }

  @objc private func snapThumb() {
    let target = (value / step).rounded() * step
    if value != target { value = target }
  }

  func selectionChanged(to selection: Float) {
    if !isTracking && value != selection { value = selection }
    if gate.accept(Int((selection / step).rounded()), at: CACurrentMediaTime()) {
      feedback.selectionChanged()
    }
  }
}

private final class JHDetailRatingController: UIViewController {
  static let contentHeight: CGFloat = 114
  private var rating: Double
  private let isDark: Bool
  private let accent: UIColor
  private let foreground: UIColor
  private let secondary: UIColor
  private let submit: (Double) -> Void

  private let scoreLabel = UILabel()
  private let starsContainer = UIStackView()
  private var starViews: [UIImageView] = []
  private let slider = JHStepSlider(step: 0.5)

  init(
    title: String,
    initialRating: Double,
    cancelLabel: String,
    submitLabel: String,
    isDark: Bool,
    accent: UIColor,
    foreground: UIColor,
    secondary: UIColor,
    submit: @escaping (Double) -> Void
  ) {
    self.rating = min(5.0, max(0.5, (initialRating * 2).rounded() / 2))
    self.isDark = isDark
    self.accent = accent
    self.foreground = foreground
    self.secondary = secondary
    self.submit = submit
    super.init(nibName: nil, bundle: nil)
    self.title = title
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    let sheetBg = isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
    let cardBg = isDark ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1) : .secondarySystemGroupedBackground
    view.backgroundColor = sheetBg

    let card = UIView()
    card.backgroundColor = cardBg
    card.layer.cornerRadius = 14
    card.layer.cornerCurve = .continuous
    card.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(card)

    scoreLabel.textAlignment = .center
    starsContainer.axis = .horizontal
    starsContainer.alignment = .center
    starsContainer.distribution = .fillEqually
    starsContainer.spacing = 5
    starsContainer.isUserInteractionEnabled = true
    for _ in 0..<5 {
      let image = UIImageView()
      image.contentMode = .scaleAspectFit
      image.widthAnchor.constraint(equalToConstant: 24).isActive = true
      image.heightAnchor.constraint(equalToConstant: 24).isActive = true
      starViews.append(image)
      starsContainer.addArrangedSubview(image)
    }
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleStarGesture(_:)))
    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleStarGesture(_:)))
    starsContainer.addGestureRecognizer(tap)
    starsContainer.addGestureRecognizer(pan)

    slider.minimumValue = 0.5
    slider.maximumValue = 5.0
    slider.value = Float(rating)
    slider.minimumTrackTintColor = .systemOrange
    slider.maximumTrackTintColor = secondary.withAlphaComponent(0.28)
    slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

    let inner = UIStackView(arrangedSubviews: [scoreLabel, starsContainer, slider])
    inner.axis = .vertical
    inner.alignment = .center
    inner.spacing = 6
    inner.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(inner)

    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      card.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
      inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
      inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
      inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
      inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
      slider.widthAnchor.constraint(equalTo: inner.widthAnchor),
    ])

    updateDisplay()
  }

  private func setRating(_ value: Double, haptic: Bool) {
    let snapped = min(5.0, max(0.5, (value * 2).rounded() / 2))
    guard snapped != rating else { return }
    rating = snapped
    if haptic { slider.selectionChanged(to: Float(snapped)) }
    updateDisplay()
  }

  private func updateDisplay() {
    let text = NSMutableAttributedString(
      string: String(format: "%.1f", rating),
      attributes: [
        .font: UIFont.monospacedDigitSystemFont(ofSize: 17, weight: .bold),
        .foregroundColor: foreground,
      ]
    )
    text.append(NSAttributedString(
      string: " / 5.0",
      attributes: [
        .font: UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: secondary,
      ]
    ))
    scoreLabel.attributedText = text
    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)
    for (index, star) in starViews.enumerated() {
      let delta = rating - Double(index)
      let name = delta >= 0.75 ? "star.fill" : (delta >= 0.25 ? "star.leadinghalf.filled" : "star")
      star.image = UIImage(systemName: name, withConfiguration: symbolConfig)
      star.tintColor = delta >= 0.25 ? .systemOrange : secondary.withAlphaComponent(0.55)
    }
    if !slider.isTracking && abs(Double(slider.value) - rating) > 0.01 {
      slider.value = Float(rating)
    }
  }

  @objc private func handleStarGesture(_ recognizer: UIGestureRecognizer) {
    let width = max(1, starsContainer.bounds.width)
    let ratio = max(0, min(1, recognizer.location(in: starsContainer).x / width))
    let raw = max(0.5, ceil(ratio * 10) / 2)
    setRating(raw, haptic: true)
  }

  @objc private func sliderChanged() {
    let snapped = (Double(slider.value) * 2).rounded() / 2
    setRating(snapped, haptic: true)
  }

  func cancel() {
    (parent ?? self).dismiss(animated: true)
  }

  @objc func commit() {
    let value = rating
    (parent ?? self).dismiss(animated: true) { [submit] in submit(value) }
  }
}

private final class JHPageJumpController: UIViewController, UITextFieldDelegate {
  static let contentHeight: CGFloat = 104
  private var page: Int
  private let pageCount: Int
  private let isDark: Bool
  private let accent: UIColor
  private let foreground: UIColor
  private let secondary: UIColor
  private let submit: (Int) -> Void

  private let pageField = UITextField()
  private let totalLabel = UILabel()
  private let slider = JHStepSlider(step: 1)

  init(
    currentPage: Int,
    pageCount: Int,
    isDark: Bool,
    accent: UIColor,
    foreground: UIColor,
    secondary: UIColor,
    submit: @escaping (Int) -> Void
  ) {
    self.pageCount = max(1, pageCount)
    self.page = min(max(1, currentPage), self.pageCount)
    self.isDark = isDark
    self.accent = accent
    self.foreground = foreground
    self.secondary = secondary
    self.submit = submit
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    let sheetBg = isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
    let cardBg = isDark ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1) : .secondarySystemGroupedBackground
    let fieldBg = isDark ? UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1) : .systemBackground
    view.backgroundColor = sheetBg

    let card = UIView()
    card.backgroundColor = cardBg
    card.layer.cornerRadius = 14
    card.layer.cornerCurve = .continuous
    card.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(card)

    pageField.text = String(page)
    pageField.font = .monospacedDigitSystemFont(ofSize: 17, weight: .bold)
    pageField.textColor = foreground
    pageField.tintColor = accent
    pageField.textAlignment = .center
    pageField.keyboardType = .numberPad
    pageField.backgroundColor = fieldBg
    pageField.layer.cornerRadius = 9
    pageField.layer.cornerCurve = .continuous
    pageField.layer.borderWidth = 1.2
    pageField.layer.borderColor = accent.withAlphaComponent(0.65).cgColor
    pageField.delegate = self
    pageField.addTarget(self, action: #selector(fieldChanged), for: .editingChanged)
    pageField.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      pageField.widthAnchor.constraint(greaterThanOrEqualToConstant: 68),
      pageField.heightAnchor.constraint(equalToConstant: 32),
    ])

    totalLabel.text = "/ \(pageCount)"
    totalLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    totalLabel.textColor = secondary

    let valueRow = UIStackView(arrangedSubviews: [pageField, totalLabel])
    valueRow.axis = .horizontal
    valueRow.alignment = .center
    valueRow.spacing = 6

    slider.minimumValue = 1
    slider.maximumValue = Float(max(2, pageCount))
    slider.isEnabled = pageCount > 1
    slider.value = Float(page)
    slider.minimumTrackTintColor = accent
    slider.maximumTrackTintColor = secondary.withAlphaComponent(0.28)
    slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

    let inner = UIStackView(arrangedSubviews: [valueRow, slider])
    inner.axis = .vertical
    inner.alignment = .center
    inner.spacing = 10
    inner.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(inner)

    NSLayoutConstraint.activate([
      card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      card.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
      inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
      inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
      inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
      inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
      slider.widthAnchor.constraint(equalTo: inner.widthAnchor),
    ])
  }

  @objc private func fieldChanged() {
    let digits = (pageField.text ?? "").filter(\.isNumber)
    if digits != pageField.text { pageField.text = digits }
    guard let parsed = Int(digits) else { return }
    let clamped = min(max(1, parsed), pageCount)
    page = clamped
    if pageCount > 1 {
      slider.value = Float(clamped)
    }
  }

  func textFieldDidEndEditing(_ textField: UITextField) {
    textField.text = String(page)
  }

  @objc private func sliderChanged() {
    if pageField.isFirstResponder { pageField.resignFirstResponder() }
    let snapped = min(max(1, Int(slider.value.rounded())), pageCount)
    guard snapped != page else { return }
    page = snapped
    pageField.text = String(snapped)
    slider.selectionChanged(to: Float(snapped))
  }

  func cancel() {
    view.endEditing(true)
    (parent ?? self).dismiss(animated: true)
  }

  func commit() {
    view.endEditing(true)
    if let parsed = Int((pageField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) {
      page = min(max(1, parsed), pageCount)
    }
    let selected = page
    (parent ?? self).dismiss(animated: true) { [submit] in submit(selected) }
  }
}

struct JHSheetHeaderButton {
  let title: String?
  let symbol: String?
  let accessibilityLabel: String?
  let prominent: Bool
  let destructive: Bool
  let action: () -> Void

  init(
    title: String? = nil,
    symbol: String? = nil,
    accessibilityLabel: String? = nil,
    prominent: Bool = false,
    destructive: Bool = false,
    action: @escaping () -> Void
  ) {
    self.title = title
    self.symbol = symbol
    self.accessibilityLabel = accessibilityLabel ?? title
    self.prominent = prominent
    self.destructive = destructive
    self.action = action
  }
}

@available(iOS 27.1, *)
final class JHSheetContainerController: UIViewController {
  static let headerHeight: CGFloat = 56
  private let contentController: UIViewController
  private let headerTitle: String
  private let leadingButtons: [JHSheetHeaderButton]
  private let trailingButtons: [JHSheetHeaderButton]
  private let isDark: Bool
  private let accent: UIColor
  private let foreground: UIColor
  private let secondary: UIColor
  private let showGrabber: Bool

  private let headerView = UIView()
  private let grabberView = UIView()
  private let titleLabel = UILabel()
  private let leadingStack = UIStackView()
  private let trailingStack = UIStackView()
  private var grabberCenterX: NSLayoutConstraint?
  private var sheetTransitionDelegate: JHSheetTransitionDelegate?

  init(
    content: UIViewController,
    title: String,
    leadingButtons: [JHSheetHeaderButton],
    trailingButtons: [JHSheetHeaderButton],
    isDark: Bool,
    accent: UIColor,
    foreground: UIColor,
    secondary: UIColor,
    showGrabber: Bool
  ) {
    self.contentController = content
    self.headerTitle = title
    self.leadingButtons = leadingButtons
    self.trailingButtons = trailingButtons
    self.isDark = isDark
    self.accent = accent
    self.foreground = foreground
    self.secondary = secondary
    self.showGrabber = showGrabber
    super.init(nibName: nil, bundle: nil)
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    content.overrideUserInterfaceStyle = style
    modalPresentationCapturesStatusBarAppearance = false
  }

  required init?(coder: NSCoder) { nil }

  override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .automatic }

  func installSheetPresentation(compactHeight: CGFloat, expandable: Bool) {
    let delegate = JHSheetTransitionDelegate(compactHeight: compactHeight, expandable: expandable)
    sheetTransitionDelegate = delegate
    modalPresentationStyle = .custom
    transitioningDelegate = delegate
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    let sheetBg = isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
    view.backgroundColor = sheetBg
    view.tintColor = accent

    headerView.backgroundColor = sheetBg
    headerView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(headerView)

    leadingStack.axis = .horizontal
    leadingStack.alignment = .center
    leadingStack.spacing = 6
    leadingStack.translatesAutoresizingMaskIntoConstraints = false
    for spec in leadingButtons {
      leadingStack.addArrangedSubview(makeHeaderButton(spec))
    }

    trailingStack.axis = .horizontal
    trailingStack.alignment = .center
    trailingStack.spacing = 6
    trailingStack.translatesAutoresizingMaskIntoConstraints = false
    for spec in trailingButtons {
      trailingStack.addArrangedSubview(makeHeaderButton(spec))
    }

    titleLabel.text = headerTitle
    titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
    titleLabel.textColor = foreground
    titleLabel.textAlignment = .center
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.translatesAutoresizingMaskIntoConstraints = false

    headerView.addSubview(leadingStack)
    headerView.addSubview(trailingStack)
    headerView.addSubview(titleLabel)

    let buttonCenterY: CGFloat = showGrabber ? 32 : 28
    NSLayoutConstraint.activate([
      headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      headerView.topAnchor.constraint(equalTo: view.topAnchor),
      headerView.heightAnchor.constraint(equalToConstant: Self.headerHeight),
      leadingStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
      leadingStack.centerYAnchor.constraint(equalTo: headerView.topAnchor, constant: buttonCenterY),
      trailingStack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -14),
      trailingStack.centerYAnchor.constraint(equalTo: headerView.topAnchor, constant: buttonCenterY),
      titleLabel.centerYAnchor.constraint(equalTo: leadingStack.centerYAnchor),
      titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingStack.trailingAnchor, constant: 8),
      titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -8),
    ])
    let centeredTitle = titleLabel.centerXAnchor.constraint(equalTo: headerView.centerXAnchor)
    centeredTitle.priority = UILayoutPriority(740)
    centeredTitle.isActive = true

    if showGrabber {
      grabberView.backgroundColor = secondary.withAlphaComponent(isDark ? 0.55 : 0.4)
      grabberView.layer.cornerRadius = 2.25
      grabberView.translatesAutoresizingMaskIntoConstraints = false
      headerView.addSubview(grabberView)
      let cx = grabberView.centerXAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 180)
      grabberCenterX = cx
      NSLayoutConstraint.activate([
        cx,
        grabberView.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 7),
        grabberView.widthAnchor.constraint(equalToConstant: 36),
        grabberView.heightAnchor.constraint(equalToConstant: 4.5),
      ])
    }

    addChild(contentController)
    contentController.view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(contentController.view)
    NSLayoutConstraint.activate([
      contentController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      contentController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      contentController.view.topAnchor.constraint(equalTo: headerView.bottomAnchor),
      contentController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    contentController.didMove(toParent: self)
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    syncContentSafeArea()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    syncContentSafeArea()
    if showGrabber, let grabberCenterX {
      headerView.layoutIfNeeded()
      let leftEdge = leadingStack.frame.minX
      let rightEdge = trailingStack.frame.maxX
      let midpoint = rightEdge > leftEdge ? (leftEdge + rightEdge) / 2 : headerView.bounds.midX
      if abs(grabberCenterX.constant - midpoint) > 0.5 {
        grabberCenterX.constant = midpoint
      }
    }
  }

  private func syncContentSafeArea() {
    let insets = UIEdgeInsets(top: 0, left: -view.safeAreaInsets.left, bottom: 0, right: -view.safeAreaInsets.right)
    if contentController.additionalSafeAreaInsets != insets {
      contentController.additionalSafeAreaInsets = insets
    }
  }

  private func makeHeaderButton(_ spec: JHSheetHeaderButton) -> UIButton {
    var config: UIButton.Configuration = spec.prominent ? .prominentGlass() : .glass()
    config.cornerStyle = .capsule
    config.title = spec.title
    if let symbol = spec.symbol {
      config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
    }
    config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 13, bottom: 6, trailing: 13)
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var out = incoming
      out.font = .systemFont(ofSize: 14, weight: spec.prominent ? .semibold : .medium)
      return out
    }
    if spec.prominent {
      config.baseBackgroundColor = accent
      config.baseForegroundColor = Self.contrastColor(on: accent)
    } else if spec.destructive {
      config.baseForegroundColor = .systemRed
    } else {
      config.baseForegroundColor = foreground
    }
    let button = UIButton(configuration: config, primaryAction: UIAction { _ in spec.action() })
    button.accessibilityLabel = spec.accessibilityLabel
    button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    return button
  }

  private static func contrastColor(on color: UIColor) -> UIColor {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
    let lum = 0.299 * r + 0.587 * g + 0.114 * b
    return lum > 0.62 ? UIColor(white: 0.08, alpha: 1) : .white
  }
}

// Keep the system presentation animation for form sheets and alerts. If a
// tap lands during UIKit's hand-off, dismiss once it is safe to do so.
private final class JHOutsideTap: UITapGestureRecognizer, UIGestureRecognizerDelegate {
  private weak var controller: UIViewController?
  private var closing = false

  init(_ controller: UIViewController) {
    self.controller = controller
    super.init(target: nil, action: nil)
    delegate = self
    addTarget(self, action: #selector(close))
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard !closing, let controller, !controller.isBeingDismissed, controller.presentedViewController == nil,
          let panel = controller.viewIfLoaded else { return false }
    return !panel.bounds.contains(touch.location(in: panel))
  }

  @objc private func close() {
    guard !closing, let controller, !controller.isBeingDismissed, controller.presentedViewController == nil else { return }
    closing = true
    controller.view.endEditing(true)
    if controller.isBeingPresented, let transition = controller.transitionCoordinator,
       transition.animate(alongsideTransition: nil, completion: { [weak controller] context in
         if !context.isCancelled, controller?.presentedViewController == nil {
           controller?.dismiss(animated: true)
         }
       }) { return }
    controller.dismiss(animated: true)
  }
}

extension UIViewController {
  func jhPresentAlert(_ alert: UIAlertController) {
    guard alert.preferredStyle == .alert else { present(alert, animated: true); return }
    jhPresentWithBackdrop(alert)
  }

  fileprivate func jhPresentWithBackdrop(_ controller: UIViewController) {
    let tap = JHOutsideTap(controller)
    let attach = { [weak controller] in
      if tap.view == nil { controller?.presentationController?.containerView?.addGestureRecognizer(tap) }
    }
    present(controller, animated: true, completion: attach)
    attach()
  }

  fileprivate func jhPresentDrawer(_ panel: UIViewController) {
    // Hide the initial layout pass before UIKit can render the final frame.
    panel.view.alpha = 0
    present(panel, animated: false)
  }
}

@available(iOS 27.1, *)
private final class JHSheetTransitionDelegate: NSObject, UIViewControllerTransitioningDelegate {
  private let compactHeight: CGFloat
  private let expandable: Bool

  init(compactHeight: CGFloat, expandable: Bool) {
    self.compactHeight = compactHeight
    self.expandable = expandable
  }

  func presentationController(
    forPresented presented: UIViewController,
    presenting: UIViewController?,
    source: UIViewController
  ) -> UIPresentationController? {
    JHSheetPresentationController(
      presentedViewController: presented,
      presenting: presenting,
      compactHeight: compactHeight,
      expandable: expandable
    )
  }

  func animationController(forDismissed dismissed: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
    JHSheetAnimator()
  }
}

@available(iOS 27.1, *)
final class JHSheetPresentationController: UIPresentationController, UIGestureRecognizerDelegate {
  private let compactHeight: CGFloat
  private let expandable: Bool
  private var expanded = false
  private var keyboardHeight: CGFloat = 0
  private var dragStartHeight: CGFloat = 0
  private let dimming = UIView()
  private var entrance: UIViewPropertyAnimator?
  private var closing = false
  private lazy var outsideTap = UITapGestureRecognizer(target: self, action: #selector(dismissSheet))
  private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))

  init(
    presentedViewController: UIViewController,
    presenting presentingViewController: UIViewController?,
    compactHeight: CGFloat,
    expandable: Bool
  ) {
    self.compactHeight = compactHeight
    self.expandable = expandable
    super.init(presentedViewController: presentedViewController, presenting: presentingViewController)
    dimming.backgroundColor = UIColor.black.withAlphaComponent(0.46)
    dimming.alpha = 0
    outsideTap.delegate = self
    pan.delegate = self
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  private var maxExpandedHeight: CGFloat {
    guard let container = containerView else { return compactHeight }
    return max(compactHeight, container.bounds.height - container.safeAreaInsets.top - 14)
  }

  private var targetHeight: CGFloat {
    let base = expanded && expandable ? maxExpandedHeight : compactHeight
    let lifted = keyboardHeight > 0 ? min(maxExpandedHeight, base + keyboardHeight) : base
    return min(maxExpandedHeight, max(140, lifted))
  }

  override var frameOfPresentedViewInContainerView: CGRect {
    guard let container = containerView else { return .zero }
    let height = targetHeight
    return CGRect(x: 0, y: container.bounds.height - height, width: container.bounds.width, height: height)
  }

  override func presentationTransitionWillBegin() {
    guard let container = containerView, let presented = presentedView else { return }
    dimming.frame = container.bounds
    dimming.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.insertSubview(dimming, at: 0)
    container.addGestureRecognizer(outsideTap)

    presented.layer.cornerRadius = 28
    presented.layer.cornerCurve = .continuous
    presented.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    presented.addGestureRecognizer(pan)
    presented.clipsToBounds = true

    NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(keyboardHidden(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)

  }

  override func presentationTransitionDidEnd(_ completed: Bool) {
    guard completed, let panel = presentedView else { dimming.removeFromSuperview(); return }
    guard !UIAccessibility.isReduceMotionEnabled else { panel.alpha = 1; dimming.alpha = 1; return }
    UIView.performWithoutAnimation {
      panel.transform = CGAffineTransform(translationX: 0, y: frameOfPresentedViewInContainerView.height)
      panel.alpha = 1
    }
    let timing = UISpringTimingParameters(dampingRatio: 0.90, initialVelocity: CGVector(dx: 0, dy: 0.2))
    let animator = UIViewPropertyAnimator(duration: 0.32, timingParameters: timing)
    entrance = animator
    animator.isUserInteractionEnabled = true
    animator.addAnimations { [weak self, weak panel] in
      self?.dimming.alpha = 1
      panel?.transform = .identity
    }
    animator.addCompletion { [weak self] _ in self?.entrance = nil }
    animator.startAnimation()
  }

  override func dismissalTransitionWillBegin() {
    closing = true
    entrance?.stopAnimation(true)
    entrance = nil
    presentedViewController.transitionCoordinator?.animate(alongsideTransition: { _ in
      self.dimming.alpha = 0
    })
  }

  override func dismissalTransitionDidEnd(_ completed: Bool) {
    if completed {
      dimming.removeFromSuperview()
      containerView?.removeGestureRecognizer(outsideTap)
    } else {
      closing = false
    }
  }

  override func containerViewWillLayoutSubviews() {
    super.containerViewWillLayoutSubviews()
    guard let container = containerView else { return }
    dimming.frame = container.bounds
    if !closing, entrance == nil, pan.state != .began, pan.state != .changed {
      presentedView?.frame = frameOfPresentedViewInContainerView
    }
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    if gestureRecognizer === outsideTap, let panel = presentedView, let container = containerView {
      let frame = panel.layer.presentation()?.frame ?? panel.frame
      return !closing && presentedViewController.presentedViewController == nil && !frame.contains(touch.location(in: container))
    }
    if gestureRecognizer === pan {
      var hit = touch.view
      while let current = hit {
        if current is UISlider { return false }
        hit = current.superview
      }
    }
    return true
  }

  @objc func dismissSheet() {
    guard !closing, !presentedViewController.isBeingDismissed,
          presentedViewController.presentedViewController == nil else { return }
    closing = true
    presentedViewController.view.endEditing(true)
    if let animator = entrance, animator.state == .active, let panel = presentedView {
      // Start the exit at the visible position, even for a very early tap.
      let displacement = panel.layer.presentation()?.affineTransform().ty ?? panel.transform.ty
      let shade = dimming.layer.presentation()?.opacity ?? Float(dimming.alpha)
      animator.stopAnimation(true)
      entrance = nil
      UIView.performWithoutAnimation {
        panel.transform = CGAffineTransform(translationX: 0, y: max(0, displacement))
        dimming.alpha = CGFloat(shade)
      }
    }
    presentedViewController.dismiss(animated: true)
  }

  @objc private func keyboardChanged(_ note: Notification) {
    guard !closing, let container = containerView,
          let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
    let local = container.convert(endFrame, from: nil)
    let overlap = max(0, container.bounds.maxY - local.minY)
    let safeBottom = container.safeAreaInsets.bottom
    let next = max(0, overlap - safeBottom)
    guard abs(next - keyboardHeight) > 0.5 else { return }
    keyboardHeight = next
    let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
    UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
      self.presentedView?.frame = self.frameOfPresentedViewInContainerView
      self.presentedView?.layoutIfNeeded()
    }
  }

  @objc private func keyboardHidden(_ note: Notification) {
    guard !closing, keyboardHeight > 0 else { return }
    keyboardHeight = 0
    let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
    UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
      self.presentedView?.frame = self.frameOfPresentedViewInContainerView
      self.presentedView?.layoutIfNeeded()
    }
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer === pan, let presented = presentedView else { return true }
    guard !closing, entrance == nil else { return false }
    let location = pan.location(in: presented)
    if let hit = presented.hitTest(location, with: nil), hit is UISlider {
      return false
    }
    let velocity = pan.velocity(in: presented)
    guard abs(velocity.y) > abs(velocity.x) else { return false }
    if location.y <= JHSheetContainerController.headerHeight + 10 {
      return true
    }
    if let scroll = firstScrollView(in: presented) {
      let atTop = scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
      if velocity.y > 0 { return atTop }
      return expandable && !expanded && atTop
    }
    return true
  }

  private func firstScrollView(in view: UIView) -> UIScrollView? {
    for sub in view.subviews {
      if let scroll = sub as? UIScrollView, !scroll.isHidden { return scroll }
      if let nested = firstScrollView(in: sub) { return nested }
    }
    return nil
  }

  @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
    guard let container = containerView, let presented = presentedView else { return }
    let translation = recognizer.translation(in: container).y
    let velocity = recognizer.velocity(in: container).y
    switch recognizer.state {
    case .began:
      dragStartHeight = presented.frame.height
    case .changed:
      var nextHeight = dragStartHeight - translation
      let upperLimit = expandable ? maxExpandedHeight : compactHeight
      if nextHeight > upperLimit {
        let excess = nextHeight - upperLimit
        nextHeight = upperLimit + min(14, excess * 0.16)
      }
      if nextHeight < compactHeight {
        // Dragging below compact height translates downward smoothly while keeping bottom flush on screen edge.
        let drop = compactHeight - nextHeight
        presented.frame = CGRect(
          x: 0,
          y: container.bounds.height - compactHeight + drop,
          width: container.bounds.width,
          height: compactHeight
        )
        let ratio = max(0, min(1, 1 - drop / max(120, compactHeight)))
        dimming.alpha = ratio
      } else {
        presented.frame = CGRect(
          x: 0,
          y: container.bounds.height - nextHeight,
          width: container.bounds.width,
          height: nextHeight
        )
        dimming.alpha = 1
      }
    case .ended, .cancelled, .failed:
      let currentTop = presented.frame.minY
      let compactTop = container.bounds.height - compactHeight
      if expandable && !expanded && (translation < -55 || velocity < -600) {
        expanded = true
        animateToTarget()
      } else if expandable && expanded && (translation > 55 || velocity > 600) {
        expanded = false
        animateToTarget()
      } else if !expanded && (currentTop - compactTop > compactHeight * 0.30 || velocity > 700) {
        dismissSheet()
      } else {
        animateToTarget()
      }
    default:
      break
    }
  }

  private func animateToTarget() {
    UIView.animate(withDuration: 0.30, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.3, options: [.allowUserInteraction, .beginFromCurrentState]) {
      self.presentedView?.frame = self.frameOfPresentedViewInContainerView
      self.dimming.alpha = 1
    }
  }
}

@available(iOS 27.1, *)
private final class JHSheetAnimator: NSObject, UIViewControllerAnimatedTransitioning {
  func transitionDuration(using context: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
    UIAccessibility.isReduceMotionEnabled ? 0 : 0.24
  }

  func animateTransition(using context: any UIViewControllerContextTransitioning) {
    guard let panel = context.view(forKey: .from) else { context.completeTransition(false); return }
    let remaining = max(0, context.containerView.bounds.maxY - panel.frame.minY)
    let fraction = min(1, remaining / max(1, panel.bounds.height))
    let duration = transitionDuration(using: context) * max(0.55, fraction)
    UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
      panel.transform = panel.transform.translatedBy(x: 0, y: remaining)
    } completion: { _ in
      context.completeTransition(!context.transitionWasCancelled)
    }
  }
}

private final class JHBrowseActionList: UITableViewController {
  typealias Packet = [String: Any]
  private let rows: [Packet]
  var loadImage: ((Packet, @escaping (UIImage?) -> Void) -> Void)?
  var select: ((Packet, UIView) -> Void)?

  init(title: String, rows: [Packet]) {
    self.rows = rows
    super.init(style: .insetGrouped)
    self.title = title
  }

  required init?(coder: NSCoder) { nil }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let item = rows[indexPath.row]
    let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
    var content = cell.defaultContentConfiguration()
    content.text = item["title"] as? String ?? (item["index"] as? Int).map { String($0 + 1) }
    content.secondaryText = item["detail"] as? String
    content.textProperties.numberOfLines = 2
    cell.contentConfiguration = content
    loadImage?(item) { [weak cell] image in
      guard let cell, let image else { return }
      var content = cell.contentConfiguration as? UIListContentConfiguration ?? cell.defaultContentConfiguration()
      content.image = image
      content.imageProperties.maximumSize = CGSize(width: 72, height: 96)
      cell.contentConfiguration = content
    }
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    select?(rows[indexPath.row], tableView.cellForRow(at: indexPath) ?? tableView)
  }
}

@available(iOS 27.1, *)
private final class JHBrowseCommentPreview: UITableViewController, UITextViewDelegate {
  typealias Packet = [String: Any]
  private weak var browse: JHNativeBrowse?
  private var comments: [Packet]
  private let loggedIn: Bool
  var action: ((String, Packet, @escaping (String?) -> Void) -> Void)?

  init(browse: JHNativeBrowse, comments: [Packet], loggedIn: Bool) {
    self.browse = browse
    self.comments = comments
    self.loggedIn = loggedIn
    super.init(style: .insetGrouped)
    title = browse.label("allComments")
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.rightBarButtonItem = nil
    tableView.contentInsetAdjustmentBehavior = .never
    tableView.insetsContentViewsToSafeArea = false
    tableView.insetsLayoutMarginsFromSafeArea = false
    applyTheme()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    guard let browse else { return }
    let insets = browse.contentInsets(in: view)
    let target = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom + 16, right: 0)
    if tableView.contentInset != target {
      let wasAtTop = tableView.contentOffset.y <= -tableView.contentInset.top + 1
      tableView.contentInset = target
      tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
      if wasAtTop { tableView.contentOffset.y = -target.top }
    }
    let trailing = max(16, insets.right)
    if abs(tableView.directionalLayoutMargins.trailing - trailing) > 0.5 {
      tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: trailing)
    }
  }

  fileprivate func installSoftHeader(on header: UIView) {
    setContentScrollView(tableView, for: .top)
    tableView.topEdgeEffect.isHidden = false
    jhInstallSoftEdge(on: header, for: tableView)
  }

  fileprivate func applyTheme() {
    guard let browse, isViewLoaded else { return }
    view.backgroundColor = browse.background
    tableView.backgroundColor = browse.background
    tableView.separatorColor = jhDetailColor(browse.palette["divider"])
    tableView.reloadData()
  }

  func display(_ comments: [Packet]) {
    self.comments = comments
    tableView.reloadData()
  }

  func addComment() { editComment(nil) }

  private func editComment(_ comment: Packet?) {
    guard let browse else { return }
    guard loggedIn else { showMessage(browse.label("loginRequired")); return }
    let page = UIViewController()
    page.view.backgroundColor = .systemBackground
    page.title = browse.label(comment == nil ? "newComment" : "updateComment")
    let editor = UITextView()
    editor.font = .preferredFont(forTextStyle: .body)
    editor.text = comment?["text"] as? String ?? ""
    editor.translatesAutoresizingMaskIntoConstraints = false
    page.view.addSubview(editor)
    NSLayoutConstraint.activate([
      editor.topAnchor.constraint(equalTo: page.view.safeAreaLayoutGuide.topAnchor, constant: 12),
      editor.leadingAnchor.constraint(equalTo: page.view.layoutMarginsGuide.leadingAnchor),
      editor.trailingAnchor.constraint(equalTo: page.view.layoutMarginsGuide.trailingAnchor),
      editor.bottomAnchor.constraint(equalTo: page.view.keyboardLayoutGuide.topAnchor),
    ])
    page.navigationItem.leftBarButtonItem = UIBarButtonItem(title: browse.cancelLabel, primaryAction: UIAction { [weak page] _ in
      page?.dismiss(animated: true)
    })
    let send = UIBarButtonItem(title: browse.label("submit"), primaryAction: UIAction { [weak self, weak editor, weak page] _ in
      guard let self, let page, let text = editor?.text, let action = self.action else { return }
      var payload: Packet = ["text": text]
      payload["comment"] = comment?["id"]
      page.navigationItem.rightBarButtonItem?.isEnabled = false
      action(comment == nil ? "commentAdd" : "commentEdit", payload) { [weak self, weak page] error in
        page?.navigationItem.rightBarButtonItem?.isEnabled = true
        if let error { self?.showMessage(error, from: page) }
        else { page?.dismiss(animated: true) }
      }
    })
    send.style = .prominent
    page.navigationItem.rightBarButtonItem = send
    let modal = JHBrowseNavigation(rootViewController: page)
    if browse.wide {
      modal.modalPresentationStyle = .formSheet
      modal.preferredContentSize = CGSize(width: 480, height: 400)
      jhPresentWithBackdrop(modal)
      return
    }
    let transition = JHSheetTransitionDelegate(compactHeight: min(view.bounds.height * 0.75, 520), expandable: true)
    modal.sheetTransition = transition
    modal.modalPresentationStyle = .custom
    modal.transitioningDelegate = transition
    jhPresentDrawer(modal)
  }

  private func showMessage(_ message: String, from page: UIViewController? = nil) {
    let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: browse?.label("confirm"), style: .default))
    (page ?? self).jhPresentAlert(alert)
  }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { comments.count }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let entry = comments[indexPath.row]
    let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
    let heading = [entry["author"] as? String, entry["time"] as? String, entry["score"] as? String].compactMap { $0 }.joined(separator: " · ")
    let text = entry["text"] as? String ?? ""
    if let links = entry["links"] as? [Packet], !links.isEmpty {
      let title = UILabel()
      title.font = .preferredFont(forTextStyle: .body)
      title.adjustsFontForContentSizeCategory = true
      title.text = heading
      title.numberOfLines = 0
      let body = UITextView()
      body.delegate = self
      body.isEditable = false
      body.isSelectable = true
      body.isScrollEnabled = false
      body.backgroundColor = .clear
      body.textContainerInset = .zero
      body.textContainer.lineFragmentPadding = 0
      body.adjustsFontForContentSizeCategory = true
      body.linkTextAttributes = [.foregroundColor: jhDetailColor(browse?.palette["accent"]) ?? UIColor.tintColor]
      let message = NSMutableAttributedString(string: text, attributes: [
        .font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.label
      ])
      for link in links {
        guard let start = link["start"] as? Int, let length = link["length"] as? Int,
              start >= 0, length > 0, start <= message.length - length,
              let target = link["url"] as? String, let url = URL(string: target) else { continue }
        message.addAttribute(.link, value: url, range: NSRange(location: start, length: length))
      }
      body.attributedText = message
      let stack = UIStackView(arrangedSubviews: [title, body])
      stack.axis = .vertical
      stack.spacing = 3
      stack.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(stack)
      let margins = cell.contentView.layoutMarginsGuide
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
        stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
        stack.topAnchor.constraint(equalTo: margins.topAnchor),
        stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor)
      ])
    } else {
      var content = cell.defaultContentConfiguration()
      content.text = heading
      content.secondaryText = text
      content.secondaryTextProperties.numberOfLines = 0
      cell.contentConfiguration = content
    }
    cell.selectionStyle = .none
    if let color = jhDetailColor(browse?.palette["surface"]) {
      var background = UIBackgroundConfiguration.listGroupedCell()
      background.backgroundColor = color
      cell.backgroundConfiguration = background
    }
    if let menu = commentMenu(entry) {
      let button = UIButton(configuration: .plain())
      button.configuration?.image = UIImage(systemName: "ellipsis")
      button.configuration?.baseForegroundColor = jhDetailColor(browse?.palette["accent"])
      button.showsMenuAsPrimaryAction = true
      button.menu = menu
      button.accessibilityLabel = browse?.moreLabel
      button.frame.size = CGSize(width: 38, height: 38)
      cell.accessoryView = button
    }
    return cell
  }

  func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
    guard case .link(let url) = textItem.content else { return defaultAction }
    return UIAction(title: defaultAction.title, image: defaultAction.image) { [weak self] _ in
      self?.action?("commentLink", ["url": url.absoluteString]) { [weak self] error in
        if let error { self?.showMessage(error) }
      }
    }
  }

  private func commentMenu(_ entry: Packet) -> UIMenu? {
    guard let browse, let id = entry["id"] as? Int else { return nil }
    var actions: [UIAction] = []
    if entry["fromMe"] as? Bool == true, loggedIn {
      actions.append(UIAction(title: browse.label("edit"), image: UIImage(systemName: "pencil")) { [weak self] _ in self?.editComment(entry) })
    } else {
      if loggedIn, !comments.contains(where: { $0["fromMe"] as? Bool == true }) {
        for up in [true, false] {
          let selected = entry[up ? "votedUp" : "votedDown"] as? Bool == true
          actions.append(UIAction(title: browse.label(up ? "voteUp" : "voteDown"),
                                  image: UIImage(systemName: up ? "hand.thumbsup.fill" : "hand.thumbsdown.fill"),
                                  state: selected ? .on : .off) { [weak self] _ in
            self?.action?("commentVote", ["comment": id, "up": up]) { [weak self] error in
              if let error { self?.showMessage(error) }
            }
          })
        }
      }
      actions.append(UIAction(title: browse.label("blockUser"), image: UIImage(systemName: "nosign"), attributes: .destructive) { [weak self] _ in
        guard let self else { return }
        let alert = UIAlertController(title: browse.label("blockUser"), message: entry["author"] as? String, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: browse.cancelLabel, style: .cancel))
        alert.addAction(UIAlertAction(title: browse.label("confirm"), style: .destructive) { [weak self] _ in
          self?.action?("commentBlock", ["comment": id, "confirmed": true]) { [weak self] error in
            if let error { self?.showMessage(error) }
          }
        })
        self.jhPresentAlert(alert)
      })
    }
    return actions.isEmpty ? nil : UIMenu(children: actions)
  }
}

@available(iOS 27.1, *)
private final class JHQuickSearchCell: UITableViewCell {
  static let reuseIdentifier = "jhentai.quickSearchCell"

  private let titleLabel = UILabel()
  private let settingsButton = UIButton(configuration: .glass())
  private var onSettings: (() -> Void)?

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    contentView.backgroundColor = .clear
    backgroundConfiguration = UIBackgroundConfiguration.clear()

    titleLabel.font = .preferredFont(forTextStyle: .body)
    titleLabel.adjustsFontForContentSizeCategory = true
    titleLabel.numberOfLines = 0

    var config = UIButton.Configuration.glass()
    config.image = UIImage(systemName: "gearshape.fill")
    config.contentInsets = .zero
    settingsButton.configuration = config
    settingsButton.addAction(UIAction { [weak self] _ in self?.onSettings?() }, for: .touchUpInside)

    let row = UIStackView(arrangedSubviews: [titleLabel, settingsButton])
    row.alignment = .center
    row.spacing = 8
    row.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
      row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
      row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
      settingsButton.widthAnchor.constraint(equalToConstant: 36),
      settingsButton.heightAnchor.constraint(equalToConstant: 36),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func configure(title: String?, foreground: UIColor?, settingsLabel: String?, onSettings: (() -> Void)?) {
    titleLabel.text = title
    titleLabel.textColor = foreground ?? .label
    self.onSettings = onSettings
    settingsButton.isHidden = onSettings == nil
    settingsButton.accessibilityLabel = settingsLabel
  }
}

@available(iOS 27.1, *)
private final class JHQuickSearchDrawer: NSObject, UIGestureRecognizerDelegate, UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate {
  private weak var browse: JHNativeBrowse?
  private weak var container: JHBrowseColumns?
  private let scrim = UIControl()
  private let panel = UIView()
  private let table = UITableView(frame: .zero, style: .plain)
  private let header = UILabel()
  private let addButton = UIButton()
  private var headerCenterYConstraint: NSLayoutConstraint?
  private var formPending = false
  private var reordering = false
  private var selecting = false
  private var mounted = false
  private var presented = false
  fileprivate var isOpen: Bool { presented }
  fileprivate func dismissIfOpen() {
    if presented { close() }
  }
  private var dragging = false
  private var revision = 0
  private var progress: CGFloat = 0
  private var gestureStart: CGFloat = 0
  private var animating = false
  private var settleAnimator: UIViewPropertyAnimator?
  private var layoutSize = CGSize.zero
  private var reportedCovered = false
  private var reportedStatusHidden = false
  private var rows: [[String: Any]] = []
  private var pendingRows: [[String: Any]]?

  init(browse: JHNativeBrowse, container: JHBrowseColumns) {
    self.browse = browse
    self.container = container
    super.init()
    for surface in [container.view, panel] {
      let pan = JHDirectionPan(target: self, action: #selector(drag(_:)))
      pan.delegate = self
      pan.maximumNumberOfTouches = 1
      surface?.addGestureRecognizer(pan)
    }
    scrim.backgroundColor = UIColor.black.withAlphaComponent(0.38)
    scrim.addTarget(self, action: #selector(close), for: .touchUpInside)
    panel.backgroundColor = browse.background
    panel.layer.cornerRadius = 20
    panel.clipsToBounds = true
    table.register(JHQuickSearchCell.self, forCellReuseIdentifier: JHQuickSearchCell.reuseIdentifier)
    table.dataSource = self
    table.delegate = self
    table.dragDelegate = self
    table.dropDelegate = self
    table.dragInteractionEnabled = true
    table.backgroundColor = .clear
    table.separatorColor = jhDetailColor(browse.palette["divider"])
    table.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    table.tableFooterView = UIView()
    table.contentInsetAdjustmentBehavior = .never
    table.insetsContentViewsToSafeArea = false
    table.insetsLayoutMarginsFromSafeArea = false
    header.textColor = jhDetailColor(browse.palette["foreground"])
    header.font = .preferredFont(forTextStyle: .headline)
    var add = UIButton.Configuration.glass()
    add.image = UIImage(systemName: "plus")
    add.contentInsets = .zero
    addButton.configuration = add
    addButton.accessibilityLabel = browse.label("addQuickSearch")
    addButton.addAction(UIAction { [weak self] _ in self?.openForm(name: nil) }, for: .touchUpInside)
    [addButton, header, table].forEach {
      panel.addSubview($0)
      $0.translatesAutoresizingMaskIntoConstraints = false
    }
    let centerY = header.centerYAnchor.constraint(equalTo: panel.topAnchor, constant: 48)
    headerCenterYConstraint = centerY
    NSLayoutConstraint.activate([
      centerY,
      addButton.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 14),
      addButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
      addButton.widthAnchor.constraint(equalToConstant: 36),
      addButton.heightAnchor.constraint(equalToConstant: 36),
      header.leadingAnchor.constraint(equalTo: addButton.trailingAnchor, constant: 10),
      header.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -14),
      table.topAnchor.constraint(equalTo: addButton.bottomAnchor, constant: 12),
      table.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
      table.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
      table.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
    ])
    // Pre-warm quick search presets and pre-mount hidden drawer views so first drag never hitches.
    browse.request("quickSearches", [:]) { [weak self] result in
      guard let self, let loaded = result as? [[String: Any]] else { return }
      self.rows = loaded
      if self.mounted && !self.dragging && !self.animating {
        self.table.reloadData()
      }
    }
    DispatchQueue.main.async { [weak self] in
      self?.ensureMounted()
    }
  }

  private var width: CGFloat {
    min(290, (container?.view.bounds.width ?? 360) * 0.83)
  }

  private func ensureMounted() {
    guard !mounted, let container, let browse, let host = browse.drawerHostView,
          container.view.bounds.width > 0, container.view.bounds.height > 0 else { return }
    mounted = true
    scrim.alpha = 0
    scrim.isHidden = true
    scrim.frame = container.view.bounds
    scrim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.view.addSubview(scrim)
    panel.isHidden = true
    panel.accessibilityViewIsModal = true
    header.text = browse.label("quickSearch")
    table.contentInset.bottom = max(16, container.view.safeAreaInsets.bottom)
    host.addSubview(panel)
    layoutPanelRestingFrame()
    panel.layoutIfNeeded()
    table.reloadData()
    applyTransform(0)
  }

  func teardown() {
    settleAnimator?.stopAnimation(true)
    settleAnimator = nil
    reset()
    panel.removeFromSuperview()
    scrim.removeFromSuperview()
    mounted = false
  }

  func reset() {
    settleAnimator?.stopAnimation(true)
    settleAnimator = nil
    panel.isHidden = true
    scrim.isHidden = true
    applyTransform(0)
    presented = false
    dragging = false
    formPending = false
    reordering = false
    selecting = false
    reportedCovered = false
    reportedStatusHidden = false
    pendingRows = nil
    revision += 1
    animating = false
    browse?.drawerDidMove(nil, hideStatus: false)
  }

  func applyTheme() {
    guard let browse else { return }
    panel.backgroundColor = browse.background
    header.textColor = jhDetailColor(browse.palette["foreground"])
    table.separatorColor = jhDetailColor(browse.palette["divider"])
    if mounted && !dragging && !animating {
      table.reloadData()
    }
  }

  func open() {
    guard !animating, !presented else { return }
    prepare()
    settle(open: true)
  }

  @objc private func close() {
    if let animator = settleAnimator, animator.state == .active {
      let tx = panel.layer.presentation()?.affineTransform().tx ?? panel.transform.tx
      animator.stopAnimation(true)
      settleAnimator = nil
      animating = false
      applyTransform(1 - tx / max(1, width))
    }
    settle(open: false, duration: max(0.06, 0.22 * Double(progress)))
  }

  func updateLayout() {
    if !mounted {
      ensureMounted()
      return
    }
    guard let container, layoutSize != container.view.bounds.size else { return }
    layoutPanelRestingFrame()
    applyTransform(presented ? progress : 0)
  }

  private func layoutPanelRestingFrame() {
    guard let container, let host = panel.superview else { return }
    let bounds = container.view.bounds
    layoutSize = bounds.size
    headerCenterYConstraint?.constant = container.navigationHeaderCenterY
    let openRect = host.convert(CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height), from: container.view)
    let saved = panel.transform
    panel.transform = .identity
    panel.frame = openRect
    panel.transform = saved
  }

  private func prepare() {
    guard let container, let browse, let host = browse.drawerHostView else { return }
    ensureMounted()
    presented = true
    revision += 1
    let request = revision
    progress = 0
    reportedCovered = false
    reportedStatusHidden = false
    panel.backgroundColor = browse.background
    header.textColor = jhDetailColor(browse.palette["foreground"])
    table.separatorColor = jhDetailColor(browse.palette["divider"])
    header.text = browse.label("quickSearch")
    table.contentInset.bottom = max(16, container.view.safeAreaInsets.bottom)
    scrim.frame = container.view.bounds
    if scrim.superview === container.view { container.view.bringSubviewToFront(scrim) }
    if panel.superview === host { host.bringSubviewToFront(panel) }
    if layoutSize != container.view.bounds.size {
      layoutPanelRestingFrame()
    }
    scrim.isHidden = false
    panel.isHidden = false
    applyTransform(0)
    browse.request("quickSearches", [:]) { [weak self] result in
      guard let self, self.presented, self.revision == request else { return }
      let updated = result as? [[String: Any]] ?? []
      guard !NSArray(array: self.rows).isEqual(to: updated) else { return }
      if self.dragging || self.animating {
        self.pendingRows = updated
      } else {
        self.rows = updated
        self.table.reloadData()
      }
    }
  }

  private func flushPendingRows() {
    guard !dragging, !animating, let updated = pendingRows else { return }
    pendingRows = nil
    rows = updated
    table.reloadData()
  }

  private func applyTransform(_ amount: CGFloat) {
    progress = min(1, max(0, amount))
    panel.transform = CGAffineTransform(translationX: (1 - progress) * width, y: 0)
    scrim.alpha = progress
  }

  private func position(_ amount: CGFloat) {
    guard let container, presented else { return }
    if layoutSize != container.view.bounds.size { layoutPanelRestingFrame() }
    applyTransform(amount)
    if !animating {
      let shouldCover = progress > 0.05
      if shouldCover != reportedCovered {
        reportedCovered = shouldCover
        // Never mutate status bar mid-drag; keep drag 100% transform/alpha only.
        browse?.drawerDidMove(shouldCover ? container.view.bounds.width - width : nil, hideStatus: reportedStatusHidden)
      }
    }
  }

  private func settle(open: Bool, duration: TimeInterval = 0.22, reportEdge: Bool = true, action: (() -> Void)? = nil) {
    guard presented else { return }
    settleAnimator?.stopAnimation(true)
    settleAnimator = nil
    animating = true
    let request = revision
    if !open, reportEdge, reportedStatusHidden, let container {
      // Restore status bar while panel still covers the rail so vertical rail buttons never jump.
      reportedCovered = true
      reportedStatusHidden = false
      browse?.drawerDidMove(container.view.bounds.width - width, hideStatus: false)
    } else if open, reportEdge, !reportedCovered, let container {
      reportedCovered = true
      browse?.drawerDidMove(container.view.bounds.width - width, hideStatus: reportedStatusHidden)
    }
    let resolvedDuration = UIAccessibility.isReduceMotionEnabled ? 0 : duration
    let animator = UIViewPropertyAnimator(duration: resolvedDuration, timingParameters: UISpringTimingParameters(dampingRatio: 0.94))
    animator.isUserInteractionEnabled = true
    animator.addAnimations {
      self.applyTransform(open ? 1 : 0)
    }
    animator.addCompletion { [weak self] position in
      guard let self, self.revision == request else { return }
      self.settleAnimator = nil
      self.animating = false
      guard position == .end else { return }
      if open {
        if reportEdge, !self.reportedStatusHidden, let container = self.container {
          self.reportedCovered = true
          self.reportedStatusHidden = true
          self.browse?.drawerDidMove(container.view.bounds.width - self.width, hideStatus: true)
        }
        self.flushPendingRows()
      } else {
        self.reset()
      }
      action?()
    }
    settleAnimator = animator
    animator.startAnimation()
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard !formPending, let pan = gestureRecognizer as? JHDirectionPan, let container, let browse,
          let origin = pan.originInWindow else { return false }
    let movement = pan.movementInWindow
    guard abs(movement.x) > abs(movement.y) * 1.2 else { return false }
    if presented { return true }
    let x = container.view.convert(origin, from: container.view.window).x
    let strip = CGFloat((browse.configuration["drawerWidth"] as? NSNumber ?? 36).doubleValue)
    return movement.x < 0 && x >= container.view.bounds.width - strip && (browse.configuration["rightDrawer"] as? Bool != false)
  }

  @objc private func drag(_ pan: JHDirectionPan) {
    let movement = -pan.movementInWindow.x
    switch pan.state {
    case .began:
      dragging = true
      if let animator = settleAnimator {
        let tx = panel.layer.presentation()?.affineTransform().tx ?? panel.transform.tx
        animator.stopAnimation(true)
        settleAnimator = nil
        animating = false
        progress = min(1, max(0, 1 - tx / max(1, width)))
        applyTransform(progress)
      }
      gestureStart = progress
      if !presented { prepare() }
      position(gestureStart + movement / width)
    case .changed:
      position(gestureStart + movement / width)
    case .ended, .cancelled, .failed:
      dragging = false
      if pan.state == .ended { position(gestureStart + movement / width) }
      let velocity = -pan.velocity(in: pan.view).x
      let keepOpen = pan.state == .ended ? (abs(velocity) > 320 ? velocity > 0 : progress >= 0.5) : gestureStart >= 0.5
      settle(open: keepOpen)
    default:
      break
    }
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let entry = rows[indexPath.row]
    let cell = tableView.dequeueReusableCell(withIdentifier: JHQuickSearchCell.reuseIdentifier, for: indexPath) as! JHQuickSearchCell
    let name = entry["name"] as? String
    cell.configure(
      title: (entry["title"] ?? entry["name"]) as? String,
      foreground: jhDetailColor(browse?.palette["foreground"]),
      settingsLabel: browse?.label("updateQuickSearch"),
      onSettings: name.map { key in { [weak self] in self?.openForm(name: key) } }
    )
    return cell
  }

  private func openForm(name: String?) {
    guard presented, !animating, !formPending, !reordering, let browse else { return }
    formPending = true
    let revision = self.revision
    var args: JHNativeBrowse.Packet = [:]
    args["name"] = name
    args["id"] = browse.quickSearchSourceID
    browse.request("quickSearchForm", args) { [weak self, weak browse] response in
      guard let self, let browse, self.revision == revision else { return }
      guard let schema = response as? JHNativeBrowse.Packet else { self.formPending = false; return }
      let remove: ((@escaping (String?) -> Void) -> Void)? = name.map { key in
        { done in self.mutatePreset("deleteQuickSearch", ["name": key], revision: revision, done: done) }
      }
      browse.presentForm(schema, save: { [weak self] title, draft, done in
        var packet: JHNativeBrowse.Packet = ["name": title, "config": draft]
        packet["previousName"] = name
        self?.mutatePreset("saveQuickSearch", packet, revision: revision, done: done)
      }, delete: remove, cancelled: { [weak self] in self?.formPending = false })
    }
  }

  private func mutatePreset(_ method: String, _ packet: JHNativeBrowse.Packet, revision: Int, done: @escaping (String?) -> Void) {
    browse?.request(method, packet) { [weak self] result in
      guard let self, self.revision == revision else { done(nil); return }
      guard let reply = result as? JHNativeBrowse.Packet, let rows = reply["rows"] as? [JHNativeBrowse.Packet] else {
        done(self.browse?.label("retry"))
        return
      }
      if let error = reply["error"] as? String { done(error); return }
      self.rows = rows
      self.table.reloadData()
      self.formPending = false
      done(nil)
    }
  }

  func tableView(_ tableView: UITableView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
    guard !formPending, !reordering, let name = rows[indexPath.row]["name"] as? String else { return [] }
    return [UIDragItem(itemProvider: NSItemProvider(object: name as NSString))]
  }

  func tableView(_ tableView: UITableView, dropSessionDidUpdate session: UIDropSession,
                 withDestinationIndexPath destinationIndexPath: IndexPath?) -> UITableViewDropProposal {
    UITableViewDropProposal(operation: session.localDragSession == nil ? .forbidden : .move, intent: .insertAtDestinationIndexPath)
  }

  func tableView(_ tableView: UITableView, performDropWith coordinator: any UITableViewDropCoordinator) {
    guard !reordering, let item = coordinator.items.first, let index = item.sourceIndexPath,
          let destination = coordinator.destinationIndexPath, let browse, rows.indices.contains(index.row) else { return }
    let target = IndexPath(row: min(rows.count - 1, destination.row), section: 0)
    coordinator.drop(item.dragItem, toRowAt: target)
    guard target != index else { return }
    reordering = true
    let previous = rows
    let request = revision
    tableView.performBatchUpdates {
      let entry = rows.remove(at: index.row)
      rows.insert(entry, at: target.row)
      tableView.moveRow(at: index, to: target)
    }
    browse.request("reorderQuickSearch", ["from": index.row, "to": target.row]) { [weak self] response in
      guard let self, self.revision == request else { return }
      self.reordering = false
      if let updated = response as? [[String: Any]] { self.rows = updated }
      else { self.rows = previous }
      self.table.reloadData()
    }
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard presented, !selecting, !formPending, !reordering, rows.indices.contains(indexPath.row),
          let name = rows[indexPath.row]["name"] as? String else { return }
    selecting = true
    let query = rows[indexPath.row]["query"] as? String ?? ""
    browse?.drawerDidMove(nil, hideStatus: false)
    browse?.showSearchResults(.quickSearch(name: name, query: query))
    settle(open: false, duration: 0.16, reportEdge: false)
  }
}

@available(iOS 27.1, *)
private final class JHRankPeriodBar: UISegmentedControl {
  private let ids: [String]

  init(items: [(id: String, title: String)], selected: String, onSelect: @escaping (String) -> Void) {
    ids = items.map(\.id)
    super.init(items: items.map(\.title))
    setSelected(selected)
    addAction(UIAction { [weak self] _ in
      guard let self, ids.indices.contains(selectedSegmentIndex) else { return }
      onSelect(ids[selectedSegmentIndex])
    }, for: .valueChanged)
  }

  required init?(coder: NSCoder) { nil }

  func setSelected(_ id: String) {
    if let index = ids.firstIndex(of: id), index != selectedSegmentIndex { selectedSegmentIndex = index }
  }
}

@available(iOS 27.1, *)
private final class JHBrowseHomeShelves: UIView {
  static let height: CGFloat = 376
  private static let decodeQueue = DispatchQueue(label: "jhentai.home.shelf.cover", qos: .userInitiated)
  private weak var browse: JHNativeBrowse?
  private let listId: String
  private let stack = UIStackView()
  private var rows: [String: UIStackView] = [:]
  private var latestLabel: UILabel?
  private var coverViews: [UIImageView] = []
  private var titleLabels: [UILabel] = []
  private var revision = 0

  init(browse: JHNativeBrowse, listId: String) {
    self.browse = browse
    self.listId = listId
    super.init(frame: .zero)
    stack.axis = .vertical
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
    ])
    for section in ["ranklist", "popular"] {
      var configuration = UIButton.Configuration.plain()
      configuration.title = browse.label(section)
      configuration.image = UIImage(systemName: section == "ranklist" ? "chart.bar.fill" : "flame.fill")
      configuration.imagePadding = 6
      configuration.contentInsets = .zero
      let heading = UIButton(configuration: configuration, primaryAction: UIAction { [weak browse] _ in browse?.openSection(section) })
      heading.contentHorizontalAlignment = .leading
      heading.heightAnchor.constraint(equalToConstant: 26).isActive = true
      stack.addArrangedSubview(heading)
      let scroll = UIScrollView()
      scroll.contentInsetAdjustmentBehavior = .never
      scroll.showsHorizontalScrollIndicator = false
      scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
      stack.addArrangedSubview(scroll)
      let row = UIStackView()
      row.spacing = 8
      row.translatesAutoresizingMaskIntoConstraints = false
      scroll.addSubview(row)
      NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
        row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
        row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
        row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
        row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
      ])
      rows[section] = row
    }
    let latest = UILabel()
    latest.font = .preferredFont(forTextStyle: .headline)
    latest.text = browse.label("latest")
    latest.textColor = jhDetailColor(browse.palette["foreground"])
    latest.accessibilityTraits.insert(.header)
    latest.heightAnchor.constraint(equalToConstant: 26).isActive = true
    latestLabel = latest
    stack.addArrangedSubview(latest)
    tintColor = jhDetailColor(browse.palette["accent"])
  }

  required init?(coder: NSCoder) { nil }

  func applyTheme() {
    guard let browse else { return }
    tintColor = jhDetailColor(browse.palette["accent"])
    let foreground = jhDetailColor(browse.palette["foreground"])
    let fill = jhDetailColor(browse.palette["coverFill"])
    latestLabel?.textColor = foreground
    coverViews = coverViews.filter { $0.superview != nil }
    titleLabels = titleLabels.filter { $0.superview != nil }
    coverViews.forEach { $0.backgroundColor = fill }
    titleLabels.forEach { $0.textColor = foreground }
  }

  func setTrailingClearance(_ width: CGFloat) {
    for row in rows.values {
      guard let scroll = row.superview as? UIScrollView, scroll.contentInset.right != width else { continue }
      scroll.contentInset.right = width
    }
  }

  func reload() {
    revision += 1
    let request = revision
    coverViews = []
    titleLabels = []
    for (section, row) in rows {
      if row.arrangedSubviews.isEmpty {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        row.addArrangedSubview(spinner)
      }
      browse?.request("homeShelf", ["id": listId, "section": section]) { [weak self, weak row] result in
        guard let self, let row, self.revision == request else { return }
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let cards = result as? [[String: Any]], !cards.isEmpty else {
          if result is FlutterError {
            let retry = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.reload() })
            retry.setTitle(self.browse?.label("retry"), for: .normal)
            row.addArrangedSubview(retry)
          } else {
            let empty = UILabel()
            empty.text = self.browse?.label("noData")
            row.addArrangedSubview(empty)
          }
          return
        }
        for card in cards { self.addCard(card, to: row) }
      }
    }
  }

  private func addCard(_ card: [String: Any], to row: UIStackView) {
    guard let browse, let url = card["id"] as? String else { return }
    let title = card["title"] as? String
    let image = UIImageView()
    image.contentMode = .scaleAspectFill
    image.clipsToBounds = true
    image.backgroundColor = jhDetailColor(browse.palette["coverFill"])
    image.layer.cornerRadius = 8
    coverViews.append(image)
    let label = UILabel()
    label.font = .preferredFont(forTextStyle: .caption2)
    label.textColor = jhDetailColor(browse.palette["foreground"])
    label.text = title
    label.numberOfLines = 2
    titleLabels.append(label)
    let content = UIStackView(arrangedSubviews: [image, label])
    content.axis = .vertical
    content.spacing = 3
    content.translatesAutoresizingMaskIntoConstraints = false
    content.isUserInteractionEnabled = false
    let button = UIButton(type: .custom, primaryAction: UIAction { [weak browse, weak image, listId] _ in
      browse?.showDetail(from: listId, url: url, cover: nil, title: title, source: { [weak image] in image })
    })
    button.accessibilityLabel = title
    button.addSubview(content)
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: 104),
      content.leadingAnchor.constraint(equalTo: button.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: button.trailingAnchor),
      content.topAnchor.constraint(equalTo: button.topAnchor),
      content.bottomAnchor.constraint(lessThanOrEqualTo: button.bottomAnchor),
      image.heightAnchor.constraint(equalToConstant: 98),
    ])
    row.addArrangedSubview(button)
    if card["cover"] is String {
      browse.request("image", ["id": listId, "source": url]) { [weak image] payload in
        guard let bytes = (payload as? FlutterStandardTypedData)?.data else { return }
        Self.decodeQueue.async {
          let decoded = UIImage(data: bytes)?.preparingForDisplay() ?? UIImage(data: bytes)
          DispatchQueue.main.async {
            guard let image, let decoded else { return }
            image.image = decoded
            if !UIAccessibility.isReduceMotionEnabled {
              let fade = CABasicAnimation(keyPath: "opacity")
              fade.fromValue = 0
              fade.toValue = 1
              fade.duration = 0.16
              fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
              image.layer.add(fade, forKey: "firstThumbnailAppearance")
            }
          }
        }
      }
    }
  }
}

@available(iOS 27.1, *)
private final class JHBrowseSettingsPage: UIViewController, UITableViewDataSource, UITableViewDelegate {
  private weak var browse: JHNativeBrowse?
  private let table = UITableView(frame: .zero, style: .plain)
  private var rows: [JHNativeBrowse.Packet] = []
  private var trailingClearance: CGFloat = 16

  init(browse: JHNativeBrowse) {
    self.browse = browse
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    guard let browse else { return }
    title = browse.label("setting")
    rows = browse.settingRows
    table.register(JHSettingRowCell.self, forCellReuseIdentifier: "sectionRow")
    table.dataSource = self
    table.delegate = self
    table.rowHeight = 56
    table.estimatedRowHeight = 56
    table.sectionHeaderTopPadding = 0
    table.separatorStyle = .none
    table.insetsContentViewsToSafeArea = false
    table.insetsLayoutMarginsFromSafeArea = false
    table.cellLayoutMarginsFollowReadableWidth = false
    table.contentInsetAdjustmentBehavior = .never
    table.automaticallyAdjustsScrollIndicatorInsets = false
    table.bottomEdgeEffect.isHidden = true
    view.addSubview(table)
    applyTheme()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    table.frame = view.bounds
    guard let browse else { return }
    let insets = browse.contentInsets(in: view)
    let headerHeight = max(0, browse.sectionTitleCenterY - 22) + 44
    let railClearance = jhSettingsRailBottom(in: view, trailing: insets.right)
    let bottom = max(insets.bottom, railClearance) + 16
    let targetInset = UIEdgeInsets(top: headerHeight + 12, left: 0, bottom: bottom, right: 0)
    if table.contentInset != targetInset {
      let atTop = table.contentOffset.y <= -table.contentInset.top + 1
      table.contentInset = targetInset
      table.verticalScrollIndicatorInsets = UIEdgeInsets(top: headerHeight + 12, left: 0, bottom: bottom, right: 0)
      if atTop { table.contentOffset.y = -targetInset.top }
    }
    let trailing = max(16, insets.right)
    if abs(trailingClearance - trailing) > 0.5 {
      trailingClearance = trailing
      table.reloadData()
    }
  }

  fileprivate func installSoftHeader(on header: UIView) {
    setContentScrollView(table, for: .top)
    table.topEdgeEffect.isHidden = false
    jhInstallSoftEdge(on: header, for: table)
  }

  fileprivate func scrollToTop() {
    table.setContentOffset(CGPoint(x: 0, y: -table.contentInset.top), animated: !UIAccessibility.isReduceMotionEnabled)
  }

  fileprivate func reloadRows() {
    guard let browse, isViewLoaded else { return }
    rows = browse.settingRows
    table.reloadData()
  }

  fileprivate func applyTheme() {
    guard let browse, isViewLoaded else { return }
    view.backgroundColor = browse.background
    table.backgroundColor = browse.background
    table.reloadData()
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "sectionRow", for: indexPath) as! JHSettingRowCell
    let row = rows[indexPath.row]
    let foreground = jhDetailColor(browse?.palette["foreground"]) ?? .label
    let secondary = jhDetailColor(browse?.palette["secondary"]) ?? .secondaryLabel
    cell.configure(
      row: row,
      foreground: foreground,
      secondary: secondary,
      fontSize: 16,
      trailingInset: trailingClearance
    )
    cell.accessibilityIdentifier = row["id"] as? String
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    let row = rows[indexPath.row]
    guard let route = row["id"] as? String else { return }
    let subpageTitle = (row["subpageTitle"] as? String) ?? (row["title"] as? String) ?? ""
    browse?.openSettingSubpage(route, title: subpageTitle)
  }
}

@available(iOS 27.1, *)
private final class JHBrowseSettingSubpage: UIViewController, UITableViewDataSource, UITableViewDelegate {
  let id = UUID().uuidString
  let route: String
  let isNested: Bool
  private weak var browse: JHNativeBrowse?
  private let table = UITableView(frame: .zero, style: .plain)
  private var rows: [[String: Any]] = []
  private var choiceIcon: Any?
  private var rightClearance: CGFloat = 0

  init(browse: JHNativeBrowse, route: String, initialTitle: String, isNested: Bool = false) {
    self.browse = browse
    self.route = route
    self.isNested = isNested
    super.init(nibName: nil, bundle: nil)
    title = initialTitle
  }

  required init?(coder: NSCoder) { nil }

  deinit {
    let browse = self.browse
    let id = self.id
    DispatchQueue.main.async {
      browse?.closeSettingSubpage(id)
    }
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    table.register(JHNativeMenuCell.self, forCellReuseIdentifier: "command")
    table.dataSource = self
    table.delegate = self
    table.rowHeight = UITableView.automaticDimension
    table.estimatedRowHeight = 56
    table.sectionHeaderTopPadding = 0
    table.separatorStyle = .none
    table.insetsContentViewsToSafeArea = false
    table.insetsLayoutMarginsFromSafeArea = false
    table.cellLayoutMarginsFollowReadableWidth = false
    table.contentInsetAdjustmentBehavior = .never
    table.automaticallyAdjustsScrollIndicatorInsets = false
    table.bottomEdgeEffect.isHidden = true
    view.addSubview(table)
    applyTheme()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    table.frame = view.bounds
    guard let browse else { return }
    let insets = browse.contentInsets(in: view)
    let headerHeight = max(insets.top, max(0, browse.sectionTitleCenterY - 22) + 44)
    let railClearance = jhSettingsRailBottom(in: view, trailing: insets.right)
    let bottom = max(insets.bottom, railClearance) + 16
    let targetInset = UIEdgeInsets(top: headerHeight + 12, left: 0, bottom: bottom, right: 0)
    if table.contentInset != targetInset {
      let atTop = table.contentOffset.y <= -table.contentInset.top + 1
      table.contentInset = targetInset
      table.verticalScrollIndicatorInsets = UIEdgeInsets(top: headerHeight + 12, left: 0, bottom: bottom, right: 0)
      if atTop { table.contentOffset.y = -targetInset.top }
    }
    if abs(rightClearance - insets.right) > 0.5 {
      rightClearance = insets.right
      table.reloadData()
    }
  }

  fileprivate func installSoftHeader(on header: UIView) {
    setContentScrollView(table, for: .top)
    table.topEdgeEffect.isHidden = false
    jhInstallSoftEdge(on: header, for: table)
  }

  fileprivate func scrollToTop() {
    table.setContentOffset(CGPoint(x: 0, y: -table.contentInset.top), animated: !UIAccessibility.isReduceMotionEnabled)
  }

  fileprivate func applyRows(_ packet: JHNativeBrowse.Packet) {
    if let nextTitle = packet["title"] as? String, !nextTitle.isEmpty, nextTitle != title {
      title = nextTitle
    }
    if let icon = packet["choiceIcon"] {
      choiceIcon = icon
    }
    rows = packet["rows"] as? [[String: Any]] ?? []
    if isViewLoaded {
      table.reloadData()
    }
  }

  fileprivate func applyTheme() {
    guard let browse, isViewLoaded else { return }
    view.backgroundColor = browse.background
    table.backgroundColor = browse.background
    table.reloadData()
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let row = rows[indexPath.row]
    let cell = tableView.dequeueReusableCell(withIdentifier: "command", for: indexPath) as! JHNativeMenuCell
    let foreground = jhDetailColor(browse?.palette["foreground"]) ?? .label
    let secondary = jhDetailColor(browse?.palette["secondary"]) ?? .secondaryLabel
    let accent = jhDetailColor(browse?.palette["accent"])
    let config = jhBuildMenuRowConfig(row: row, foreground: foreground, secondary: secondary)
    cell.accessibilityIdentifier = row["id"] as? String
    let control = jhBuildMenuRowControl(
      row: row,
      accent: accent,
      secondary: secondary,
      choiceIcon: choiceIcon
    ) { [weak self] action in
      guard let self else { return }
      self.browse?.sendSettingSubpageAction(self.id, action: action)
    }
    let trailingIcon = jhToolbarImage(["icon": row["trailingIcon"] as Any], size: 24)
    let decoration: UIImageView? = trailingIcon.map { image in
      let view = UIImageView(image: image)
      view.tintColor = secondary
      view.isAccessibilityElement = false
      return view
    }
    cell.install(config, trailing: control ?? decoration, rightClearance: rightClearance, availableWidth: table.bounds.width)
    cell.selectionStyle = control == nil && row["selectable"] as? Bool != false ? .default : .none
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    let row = rows[indexPath.row]
    guard row["selectable"] as? Bool != false, row["isOn"] == nil, row["choices"] == nil,
          let actionId = row["id"] as? String else { return }
    browse?.sendSettingSubpageAction(id, action: actionId)
  }

  func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                 point: CGPoint) -> UIContextMenuConfiguration? {
    let row = rows[indexPath.row]
    guard row["destructiveAction"] as? Bool == true, let actionId = row["id"] as? String else { return nil }
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
      UIMenu(children: [UIAction(title: row["title"] as? String ?? "", image: UIImage(systemName: "trash.fill"),
                                  attributes: .destructive) { [weak self] _ in
        guard let self else { return }
        self.browse?.sendSettingSubpageAction(self.id, action: "\(actionId):destructive")
      }])
    }
  }
}
