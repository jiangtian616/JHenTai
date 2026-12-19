import CoreText
import Flutter
import ImageIO
import UIKit

@available(iOS 26.0, *)
final class JHSoftDetailFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    JHSoftDetailSurface(frame: frame, data: args as? [String: Any] ?? [:],
      connection: JHGallerySurfaceConnection(name: "jhentai/soft_detail/\(id)", messenger: messenger))
  }
}

@available(iOS 26.0, *)
final class JHSoftDetailSurface: UIView, FlutterPlatformView, UICollectionViewDelegate {
  private static let contentMargin: CGFloat = 16
  private typealias Packet = [String: Any]
  private enum Section: Int, CaseIterable { case description, actions, tags, comments, thumbnails, loading }

  private let connection: JHGallerySurfaceConnection

  func scrollToTop() {
    grid.setContentOffset(CGPoint(x: 0, y: -grid.adjustedContentInset.top), animated: !UIAccessibility.isReduceMotionEnabled)
  }

  func installSoftHeader(on header: UIView) {
    grid.topEdgeEffect.isHidden = false
    jhInstallSoftEdge(on: header, for: grid)
  }
  private var data: Packet = [:]
  private var tagGroups: [Packet] = []
  private let header = JHDetailTitle()
  private let refresh = UIRefreshControl()
  private let viewportInsets = JHScrollViewportInsets()
  private var refreshFinishedWhileDragging = false
  private let imageCache = NSCache<NSString, UIImage>()
  private var presentedThumbnails = Set<String>()
  private let imageQueue = DispatchQueue(label: "jhentai.detail.images", qos: .userInitiated)
  private var imageRequests: [String: [(UIImage?) -> Void]] = [:]
  private var lastCoverOffset: CGFloat = 0
  private var lastReturn = false
  private var movingTowardTop = false
  private var publishedDirection = false
  private var directionOffset: CGFloat = 0
  private var nearEndRequest = false
  private var applyingSnapshot = false
  private var pendingPacket: Packet?
  private var pendingGeometry = false
  private var paginationScheduled = false
  private var lastWidth: CGFloat = 0
  private var lastTagWidth: CGFloat = 0
  private var clientReady = false
  private var coverReady = false
  private var coverInFlight = false
  private weak var detailCover: JHDetailImage?
  private weak var coverHeightConstraint: NSLayoutConstraint?
  private var measuredCoverRatio: CGFloat?
  private var coverPreview: UIImage?
  private var displayedCover: UIImage?
  private weak var actionScroll: JHDetailHorizontalScrollView?
  private weak var commentScroll: JHDetailHorizontalScrollView?
  private var commentOffset: CGFloat = 0
  private var actionOffset: CGFloat = 0
  private var initialVerticalOffset: CGFloat = 0
  private var initialActionOffset: CGFloat = 0
  private var initialCommentOffset: CGFloat = 0
  private lazy var singleMotion = JHSingleMotionObserver(
    onStart: { [weak self] in
      guard let self else { return }
      self.initialVerticalOffset = self.grid.contentOffset.y
      self.initialActionOffset = self.actionScroll?.contentOffset.x ?? 0
      self.initialCommentOffset = self.commentScroll?.contentOffset.x ?? 0
    },
    onMotion: { [weak self] origin, delta in self?.applySingleMotion(from: origin, delta: delta) }
  )
  private lazy var backSwipe = JHSurfaceBackSwipe(
    excludes: { [weak self] point in
      guard let self, let scroll = self.horizontalScroll(at: point) else { return false }
      let rtl = scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft
      if rtl {
        return scroll.contentOffset.x < max(0, scroll.contentSize.width - scroll.bounds.width) - 0.5
      }
      return scroll.contentOffset.x > 0.5
    },
    onEvent: { [weak self] method, value in
      self?.connection.send(method, arguments: value)
    }
  )

  private lazy var grid: UICollectionView = {
    let configuration = UICollectionViewCompositionalLayoutConfiguration()
    // The Flutter window already supplies clearance for the Duo's outer rail.
    configuration.contentInsetsReference = .none
    let layout = UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
      self?.sectionLayout(index, width: environment.container.effectiveContentSize.width)
    }, configuration: configuration)
    let list = JHDetailCollectionView(frame: .zero, collectionViewLayout: layout)
    list.register(JHDetailCell.self, forCellWithReuseIdentifier: "detail")
    list.delegate = self
    list.alwaysBounceVertical = true
    list.isDirectionalLockEnabled = true
    list.contentInsetAdjustmentBehavior = .never
    list.automaticallyAdjustsScrollIndicatorInsets = false
    list.refreshControl = refresh
    return list
  }()

  private lazy var sections = UICollectionViewDiffableDataSource<Section, IndexPath>(collectionView: grid) {
    [weak self] collectionView, indexPath, item in
    self?.makeCell(collectionView, at: indexPath, item: item)
  }

  init(frame: CGRect = .zero, data: [String: Any], connection: JHGallerySurfaceConnection) {
    self.connection = connection
    if let bytes = (data["coverPreview"] as? FlutterStandardTypedData)?.data {
      coverPreview = UIImage(data: bytes)?.preparingForDisplay()
    }
    super.init(frame: frame)
    addSubview(grid)
    addSubview(header)
    addGestureRecognizer(backSwipe.recognizer)
    addGestureRecognizer(singleMotion)
    grid.panGestureRecognizer.require(toFail: backSwipe.recognizer)
    header.installSoftEdge(for: grid)
    registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: Self, _) in
      view.updateCollection(previous: view.data, geometryChanged: true)
    }
    imageCache.totalCostLimit = 32 * 1024 * 1024
    refresh.addTarget(self, action: #selector(refreshRequested), for: .valueChanged)
    connection.receive { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "configure":
        if let data = call.arguments as? Packet { self.display(data) }
      case "scrollToTop":
        self.grid.setContentOffset(CGPoint(x: 0, y: -self.grid.adjustedContentInset.top), animated: !UIAccessibility.isReduceMotionEnabled)
      case "heroCover":
        self.coverInFlight = call.arguments as? Bool == true
        self.detailCover?.alpha = self.coverInFlight ? 0 : 1
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
    if connection.isLocal { display(data) } else { configure(data) }
  }

  required init?(coder: NSCoder) { nil }
  deinit { connection.receive(nil) }
  func view() -> UIView { self }

  private var bodyRight: CGFloat { number("bodyRight") }
  private var thumbs: [Packet] { data["thumbs"] as? [Packet] ?? [] }
  private var comments: [Packet] { data["comments"] as? [Packet] ?? [] }
  private var loading: Bool { data["loading"] as? Bool == true }
  private var commentHeight: CGFloat {
    number("commentHeight") + max(0, UIFontMetrics(forTextStyle: .body).scaledValue(for: 70) - 70)
  }
  private var foreground: UIColor { color(data["foreground"]) ?? .label }
  private var secondary: UIColor { color(data["secondary"]) ?? .secondaryLabel }
  private var accent: UIColor { color(data["accent"]) ?? .tintColor }
  private var surface: UIColor { color(data["surface"]) ?? .secondarySystemBackground }

  private func number(_ key: String) -> CGFloat { CGFloat(truncating: data[key] as? NSNumber ?? 0) }

  func display(_ packet: [String: Any]) {
    // Keep the data backing the cells stable while UIKit commits its snapshot.
    if applyingSnapshot {
      pendingPacket = packet
      return
    }
    let first = !clientReady
    clientReady = true
    configure(packet, force: first)
  }

  private func configure(_ next: Packet, force: Bool = false) {
    guard force || !NSDictionary(dictionary: data).isEqual(to: next) else { return }
    let previous = data
    let wasLoading = loading
    let oldPage = data["thumbnailPage"] as? Int
    let oldError = data["thumbnailError"] as? String
    if previous["cover"] as? String != next["cover"] as? String {
      measuredCoverRatio = nil
      displayedCover = nil
    }
    data = next
    backSwipe.recognizer.isEnabled = next["swipeBack"] as? Bool == true
    overrideUserInterfaceStyle = data["dark"] as? Bool == true ? .dark : .light
    let background = color(data["background"]) ?? .systemBackground
    backgroundColor = background
    grid.backgroundColor = background
    if wasLoading, !loading, refresh.isRefreshing {
      if grid.isDragging {
        refreshFinishedWhileDragging = true
      } else {
        refresh.endRefreshing()
      }
    }
    if oldPage != data["thumbnailPage"] as? Int || oldError != data["thumbnailError"] as? String || (wasLoading && !loading) {
      nearEndRequest = false
    }
    header.isHidden = data["hideTitleBar"] as? Bool == true
    header.apply(data, foreground: foreground) { [weak self] in self?.dispatch($0) }
    setNeedsLayout()
    if clientReady {
      updateCollection(previous: force ? [:] : previous,
                       geometryChanged: force || changed(["bodyRight", "columns", "commentHeight", "commentHeadingHeight"], from: previous))
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    grid.frame = bounds
    let height = max(1, number("height"))
    header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
    let bottom = number("bodyBottom")
    viewportInsets.apply(UIEdgeInsets(top: height, left: 0, bottom: bottom + 16, right: 0),
                         indicators: UIEdgeInsets(top: height, left: 0, bottom: bottom, right: 0), to: grid)
    if clientReady, lastWidth != bounds.width {
      lastWidth = bounds.width
      updateCollection(previous: data, geometryChanged: true)
    }
    publishScroll()
  }

  private func changed(_ keys: [String], from previous: Packet) -> Bool {
    !NSDictionary(dictionary: previous.filter { keys.contains($0.key) }).isEqual(to: data.filter { keys.contains($0.key) })
  }

  private func updateCollection(previous: Packet, geometryChanged: Bool) {
    if applyingSnapshot {
      pendingGeometry = pendingGeometry || geometryChanged
      return
    }
    let oldGroups = tagGroups
    let tagAvailableWidth = max(100, bounds.width - Self.contentMargin - max(Self.contentMargin, bodyRight))
    let tagWidthChanged = abs(tagAvailableWidth - lastTagWidth) > 0.5
    if geometryChanged || changed(["tags", "bodyRight"], from: previous) || tagWidthChanged {
      lastTagWidth = tagAvailableWidth
      tagGroups = data["tags"] as? [Packet] ?? []
    }
    let restyle = changed(["dark", "foreground", "secondary", "accent", "divider", "surface"], from: previous)
    let changes: [Section: Bool] = [
      .description: changed(["title", "subtitle", "uploader", "metadataLabel", "cover", "coverRatio", "summaryColumns",
                             "rating", "ratingText", "category", "categoryColor", "newVersion", "copyright"], from: previous),
      .actions: changed(["actions", "actionWidth"], from: previous) || changed(["bodyRight"], from: previous),
      .tags: geometryChanged || tagWidthChanged || changed(["bodyRight", "tagContextMenu"], from: previous),
      .comments: changed(["comments", "commentsLabel", "commentWidth", "commentHeight", "commentBackground", "bodyRight"], from: previous),
      .loading: changed(["loading", "error", "thumbnailLoading", "thumbnailError"], from: previous),
    ]
    let old = sections.snapshot()
    let oldThumbs = previous["thumbs"] as? [Packet] ?? []
    let thumbsChanged = changed(["thumbs"], from: previous)
    var snapshot = NSDiffableDataSourceSnapshot<Section, IndexPath>()
    snapshot.appendSections(Section.allCases)
    var reload: [IndexPath] = []
    for section in Section.allCases {
      let items = (0..<itemCount(section)).map { IndexPath(item: $0, section: section.rawValue) }
      snapshot.appendItems(items, toSection: section)
      guard old.sectionIdentifiers.contains(section) else { continue }
      let common = items.prefix(old.numberOfItems(inSection: section))
      if restyle || changes[section] == true {
        reload.append(contentsOf: common)
      } else if section == .tags {
        reload.append(contentsOf: common.filter { !NSDictionary(dictionary: oldGroups[$0.item]).isEqual(to: tagGroups[$0.item]) })
      } else if section == .thumbnails && thumbsChanged {
        reload.append(contentsOf: common.filter { !NSDictionary(dictionary: oldThumbs[$0.item]).isEqual(to: thumbs[$0.item]) })
      }
    }
    applyingSnapshot = true
    if geometryChanged || tagWidthChanged { grid.collectionViewLayout.invalidateLayout() }
    guard snapshot.itemIdentifiers != old.itemIdentifiers || !reload.isEmpty || old.sectionIdentifiers.isEmpty else {
      applyingSnapshot = false
      if pendingPacket != nil || pendingGeometry { finishSnapshotLater() }
      return
    }
    snapshot.reloadItems(reload)
    sections.apply(snapshot, animatingDifferences: false) { [weak self] in
      self?.finishSnapshotLater()
    }
  }

  private func finishSnapshotLater() {
    // An apply completion may itself run inside UIKit's diffing queue.
    applyingSnapshot = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.applyingSnapshot = false
      if let packet = self.pendingPacket {
        self.pendingPacket = nil
        self.display(packet)
      }
      if !self.applyingSnapshot && self.pendingGeometry {
        self.pendingGeometry = false
        self.updateCollection(previous: self.data, geometryChanged: true)
      }
      self.schedulePagination()
    }
  }

  private func sectionLayout(_ index: Int, width: CGFloat) -> NSCollectionLayoutSection {
    let section = Section(rawValue: index)!
    let side = Self.contentMargin
    let trailing = max(side, bodyRight)
    if section == .thumbnails {
      let available = max(1, width - trailing - side)
      let count = min(10, max(1, (data["columns"] as? Int ?? 0) > 0 ? Int(number("columns")) : Int(ceil(available / 150))))
      let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(count)), heightDimension: .absolute(200))
      let item = NSCollectionLayoutItem(layoutSize: size)
      let group = NSCollectionLayoutGroup.horizontal(
        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(200)),
        repeatingSubitem: item, count: count
      )
      group.interItemSpacing = .fixed(6)
      let layout = NSCollectionLayoutSection(group: group)
      layout.interGroupSpacing = 18
      layout.contentInsets = NSDirectionalEdgeInsets(top: thumbs.isEmpty ? 0 : 20, leading: side, bottom: 0, trailing: trailing)
      return layout
    }

    let height: NSCollectionLayoutDimension
    switch section {
    case .description: height = .estimated(resolvedCoverHeight() + 16)
    case .actions: height = .absolute(107)
    case .tags: height = .estimated(33)
    case .comments: height = .absolute(number("commentHeadingHeight") + (comments.isEmpty ? 0 : commentHeight))
    case .loading: height = .estimated(40)
    case .thumbnails: preconditionFailure("The grid handles thumbnail layout")
    }
    let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
    let item = NSCollectionLayoutItem(layoutSize: size)
    let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
    let layout = NSCollectionLayoutSection(group: group)
    let horizontal = section == .actions || section == .comments
    layout.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: horizontal ? 0 : side, bottom: 0, trailing: horizontal ? 0 : trailing)
    return layout
  }

  private func itemCount(_ section: Section) -> Int {
    switch section {
    case .description, .actions: return 1
    case .tags: return tagGroups.count
    case .comments: return data["commentsLabel"] is String ? 1 : 0
    case .thumbnails: return thumbs.count
    case .loading:
      return loading || data["error"] is String || data["thumbnailError"] is String || data["thumbnailLoading"] as? Bool == true ? 1 : 0
    }
  }

  private func makeCell(_ collectionView: UICollectionView, at indexPath: IndexPath, item: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "detail", for: indexPath) as! JHDetailCell
    switch Section(rawValue: item.section)! {
    case .description: cell.install(makeDescription())
    case .actions: cell.install(makeActions())
    case .tags: cell.install(makeTagGroup(tagGroups[item.item]))
    case .comments: cell.install(makeComments())
    case .thumbnails: cell.install(makeThumbnail(thumbs[item.item], index: item.item))
    case .loading: cell.install(makeLoading())
    }
    return cell
  }

  @objc private func refreshRequested() {
    dispatch("refresh")
  }

  private func applySingleMotion(from point: CGPoint, delta: CGPoint) {
    if abs(delta.y) >= abs(delta.x) {
      if abs(grid.contentOffset.y - initialVerticalOffset) < 1 {
        movingTowardTop = delta.y > 0
      }
      jhApplySingleMotion(to: grid, start: initialVerticalOffset, delta: delta.y, horizontal: false)
    } else if let scroll = horizontalScroll(at: point), point.x > 20 {
      let start = scroll === actionScroll ? initialActionOffset : initialCommentOffset
      jhApplySingleMotion(to: scroll, start: start, delta: delta.x, horizontal: true)
    }
  }

  private func horizontalScroll(at point: CGPoint) -> UIScrollView? {
    [actionScroll, commentScroll].compactMap { $0 }.first { scroll in
      scroll.window != nil && scroll.bounds.contains(convert(point, to: scroll))
    }
  }

  private func dispatch(_ id: String) {
    guard !singleMotion.suppressesTaps || id == "refresh" || id == "nextThumbnails" else { return }
    connection.send("action", arguments: id)
  }

  private func caption(_ text: String, size: CGFloat = 13, color: UIColor? = nil, lines: Int = 1, weight: UIFont.Weight = .regular) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: size, weight: weight))
    label.adjustsFontForContentSizeCategory = true
    label.textColor = color ?? foreground
    label.numberOfLines = lines
    label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byCharWrapping
    return label
  }

  private func vertical(_ views: [UIView], spacing: CGFloat) -> UIStackView {
    let stack = UIStackView(arrangedSubviews: views)
    stack.axis = .vertical
    stack.spacing = spacing
    return stack
  }

  private func textButton(_ title: String, action id: String) -> UIButton {
    var config = UIButton.Configuration.plain()
    config.title = title
    config.titleLineBreakMode = .byTruncatingTail
    config.baseForegroundColor = accent
    config.contentInsets = .zero
    let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.dispatch(id) })
    button.contentHorizontalAlignment = .leading
    return button
  }

  private func resolvedCoverHeight() -> CGFloat {
    let rawWidth = number("coverWidth")
    let rawHeight = number("coverHeight")
    let width = max(1, rawWidth > 0 ? rawWidth : 140)
    let maxHeight = max(72, rawHeight > 0 ? rawHeight : 200)
    let ratio: CGFloat? =
      measuredCoverRatio
      ?? (displayedCover ?? coverPreview).flatMap { $0.size.width > 0 ? $0.size.height / $0.size.width : nil }
      ?? (data["coverRatio"] as? NSNumber).map { CGFloat(truncating: $0) }.flatMap { $0 > 0 ? $0 : nil }
    guard let ratio else { return maxHeight }
    return min(maxHeight, max(72, (width * ratio).rounded()))
  }

  private func updateCoverHeight(for image: UIImage, relayout: Bool) {
    guard image.size.width > 0, image.size.height > 0 else { return }
    measuredCoverRatio = image.size.height / image.size.width
    let target = resolvedCoverHeight()
    guard let constraint = coverHeightConstraint, abs(constraint.constant - target) > 0.5 else { return }
    constraint.constant = target
    guard relayout, grid.window != nil else { return }
    UIView.performWithoutAnimation {
      grid.collectionViewLayout.invalidateLayout()
      grid.layoutIfNeeded()
    }
  }

  private func makeDescription() -> UIView {
    let title = caption(data["title"] as? String ?? "", size: 15, lines: 4)
    title.isAccessibilityElement = true
    let infoTop = vertical([title], spacing: 4)
    if let subtitle = data["subtitle"] as? String, !subtitle.isEmpty {
      infoTop.addArrangedSubview(caption(subtitle, size: 12, color: secondary, lines: 2))
    }
    if let uploader = data["uploader"] as? String, !uploader.isEmpty {
      infoTop.addArrangedSubview(textButton(uploader, action: "uploader"))
    }
    if let newer = data["newVersion"] as? String { infoTop.addArrangedSubview(textButton(newer, action: "newVersion")) }
    if let copyright = data["copyright"] as? String { infoTop.addArrangedSubview(caption(copyright, color: secondary, lines: 2)) }
    if let last = infoTop.arrangedSubviews.last {
      infoTop.setCustomSpacing(8, after: last)
    }
    let summary = makeSummary()
    if let label = data["metadataLabel"] as? String {
      let detail = UIButton(type: .system, primaryAction: UIAction { [weak self] _ in self?.dispatch("metadata") })
      detail.accessibilityLabel = label
      detail.accessibilityValue = summary.accessibilityLabel
      summary.translatesAutoresizingMaskIntoConstraints = false
      summary.isUserInteractionEnabled = false
      detail.addSubview(summary)
      NSLayoutConstraint.activate([
        summary.leadingAnchor.constraint(equalTo: detail.leadingAnchor), summary.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
        summary.topAnchor.constraint(equalTo: detail.topAnchor), summary.bottomAnchor.constraint(equalTo: detail.bottomAnchor),
      ])
      infoTop.addArrangedSubview(detail)
    } else {
      infoTop.addArrangedSubview(summary)
    }
    for subview in infoTop.arrangedSubviews {
      subview.setContentHuggingPriority(.required, for: .vertical)
      subview.setContentCompressionResistancePriority(.required, for: .vertical)
    }
    infoTop.setContentHuggingPriority(.required, for: .vertical)
    infoTop.setContentCompressionResistancePriority(.required, for: .vertical)
    let hugInfoTop = infoTop.heightAnchor.constraint(equalToConstant: 0)
    hugInfoTop.priority = UILayoutPriority(260)
    hugInfoTop.isActive = true

    let ratingAndCategory = makeRatingAndCategory()
    ratingAndCategory.setContentHuggingPriority(.required, for: .vertical)
    ratingAndCategory.setContentCompressionResistancePriority(.required, for: .vertical)

    let cover = JHDetailImage(topAligned: true, cornerRadius: 8)
    detailCover = cover
    cover.alpha = coverInFlight ? 0 : 1
    cover.onCoverLayout = { [weak self, weak cover] in
      guard let self, let cover, self.detailCover === cover, !self.coverReady else { return }
      self.coverReady = true
      self.connection.send("coverReady", arguments: nil)
    }
    if let bitmap = displayedCover ?? coverPreview { cover.display(bitmap, firstPresentation: nil) }
    cover.isUserInteractionEnabled = false
    let coverButton = UIButton(primaryAction: UIAction { [weak self] _ in self?.dispatch("cover") })
    coverButton.addSubview(cover)
    coverButton.translatesAutoresizingMaskIntoConstraints = false
    cover.translatesAutoresizingMaskIntoConstraints = false
    let heightConstraint = coverButton.heightAnchor.constraint(equalToConstant: resolvedCoverHeight())
    coverHeightConstraint = heightConstraint
    coverButton.accessibilityLabel = data["title"] as? String
    coverButton.accessibilityIdentifier = "jhentai.detailCover"
    if let source = data["cover"] as? String { showImage("cover", source: source, in: cover) }

    let inner = UIView()
    inner.translatesAutoresizingMaskIntoConstraints = false
    infoTop.translatesAutoresizingMaskIntoConstraints = false
    ratingAndCategory.translatesAutoresizingMaskIntoConstraints = false
    inner.addSubview(coverButton)
    inner.addSubview(infoTop)
    inner.addSubview(ratingAndCategory)

    let tightRatingTop = ratingAndCategory.topAnchor.constraint(equalTo: infoTop.bottomAnchor, constant: 6)
    tightRatingTop.priority = UILayoutPriority(250)

    let outer = UIView()
    outer.addSubview(inner)
    let fitOuterBottom = inner.bottomAnchor.constraint(equalTo: outer.bottomAnchor)
    fitOuterBottom.priority = UILayoutPriority(200)

    NSLayoutConstraint.activate([
      coverButton.topAnchor.constraint(equalTo: inner.topAnchor, constant: 10),
      coverButton.leadingAnchor.constraint(equalTo: inner.leadingAnchor),
      coverButton.widthAnchor.constraint(equalToConstant: number("coverWidth") > 0 ? number("coverWidth") : 140),
      heightConstraint,
      cover.leadingAnchor.constraint(equalTo: coverButton.leadingAnchor),
      cover.trailingAnchor.constraint(equalTo: coverButton.trailingAnchor),
      cover.topAnchor.constraint(equalTo: coverButton.topAnchor),
      cover.bottomAnchor.constraint(equalTo: coverButton.bottomAnchor),

      infoTop.topAnchor.constraint(equalTo: inner.topAnchor, constant: 10),
      infoTop.leadingAnchor.constraint(equalTo: coverButton.trailingAnchor, constant: 10),
      infoTop.trailingAnchor.constraint(equalTo: inner.trailingAnchor),

      ratingAndCategory.leadingAnchor.constraint(equalTo: infoTop.leadingAnchor),
      ratingAndCategory.trailingAnchor.constraint(equalTo: infoTop.trailingAnchor),
      ratingAndCategory.topAnchor.constraint(greaterThanOrEqualTo: infoTop.bottomAnchor, constant: 6),
      ratingAndCategory.bottomAnchor.constraint(greaterThanOrEqualTo: coverButton.bottomAnchor),
      tightRatingTop,

      inner.bottomAnchor.constraint(equalTo: ratingAndCategory.bottomAnchor, constant: 6),

      inner.topAnchor.constraint(equalTo: outer.topAnchor),
      inner.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
      inner.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
      inner.bottomAnchor.constraint(lessThanOrEqualTo: outer.bottomAnchor),
      fitOuterBottom,
    ])
    return outer
  }

  private func makeSummary() -> UIStackView {
    let columns = data["summaryColumns"] as? [[[String: Any]]] ?? []
    let view = UIStackView(arrangedSubviews: columns.map { column in
      let stack = vertical(column.map { stat in
        let icon = UIImageView(image: jhToolbarImage(stat, size: 12))
        icon.tintColor = secondary
        icon.contentMode = .center
        icon.widthAnchor.constraint(equalToConstant: 12).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 12).isActive = true
        icon.setContentCompressionResistancePriority(.required, for: .vertical)
        let label = caption(stat["text"] as? String ?? "", size: 10)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentHuggingPriority(.required, for: .vertical)
        let pair = UIStackView(arrangedSubviews: [icon, label])
        pair.alignment = .center
        pair.spacing = 3
        pair.setContentCompressionResistancePriority(.required, for: .vertical)
        pair.setContentHuggingPriority(.required, for: .vertical)
        return pair
      }, spacing: 2)
      stack.setContentCompressionResistancePriority(.required, for: .vertical)
      stack.setContentHuggingPriority(.required, for: .vertical)
      return stack
    })
    view.distribution = .fillEqually
    view.spacing = 6
    view.accessibilityLabel = columns.flatMap { $0 }.compactMap { $0["text"] as? String }.joined(separator: ", ")
    let hugHeight = view.heightAnchor.constraint(equalToConstant: 0)
    hugHeight.priority = UILayoutPriority(260)
    hugHeight.isActive = true
    return view
  }

  private func makeRatingAndCategory() -> UIStackView {
    let rating = (data["rating"] as? NSNumber)?.doubleValue ?? 0
    let iconData = data["ratingIcons"] as? [[String: Any]] ?? []
    let symbols = ["star.fill", "star.leadinghalf.filled", "star"]
    let stars = UIStackView(arrangedSubviews: (0..<5).map { index in
      let value = rating - Double(index)
      let state = value >= 0.75 ? 0 : value >= 0.25 ? 1 : 2
      let star = UIImageView(image: jhToolbarImage(["icon": iconData.indices.contains(state) ? iconData[state] : [:], "symbol": symbols[state]], size: 13))
      star.tintColor = state == 2 ? secondary : .systemOrange
      star.setContentCompressionResistancePriority(.required, for: .vertical)
      star.setContentHuggingPriority(.required, for: .vertical)
      return star
    })
    stars.setContentHuggingPriority(.required, for: .horizontal)
    stars.setContentCompressionResistancePriority(.required, for: .vertical)
    stars.setContentHuggingPriority(.required, for: .vertical)
    let ratingLabel = caption(data["ratingText"] as? String ?? "", size: 12)
    ratingLabel.setContentHuggingPriority(.required, for: .horizontal)
    ratingLabel.setContentCompressionResistancePriority(.required, for: .vertical)
    ratingLabel.setContentHuggingPriority(.required, for: .vertical)
    let horizontalSpacer = UIView()
    horizontalSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    horizontalSpacer.heightAnchor.constraint(equalToConstant: 0).isActive = true
    let row = UIStackView(arrangedSubviews: [stars, ratingLabel, horizontalSpacer])
    if let category = data["category"] as? String {
      let label = caption(" \(category) ", size: 12, color: .white)
      label.backgroundColor = jhDetailColor(data["categoryColor"])
      label.layer.cornerRadius = 3
      label.clipsToBounds = true
      label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
      label.setContentHuggingPriority(.required, for: .horizontal)
      label.setContentCompressionResistancePriority(.required, for: .vertical)
      label.setContentHuggingPriority(.required, for: .vertical)
      row.addArrangedSubview(label)
    }
    row.spacing = 4
    row.alignment = .center
    let hugHeight = row.heightAnchor.constraint(equalToConstant: 0)
    hugHeight.priority = UILayoutPriority(260)
    hugHeight.isActive = true
    return row
  }

  private func makeActions() -> UIView {
    let section = UIView()
    let divider = UIView()
    divider.backgroundColor = color(data["divider"]) ?? .separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    let scroll = JHDetailHorizontalScrollView(frame: .zero)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    section.addSubview(divider)
    section.addSubview(scroll)
    NSLayoutConstraint.activate([
      divider.topAnchor.constraint(equalTo: section.topAnchor, constant: 2),
      divider.leadingAnchor.constraint(equalTo: section.leadingAnchor, constant: Self.contentMargin),
      divider.trailingAnchor.constraint(equalTo: section.trailingAnchor, constant: -max(bodyRight, 16)),
      divider.heightAnchor.constraint(equalToConstant: 1),
      scroll.topAnchor.constraint(equalTo: section.topAnchor, constant: 20),
      scroll.bottomAnchor.constraint(equalTo: section.bottomAnchor, constant: -16),
      scroll.leadingAnchor.constraint(equalTo: section.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: section.trailingAnchor),
    ])
    scroll.panGestureRecognizer.require(toFail: backSwipe.recognizer)
    actionScroll = scroll
    scroll.delegate = self
    let commands = (data["actions"] as? [Packet] ?? []).map { entry in
      let id = entry["id"] as? String ?? ""
      let label = entry["title"] as? String ?? ""
      var config = UIButton.Configuration.plain()
      config.title = label
      config.titleLineBreakMode = .byTruncatingTail
      config.image = jhToolbarImage(entry, size: 24)
      config.imagePlacement = .top
      config.imagePadding = 6
      config.contentInsets = .zero
      config.baseForegroundColor = accent
      config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 19)
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
        var text = $0
        text.font = .systemFont(ofSize: 11)
        return text
      }
      let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.dispatch(id) })
      button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
      button.isEnabled = entry["enabled"] as? Bool ?? true
      if entry["longPress"] as? Bool == true {
        button.menu = UIMenu(children: [UIAction(title: label) { [weak self] _ in self?.dispatch("hold:\(id)") }])
      }
      return button
    }
    let row = UIStackView(arrangedSubviews: commands)
    row.distribution = .equalSpacing
    row.spacing = 14
    row.isLayoutMarginsRelativeArrangement = true
    row.insetsLayoutMarginsFromSafeArea = false
    let clearance = max(bodyRight, Self.contentMargin)
    // Each 44pt button centers its 24pt glyph (+10pt inset), aligning the first icon flush with Self.contentMargin (10pt).
    row.directionalLayoutMargins.leading = max(0, Self.contentMargin - 10)
    row.directionalLayoutMargins.trailing = max(0, clearance - 10)
    row.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(row)
    NSLayoutConstraint.activate([
      row.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),
      row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
      row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
      row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
      row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
    ])
    scroll.restoreOffset = actionOffset
    return section
  }

  private func makeTagGroup(_ group: Packet) -> UIView {
    var items: [UIView] = []
    let categoryTitle = group["title"] as? String ?? ""
    if !categoryTitle.isEmpty {
      let label = caption(categoryTitle, size: 12, color: accent, weight: .semibold)
      items.append(label)
    }
    let allowMenu = data["tagContextMenu"] as? Bool != false
    for tag in group["tags"] as? [Packet] ?? [] {
      let title = tag["title"] as? String ?? ""
      guard let id = tag["id"] as? String else { continue }
      var config = UIButton.Configuration.filled()
      config.title = title
      config.titleLineBreakMode = .byTruncatingTail
      config.baseForegroundColor = color(tag["color"]) ?? foreground
      config.baseBackgroundColor = color(tag["background"]) ?? surface
      config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 7, bottom: 4, trailing: 7)
      config.cornerStyle = .medium
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
        var text = $0
        text.font = .systemFont(ofSize: 12)
        return text
      }
      let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.dispatch(id) })
      if allowMenu {
        button.menu = UIMenu(children: [UIAction(title: title) { [weak self] _ in self?.dispatch("hold:\(id)") }])
      }
      items.append(button)
    }
    let width = max(100, bounds.width - Self.contentMargin - max(Self.contentMargin, bodyRight))
    return JHDetailTagGroupView(items: items, preferredWidth: width)
  }

  private func makeComments() -> UIView {
    let section = UIView()
    let heading = textButton(data["commentsLabel"] as? String ?? "", action: "comments")
    let clearance = max(bodyRight, 16)
    heading.contentHorizontalAlignment = .trailing
    heading.translatesAutoresizingMaskIntoConstraints = false
    section.addSubview(heading)
    NSLayoutConstraint.activate([
      heading.topAnchor.constraint(equalTo: section.topAnchor),
      heading.trailingAnchor.constraint(equalTo: section.trailingAnchor, constant: -clearance),
      heading.leadingAnchor.constraint(greaterThanOrEqualTo: section.leadingAnchor, constant: Self.contentMargin),
      heading.heightAnchor.constraint(equalToConstant: number("commentHeadingHeight")),
    ])
    guard !comments.isEmpty else { return section }

    let scroll = JHDetailHorizontalScrollView(frame: .zero)
    scroll.panGestureRecognizer.require(toFail: backSwipe.recognizer)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    commentScroll = scroll
    scroll.delegate = self
    section.addSubview(scroll)

    let row = UIStackView(arrangedSubviews: comments.map(makeCommentCard))
    row.spacing = 8
    row.isLayoutMarginsRelativeArrangement = true
    row.insetsLayoutMarginsFromSafeArea = false
    row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: Self.contentMargin, bottom: 4, trailing: clearance)
    row.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(row)
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: heading.bottomAnchor),
      scroll.bottomAnchor.constraint(equalTo: section.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: section.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: section.trailingAnchor),
      row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
      row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
      row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
      row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
    ])
    scroll.restoreOffset = commentOffset
    return section
  }

  private func makeCommentCard(_ item: Packet) -> UIButton {
    let author = caption(item["author"] as? String ?? "", size: 14, weight: .bold)
    let time = caption(item["time"] as? String ?? "", size: 11, color: secondary)
    time.setContentHuggingPriority(.required, for: .horizontal)
    time.setContentCompressionResistancePriority(.required, for: .horizontal)
    let heading = UIStackView(arrangedSubviews: [author, time])
    heading.alignment = .firstBaseline
    heading.spacing = 6
    let message = caption(item["text"] as? String ?? "", size: 13, lines: 5)
    message.lineBreakMode = .byTruncatingTail
    let score = caption(item["score"] as? String ?? "", size: 11, color: secondary)
    score.textAlignment = .right
    let stack = vertical([heading, message, UIView(), score], spacing: 5)
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    let button = UIButton(primaryAction: UIAction { [weak self] _ in self?.dispatch("comments") })
    button.backgroundColor = color(data["commentBackground"]) ?? surface
    button.layer.cornerRadius = 12
    button.accessibilityLabel = [author.text, time.text, message.text, score.text].compactMap { $0 }.joined(separator: ", ")
    button.addSubview(stack)
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: max(0, number("commentWidth") - 8)),
      stack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 8),
      stack.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8),
      stack.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),
      stack.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
    ])
    return button
  }

  private func makeThumbnail(_ data: Packet, index: Int) -> UIView {
    let id = data["id"] as? String ?? ""
    let image = JHDetailImage(cornerRadius: 6)
    let source = data["source"] as? String
    let crop = data["crop"] as? [NSNumber]
    let button = UIButton(primaryAction: UIAction { [weak self, weak image] _ in
      guard let self else { return }
      if let image, image.loadFailed, let source {
        self.showImage(id, source: source, crop: crop, in: image)
      } else {
        self.dispatch(id)
      }
    })
    button.accessibilityLabel = "\(index + 1)"
    let page = caption("\(index + 1)", size: 12, color: secondary)
    page.textAlignment = .center
    let stack = vertical([image, page], spacing: 4)
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    button.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: button.leadingAnchor), stack.trailingAnchor.constraint(equalTo: button.trailingAnchor),
      stack.topAnchor.constraint(equalTo: button.topAnchor), stack.bottomAnchor.constraint(equalTo: button.bottomAnchor),
    ])
    if let source { showImage(id, source: source, crop: crop, in: image) }
    return button
  }

  private func makeLoading() -> UIView {
    if let error = (data["error"] ?? data["thumbnailError"]) as? String {
      return textButton(error, action: data["error"] is String ? "refresh" : "nextThumbnails")
    }
    let spinner = UIActivityIndicatorView(style: .medium)
    spinner.startAnimating()
    return spinner
  }

  private func showImage(_ id: String, source: String, crop: [NSNumber]? = nil, in tile: JHDetailImage) {
    let key = crop.map { source + "|" + $0.map(\.stringValue).joined(separator: ":") } ?? source
    let reveal: (() -> Bool)? = id == "cover" ? nil : { [weak self] in
      self?.presentedThumbnails.insert("\(id)|\(key)").inserted == true
    }
    let display: (UIImage?, Bool) -> Void = { [weak self, weak tile] image, relayout in
      guard let self, let tile else { return }
      if id == "cover", self.detailCover === tile, let image {
        self.displayedCover = image
        self.coverPreview = nil
        self.updateCoverHeight(for: image, relayout: relayout)
      }
      tile.display(image, firstPresentation: reveal)
    }
    if let cached = imageCache.object(forKey: key as NSString) {
      display(cached, false)
      return
    }
    tile.startLoading()
    let asyncDisplay: (UIImage?) -> Void = { display($0, true) }
    if imageRequests[key] != nil {
      imageRequests[key]?.append(asyncDisplay)
      return
    }
    imageRequests[key] = [asyncDisplay]
    connection.send("image", arguments: id) { [weak self] result in
      guard let self else { return }
      guard let bytes = (result as? FlutterStandardTypedData)?.data else {
        self.finishImage(key, image: nil)
        return
      }
      self.imageQueue.async { [weak self] in
        let image = Self.decodeImage(bytes, crop: crop)
        DispatchQueue.main.async { [weak self] in self?.finishImage(key, image: image) }
      }
    }
  }

  private static func decodeImage(_ bytes: Data, crop: [NSNumber]?) -> UIImage? {
    if let crop, crop.count == 3, let source = UIImage(data: bytes)?.cgImage,
       let clipped = source.cropping(to: CGRect(x: crop[0].doubleValue, y: 0, width: crop[1].doubleValue, height: crop[2].doubleValue)) {
      let image = UIImage(cgImage: clipped)
      return image.preparingForDisplay() ?? image
    }
    if let source = CGImageSourceCreateWithData(bytes as CFData, nil),
       let sized = CGImageSourceCreateThumbnailAtIndex(source, 0, [
         kCGImageSourceCreateThumbnailFromImageAlways: true,
         kCGImageSourceCreateThumbnailWithTransform: true,
         kCGImageSourceThumbnailMaxPixelSize: 720,
         kCGImageSourceShouldCacheImmediately: true,
       ] as CFDictionary) {
      return UIImage(cgImage: sized)
    }
    guard let image = UIImage(data: bytes) else { return nil }
    return image.preparingForDisplay() ?? image
  }

  private func finishImage(_ key: String, image: UIImage?) {
    if let image {
      let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
      imageCache.setObject(image, forKey: key as NSString, cost: cost)
    }
    imageRequests.removeValue(forKey: key)?.forEach { $0(image) }
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    if scrollView === actionScroll {
      actionOffset = actionScroll?.settledOffset ?? 0
      return
    }
    if scrollView === commentScroll {
      commentOffset = commentScroll?.settledOffset ?? 0
      return
    }
    guard !viewportInsets.isApplying else { return }
    let offset = max(0, grid.contentOffset.y + grid.adjustedContentInset.top)
    if grid.isDragging, abs(offset - directionOffset) > 1 {
      movingTowardTop = offset < directionOffset
      directionOffset = offset
    }
    publishScroll()
    schedulePagination()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { schedulePagination() }
  }

  private func schedulePagination() {
    guard window != nil, !applyingSnapshot, !paginationScheduled, !nearEndRequest,
          data["moreThumbnails"] as? Bool == true,
          grid.contentOffset.y + grid.bounds.height + 180 >= grid.contentSize.height else { return }
    paginationScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.paginationScheduled = false
      self.requestThumbnailsIfNeeded()
    }
  }

  private func requestThumbnailsIfNeeded() {
    guard window != nil, !applyingSnapshot, !refresh.isRefreshing, !nearEndRequest, data["moreThumbnails"] as? Bool == true, data["thumbnailError"] == nil || data["thumbnailError"] is NSNull,
          !loading, data["thumbnailLoading"] as? Bool != true, !thumbs.isEmpty, grid.contentSize.height > 0,
          grid.contentOffset.y + grid.bounds.height + 180 >= grid.contentSize.height else { return }
    nearEndRequest = true
    dispatch("nextThumbnails")
  }

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    if scrollView === grid { directionOffset = max(0, grid.contentOffset.y + grid.adjustedContentInset.top) }
  }

  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    guard scrollView === grid, refreshFinishedWhileDragging else { return }
    refreshFinishedWhileDragging = false
    refresh.endRefreshing()
  }

  private func publishScroll() {
    let offset = max(0, grid.contentOffset.y + grid.adjustedContentInset.top)
    let showReturn = offset > (lastReturn ? 100 : 140)
    let returnChanged = showReturn != lastReturn || movingTowardTop != publishedDirection
    if connection.isLocal {
      guard returnChanged else { return }
      lastReturn = showReturn
      publishedDirection = movingTowardTop
      connection.send("returnPosition", arguments: [showReturn, movingTowardTop])
      return
    }
    // Flutter only needs the offset while its cover transition has a visible source.
    let coverOffset = min((offset / 4).rounded() * 4, number("height") + 11)
    guard coverOffset != lastCoverOffset || returnChanged else { return }
    lastCoverOffset = coverOffset
    lastReturn = showReturn
    publishedDirection = movingTowardTop
    connection.send("scroll", arguments: [coverOffset, showReturn, movingTowardTop])
  }

  private func color(_ value: Any?) -> UIColor? { jhDetailColor(value) }
}

private final class JHDetailCollectionView: UICollectionView {
  override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

private final class JHDetailHorizontalScrollView: UIScrollView {
  var restoreOffset: CGFloat?
  var settledOffset: CGFloat { boundedOffset(contentOffset.x) }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isDirectionalLockEnabled = true
    showsHorizontalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
  }

  required init?(coder: NSCoder) { nil }

  private func boundedOffset(_ offset: CGFloat) -> CGFloat {
    min(max(0, offset), max(0, contentSize.width - bounds.width))
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let restoreOffset, bounds.width > 0, contentSize.width > 0 else { return }
    self.restoreOffset = nil
    let x = boundedOffset(restoreOffset)
    if x != contentOffset.x { contentOffset.x = x }
  }

  override func touchesShouldCancel(in view: UIView) -> Bool { true }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === panGestureRecognizer {
      let velocity = panGestureRecognizer.velocity(in: self)
      if abs(velocity.y) >= abs(velocity.x) { return false }
      let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
      let swipingBack = rtl ? velocity.x < 0 : velocity.x > 0
      let atLeadingEdge = rtl
        ? contentOffset.x >= max(0, contentSize.width - bounds.width) - 0.5
        : contentOffset.x <= 0.5
      if swipingBack && atLeadingEdge { return false }
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }
}

private final class JHDetailImage: UIView {
  private let picture = UIImageView()
  private let spinner = UIActivityIndicatorView(style: .medium)
  private let reload = UIImageView(image: UIImage(systemName: "arrow.clockwise"))
  private let topAligned: Bool
  private var firstPresentation: (() -> Bool)?
  var onCoverLayout: (() -> Void)?
  var loadFailed: Bool { !reload.isHidden }

  init(topAligned: Bool = false, cornerRadius: CGFloat) {
    self.topAligned = topAligned
    super.init(frame: .zero)
    picture.clipsToBounds = true
    picture.layer.cornerRadius = cornerRadius
    picture.isUserInteractionEnabled = false
    spinner.isUserInteractionEnabled = false
    reload.isHidden = true
    reload.tintColor = .secondaryLabel
    reload.contentMode = .center
    [picture, spinner, reload].forEach(addSubview)
  }

  required init?(coder: NSCoder) { nil }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
    reload.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
    reload.center = spinner.center
    guard let size = picture.image?.size, size.width > 0, size.height > 0 else { return }
    let scale = min(bounds.width / size.width, bounds.height / size.height)
    let width = size.width * scale
    let height = size.height * scale
    picture.frame = CGRect(x: (bounds.width - width) / 2, y: topAligned ? 0 : (bounds.height - height) / 2, width: width, height: height)
    if width > 0, height > 0, window != nil, let onCoverLayout {
      self.onCoverLayout = nil
      onCoverLayout()
    }
    guard width > 0, height > 0, window != nil, let firstPresentation else { return }
    self.firstPresentation = nil
    if firstPresentation(), !UIAccessibility.isReduceMotionEnabled {
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = 0
      fade.toValue = 1
      fade.duration = 0.16
      fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
      picture.layer.add(fade, forKey: "firstThumbnailAppearance")
    }
  }

  func startLoading() {
    picture.layer.removeAnimation(forKey: "firstThumbnailAppearance")
    reload.isHidden = true
    if picture.image == nil { spinner.startAnimating() }
    setNeedsLayout()
  }

  func display(_ image: UIImage?, firstPresentation: (() -> Bool)?) {
    spinner.stopAnimating()
    if topAligned, image == nil, picture.image != nil { return }
    reload.isHidden = image != nil || topAligned
    picture.image = image
    self.firstPresentation = image == nil ? nil : firstPresentation
    setNeedsLayout()
  }
}

/// Native scrolling stays in UIKit. Only the transition of a Flutter-hosted
/// route needs to cross the channel, after this recognizer claims the gesture.
final class JHSurfaceBackSwipe: NSObject, UIGestureRecognizerDelegate {
  private let excludes: (CGPoint) -> Bool
  private let onEvent: (String, CGFloat?) -> Void
  private var progress: CGFloat = 0
  private var direction: CGFloat = 1
  private var gestureWidth: CGFloat = 0
  private var pendingProgress: CGFloat = 0
  private var displayLink: CADisplayLink?

  private(set) lazy var recognizer: JHDirectionPan = {
    let pan = JHDirectionPan(target: self, action: #selector(handle))
    pan.delegate = self
    pan.maximumNumberOfTouches = 1
    return pan
  }()

  init(excludes: @escaping (CGPoint) -> Bool = { _ in false }, onEvent: @escaping (String, CGFloat?) -> Void) {
    self.excludes = excludes
    self.onEvent = onEvent
  }

  func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    guard let view = recognizer.view, let window = view.window,
          let originInWindow = recognizer.originInWindow else { return false }
    direction = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
    let velocity = recognizer.velocity(in: window)
    let movement = velocity == .zero ? recognizer.movementInWindow : velocity
    guard direction * movement.x > abs(movement.y) * 1.25 else { return false }
    let origin = view.convert(originInWindow, from: window)
    let leading = direction == 1 ? origin.x : view.bounds.width - origin.x
    return leading <= 20 || !excludes(origin)
  }

  @objc private func handle() {
    guard let view = recognizer.view, let window = view.window, view.bounds.width > 0 else {
      finish(velocity: -1)
      return
    }
    switch recognizer.state {
    case .began:
      gestureWidth = view.bounds.width
      progress = 0
      onEvent("backStart", nil)
      queueProgress()
    case .changed, .ended:
      guard gestureWidth > 0 else { return }
      guard abs(view.bounds.width - gestureWidth) < 1 else {
        finish(velocity: -1)
        return
      }
      queueProgress()
      if recognizer.state == .ended {
        finish(velocity: direction * recognizer.velocity(in: window).x / gestureWidth)
      }
    case .cancelled, .failed:
      finish(velocity: -1)
    default:
      break
    }
  }

  private func queueProgress() {
    pendingProgress = max(0, min(1, direction * recognizer.movementInWindow.x / gestureWidth))
    if pendingProgress != progress {
      onEvent("backUpdate", pendingProgress - progress)
      progress = pendingProgress
    }
  }

  @objc private func publishProgress() {
    displayLink?.invalidate()
    displayLink = nil
    if pendingProgress != progress {
      onEvent("backUpdate", pendingProgress - progress)
      progress = pendingProgress
    }
  }

  private func finish(velocity: CGFloat) {
    guard gestureWidth > 0 else { return }
    publishProgress()
    gestureWidth = 0
    onEvent("backEnd", velocity)
  }
}

final class JHDirectionPan: UIPanGestureRecognizer {
  private(set) var originInWindow: CGPoint?
  private var current: CGPoint?

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    originInWindow = touches.first?.location(in: view?.window)
    current = originInWindow
    super.touchesBegan(touches, with: event)
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    current = touches.first?.location(in: view?.window) ?? current
    super.touchesMoved(touches, with: event)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    current = touches.first?.location(in: view?.window) ?? current
    super.touchesEnded(touches, with: event)
  }

  var movementInWindow: CGPoint {
    guard let originInWindow, let current else { return translation(in: view?.window) }
    return CGPoint(x: current.x - originInWindow.x, y: current.y - originInWindow.y)
  }
}

/// Some pointer sources deliver only one move. UIKit can use that move to
/// recognize a pan without moving any content; restore the one lost delta.
final class JHSingleMotionObserver: UIGestureRecognizer {
  private let onStart: () -> Void
  private let onMotion: (CGPoint, CGPoint) -> Void
  private var origin = CGPoint.zero
  private var last = CGPoint.zero
  private var movements = 0
  private var usesPointerFallback = false
  private(set) var suppressesTaps = false

  init(onStart: @escaping () -> Void, onMotion: @escaping (CGPoint, CGPoint) -> Void) {
    self.onStart = onStart
    self.onMotion = onMotion
    super.init(target: nil, action: nil)
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    guard touches.count == 1, let touch = touches.first else {
      state = .failed
      return
    }
    origin = touch.location(in: view)
    last = origin
    movements = 0
    suppressesTaps = false
    #if targetEnvironment(simulator)
    usesPointerFallback = true
    #else
    usesPointerFallback = touch.type != .direct
    #endif
    onStart()
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    guard let touch = touches.first else { return }
    let point = touch.location(in: view)
    if point != last {
      movements += 1
      last = point
      suppressesTaps = suppressesTaps || max(abs(last.x - origin.x), abs(last.y - origin.y)) >= 16
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    let delta = CGPoint(x: last.x - origin.x, y: last.y - origin.y)
    if usesPointerFallback && movements == 1 && max(abs(delta.x), abs(delta.y)) >= 20 {
      onMotion(origin, delta)
    }
    // UIKit may deliver the control's touch-up later. Keep the cancellation
    // until the next touch begins so the previous drag cannot become a tap.
    state = .failed
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
    suppressesTaps = true
    state = .failed
  }

  override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
  override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

func jhApplySingleMotion(to scroll: UIScrollView, start: CGFloat, delta: CGFloat, horizontal: Bool) {
  DispatchQueue.main.async { [weak scroll] in
    guard let scroll, scroll.window != nil, !scroll.isTracking, !scroll.isDecelerating else { return }
    var offset = scroll.contentOffset
    let inset = scroll.adjustedContentInset
    if horizontal {
      guard abs(offset.x - start) < 1 else { return }
      offset.x = max(-inset.left, min(start - delta, scroll.contentSize.width - scroll.bounds.width + inset.right))
    } else {
      guard abs(offset.y - start) < 1 else { return }
      offset.y = max(-inset.top, min(start - delta, scroll.contentSize.height - scroll.bounds.height + inset.bottom))
    }
    scroll.setContentOffset(offset, animated: false)
  }
}

private final class JHDetailTagGroupView: UIView {
  private let items: [UIView]
  private let itemSizes: [CGSize]
  private let preferredWidth: CGFloat
  private var heightConstraint: NSLayoutConstraint?

  init(items: [UIView], preferredWidth: CGFloat) {
    self.items = items
    self.preferredWidth = max(100, preferredWidth)
    self.itemSizes = items.map { view in
      let fitted = view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
      if fitted.width > 0 && fitted.height > 0 { return fitted }
      return view.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 27))
    }
    super.init(frame: .zero)
    backgroundColor = .clear
    for view in items {
      addSubview(view)
    }
    let initialHeight = computeLayout(for: self.preferredWidth, apply: false)
    let hc = heightAnchor.constraint(equalToConstant: initialHeight)
    hc.priority = UILayoutPriority(999)
    hc.isActive = true
    heightConstraint = hc
  }

  required init?(coder: NSCoder) { nil }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 1 else { return }
    let h = computeLayout(for: bounds.width, apply: true)
    if let heightConstraint, abs(heightConstraint.constant - h) > 0.5 {
      heightConstraint.constant = h
    }
  }

  override func systemLayoutSizeFitting(
    _ targetSize: CGSize,
    withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
    verticalFittingPriority: UILayoutPriority
  ) -> CGSize {
    let w = targetSize.width > 1 ? targetSize.width : preferredWidth
    let h = computeLayout(for: w, apply: false)
    if let heightConstraint, abs(heightConstraint.constant - h) > 0.5 {
      heightConstraint.constant = h
    }
    return CGSize(width: w, height: h)
  }

  private func computeLayout(for width: CGFloat, apply: Bool) -> CGFloat {
    guard width > 1, !items.isEmpty else { return 33 }
    let spacingX: CGFloat = 5
    let rowHeight: CGFloat = 27
    let rowStride: CGFloat = 33
    let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
    var x: CGFloat = 0
    var y: CGFloat = 0
    for (index, view) in items.enumerated() {
      let measured = itemSizes[index]
      let w = min(width, ceil(measured.width))
      let h = min(rowHeight, max(16, ceil(measured.height)))
      if x > 0, x + w > width + 0.5 {
        x = 0
        y += rowStride
      }
      if apply {
        let originX = rtl ? width - x - w : x
        view.frame = CGRect(x: originX, y: y + (rowHeight - h) / 2, width: w, height: h)
      }
      x += w + spacingX
    }
    return y + rowStride
  }
}

private final class JHDetailCell: UICollectionViewCell {
  private weak var sectionView: UIView?

  override func prepareForReuse() {
    super.prepareForReuse()
    sectionView?.removeFromSuperview()
    sectionView = nil
  }

  func install(_ view: UIView) {
    sectionView?.removeFromSuperview()
    sectionView = view
    view.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      view.topAnchor.constraint(equalTo: contentView.topAnchor),
      view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
    ])
  }

}

@available(iOS 26.0, *)
func jhInstallSoftEdge(on header: UIView, for viewport: UIScrollView) {
  viewport.topEdgeEffect.style = .soft
  let edge = UIScrollEdgeElementContainerInteraction()
  edge.edge = .top
  edge.scrollView = viewport
  header.addInteraction(edge)
}

@available(iOS 26.0, *)
final class JHDetailTitle: UIView {
  func installSoftEdge(for viewport: UIScrollView) {
    jhInstallSoftEdge(on: self, for: viewport)
  }

  private let title = UILabel()
  private let back = UIButton()
  private let more = UIButton()
  private var start: CGFloat = 0
  private var trailing: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    title.font = .systemFont(ofSize: 14, weight: .semibold)
    title.textAlignment = .center
    title.lineBreakMode = .byTruncatingTail
    title.accessibilityTraits.insert(.header)
    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    var config = UIButton.Configuration.glass()
    config.preferredSymbolConfigurationForImage = symbolConfig
    config.contentInsets = .zero
    config.image = UIImage(systemName: "chevron.left")
    back.configuration = config
    config.image = UIImage(systemName: "ellipsis")
    more.configuration = config
    more.showsMenuAsPrimaryAction = true
    addSubview(title)
    addSubview(back)
    addSubview(more)
  }

  required init?(coder: NSCoder) { nil }

  func apply(_ data: [String: Any], foreground: UIColor, action: @escaping (String) -> Void) {
    title.text = data["title"] as? String
    title.textColor = foreground
    let size = CGFloat(truncating: data["titleSize"] as? NSNumber ?? 14)
    let sectionTitle = data["sectionTitle"] as? Bool == true
    title.textAlignment = sectionTitle ? .natural : .center
    title.font = .systemFont(ofSize: size, weight: sectionTitle ? .semibold : (data["titleBold"] as? Bool == false ? .regular : .bold))
    let local = data["localHeader"] as? Bool == true
    back.isHidden = !local || data["showLeading"] as? Bool == false
    more.isHidden = !local || data["showMore"] as? Bool == false
    back.configuration?.image = jhToolbarImage(["symbol": data["leadingSymbol"] ?? "chevron.left", "icon": data["leadingIcon"] as Any], size: 17, matchSymbolSize: true)
    more.configuration?.image = jhToolbarImage(["symbol": "ellipsis", "icon": data["moreIcon"] as Any], size: 17, matchSymbolSize: true)
    let accent = jhDetailColor(data["accent"])
    back.tintColor = accent
    more.tintColor = accent
    start = CGFloat(truncating: data["headerStart"] as? NSNumber ?? 0)
    trailing = CGFloat(truncating: data["headerRight"] as? NSNumber ?? 0)
    back.accessibilityLabel = data["backLabel"] as? String
    more.accessibilityLabel = data["moreLabel"] as? String
    let leadingAction = data["leadingAction"] as? String ?? "back"
    let handler = UIAction(identifier: UIAction.Identifier("back")) { _ in action(leadingAction) }
    back.addAction(handler, for: .primaryActionTriggered)
    more.menu = UIMenu(children: (data["menu"] as? [[String: Any]] ?? []).compactMap { item in
      guard let id = item["id"] as? String, let label = item["title"] as? String else { return nil }
      return UIAction(
        title: label,
        image: jhToolbarImage(item, size: 18),
        attributes: item["destructive"] as? Bool == true ? .destructive : []
      ) { _ in action(id) }
    })
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let edge = max(0, bounds.width - trailing)
    let center = (bounds.height + start) / 2
    back.frame = CGRect(x: 8, y: center - 22, width: 44, height: 44)
    more.frame = CGRect(x: max(8, edge - 52), y: center - 22, width: 44, height: 44)
    let side: CGFloat = back.isHidden && more.isHidden ? (title.textAlignment == .natural ? 16 : 10) : 60
    title.frame = CGRect(x: side, y: center - 18, width: max(0, edge - side * 2), height: 36)
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    (!back.isHidden && back.frame.contains(point)) || (!more.isHidden && more.frame.contains(point))
  }
}

private enum JHIconFont {
  static let material = load("fonts/MaterialIcons-Regular.otf")
  static let cupertino = load("packages/cupertino_icons/assets/CupertinoIcons.ttf")
  static let images = NSCache<NSString, UIImage>()

  private static func load(_ name: String) -> CGFont? {
    guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("App.framework/flutter_assets/\(name)"),
          let provider = CGDataProvider(url: url as CFURL) else { return nil }
    return CGFont(provider)
  }
}

func jhFilledSymbol(_ name: String, withConfiguration config: UIImage.Configuration? = nil) -> UIImage? {
  if !name.hasSuffix(".fill"),
     let filled = config.map({ UIImage(systemName: "\(name).fill", withConfiguration: $0) }) ?? UIImage(systemName: "\(name).fill") {
    return filled
  }
  return config.map { UIImage(systemName: name, withConfiguration: $0) } ?? UIImage(systemName: name)
}

/// Render the same font glyph as the original Flutter Icon. UIKit continues
/// to draw the control's material, placement, and interaction states.
func jhToolbarImage(_ data: [String: Any], size: CGFloat, matchSymbolSize: Bool = false, normalizeGlyph: Bool = false) -> UIImage? {
  let fallback = (data["symbol"] as? String).flatMap { jhFilledSymbol($0) }
  guard let icon = data["icon"] as? [String: Any],
        let family = icon["font"] as? String,
        let code = icon["codePoint"] as? UInt32,
        let scalar = Unicode.Scalar(code),
        let graphicsFont = family == "MaterialIcons" ? JHIconFont.material : JHIconFont.cupertino else { return fallback }
  let mirrors = icon["mirrors"] as? Bool == true
  let symbolSize = matchSymbolSize ? fallback?.withConfiguration(UIImage.SymbolConfiguration(pointSize: size, weight: .medium)).size : nil
  let fittedSize = symbolSize.map { min(size, max($0.width, $0.height)) } ?? size
  let key = "\(family):\(code):\(size):\(fittedSize):\(mirrors):\(normalizeGlyph)" as NSString
  if let cached = JHIconFont.images.object(forKey: key) { return cached }
  let font = CTFontCreateWithGraphicsFont(graphicsFont, size, nil, nil)
  let units = Array(String(scalar).utf16)
  var glyphs = [CGGlyph](repeating: 0, count: units.count)
  CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
  guard let glyph = glyphs.first(where: { $0 != 0 }),
        let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return fallback }
  let bounds = path.boundingBoxOfPath
  let scale = matchSymbolSize || normalizeGlyph ? fittedSize / max(1, bounds.width, bounds.height) : 1
  let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { renderer in
    let context = renderer.cgContext
    context.translateBy(x: size / 2 - bounds.midX * scale, y: size / 2 + bounds.midY * scale)
    context.scaleBy(x: scale, y: -scale)
    context.setFillColor(UIColor.black.cgColor)
    context.addPath(path)
    context.fillPath()
  }.withRenderingMode(.alwaysTemplate)
  let result = mirrors ? image.imageFlippedForRightToLeftLayoutDirection() : image
  JHIconFont.images.setObject(result, forKey: key)
  return result
}

func jhDetailColor(_ argb: Any?) -> UIColor? {
  guard let color = argb as? NSNumber else { return nil }
  let value = color.uint32Value
  return UIColor(
    red: CGFloat((value >> 16) & 255) / 255,
    green: CGFloat((value >> 8) & 255) / 255,
    blue: CGFloat(value & 255) / 255,
    alpha: CGFloat((value >> 24) & 255) / 255
  )
}
