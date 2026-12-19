import Flutter
import ImageIO
import UIKit

@available(iOS 26.0, *)
final class JHNativeGalleryListFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    JHNativeGalleryList(frame: frame, data: args as? [String: Any] ?? [:],
      connection: JHGallerySurfaceConnection(name: "jhentai/gallery_list/\(id)", messenger: messenger))
  }
}

@available(iOS 26.0, *)
final class JHNativeGalleryList: UIView, FlutterPlatformView, UICollectionViewDelegate, UIGestureRecognizerDelegate {
  private typealias Packet = [String: Any]
  private static let status = "status"
  private let connection: JHGallerySurfaceConnection
  private let layout = JHGalleryLayout()
  private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
  private let refresh = UIRefreshControl()
  private let pictures = NSCache<NSString, UIImage>()
  private let flightPictures = NSCache<NSString, NSData>()
  private var presentedCovers: Set<String> = []
  private let imageQueue = DispatchQueue(label: "jhentai.gallery.cover", qos: .userInitiated)
  private var imageWaiters: [String: [((UIImage?, Bool) -> Void)]] = [:]
  private var data: Packet = [:]
  private var rows: [String: Packet] = [:]
  private var loadRequested = false
  private var applyingSnapshot = false
  private var pendingPacket: Packet?
  private var paginationScheduled = false
  private var lastDirection: Bool?
  private var lastY: CGFloat = 0
  private var lastPublishedReturn = false
  private var lastPublishedDirection = false
  private var initialOffset: CGFloat?
  private var listHeader: UIView?
  private let viewportInsets = JHScrollViewportInsets()
  private var refreshFinishedWhileDragging = false
  private var lastTitleEdge = -1
  private var heroCover: String?
  private var pendingDrawer: (section: String, direction: CGFloat)?
  private lazy var drawerPan: JHDirectionPan = {
    let recognizer = JHDirectionPan(target: self, action: #selector(dragDrawer))
    recognizer.delegate = self
    recognizer.maximumNumberOfTouches = 1
    return recognizer
  }()

  private lazy var backSwipe = JHSurfaceBackSwipe(
    excludes: { [weak self] point in self?.isTagStrip(at: point) == true },
    onEvent: { [weak self] method, value in self?.connection.send(method, arguments: value) }
  )

  private lazy var source: UICollectionViewDiffableDataSource<Int, String> = {
    let dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: grid) {
      [weak self] collection, indexPath, id in
      guard let self else { return nil }
      let cell = collection.dequeueReusableCell(withReuseIdentifier: "card", for: indexPath) as! JHGalleryListCell
      cell.activate = { [weak self, weak cell] in
        guard let self, let cell, let path = self.grid.indexPath(for: cell) else { return false }
        self.collectionView(self.grid, didSelectItemAt: path)
        return true
      }
      if id == Self.status {
        cell.showStatus(self.data["loading"] as? String ?? "idle", empty: self.rows.isEmpty,
                        emptyLabel: self.data["emptyLabel"] as? String, retryLabel: self.data["retryLabel"] as? String)
      } else if let row = self.rows[id] {
        cell.showCard(row, theme: self.data)
        cell.cover.alpha = self.heroCover == id ? 0 : 1
        if let image = row["cover"] as? String, !image.isEmpty {
          cell.cover.layer.removeAnimation(forKey: "firstThumbnailAppearance")
          self.loadCover(id: id, url: image) { [weak self, weak cell] bitmap, fromCache in
            guard let self, let cell, cell.imageKey == image else { return }
            cell.cover.image = bitmap
            if let bytes = self.flightPictures.object(forKey: image as NSString) { cell.coverPreview = bytes }
            if let bitmap, !fromCache, self.presentedCovers.insert(image).inserted, !UIAccessibility.isReduceMotionEnabled {
              _ = bitmap
              let fade = CABasicAnimation(keyPath: "opacity")
              fade.fromValue = 0
              fade.toValue = 1
              fade.duration = 0.16
              fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
              cell.cover.layer.add(fade, forKey: "firstThumbnailAppearance")
            }
          }
        }
      }
      return cell
    }
    dataSource.supplementaryViewProvider = { [weak self] collection, kind, indexPath in
      let holder = collection.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "shelves", for: indexPath)
      if let header = self?.listHeader, header.superview !== holder {
        holder.addSubview(header)
        header.frame = holder.bounds
        header.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      }
      return holder
    }
    return dataSource
  }()

  init(frame: CGRect = .zero, data: [String: Any], connection: JHGallerySurfaceConnection) {
    self.connection = connection
    initialOffset = (data["offset"] as? NSNumber).map { CGFloat(truncating: $0) }
    super.init(frame: frame)
    backgroundColor = jhDetailColor(data["background"]) ?? .systemBackground
    grid.backgroundColor = backgroundColor
    grid.register(JHGalleryListCell.self, forCellWithReuseIdentifier: "card")
    grid.register(UICollectionReusableView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                  withReuseIdentifier: "shelves")
    grid.delegate = self
    grid.contentInsetAdjustmentBehavior = .never
    grid.automaticallyAdjustsScrollIndicatorInsets = false
    grid.isDirectionalLockEnabled = true
    grid.alwaysBounceVertical = true
    grid.refreshControl = refresh
    refresh.addTarget(self, action: #selector(requestRefresh), for: .valueChanged)
    pictures.totalCostLimit = 32 * 1024 * 1024
    flightPictures.totalCostLimit = 4 * 1024 * 1024
    addSubview(grid)
    grid.topEdgeEffect.isHidden = true
    addGestureRecognizer(backSwipe.recognizer)
    addGestureRecognizer(drawerPan)
    backSwipe.recognizer.require(toFail: drawerPan)
    grid.panGestureRecognizer.require(toFail: backSwipe.recognizer)
    grid.panGestureRecognizer.require(toFail: drawerPan)
    grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(openMenu)))
    connection.receive { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "configure":
        if let packet = call.arguments as? Packet { self.display(packet) }
      case "top":
        self.scrollToTop(animated: call.arguments as? Bool == true)
      case "heroCover":
        self.heroCover = call.arguments as? String
        for case let cell as JHGalleryListCell in self.grid.visibleCells {
          cell.cover.alpha = self.heroCover != nil && cell.galleryID == self.heroCover ? 0 : 1
        }
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
    if connection.isLocal { display(data) }
  }

  required init?(coder: NSCoder) { nil }
  deinit { connection.receive(nil) }
  func view() -> UIView { self }

  func installListHeader(_ header: UIView?, height: CGFloat) {
    listHeader?.removeFromSuperview()
    listHeader = header
    layout.headerHeight = header == nil ? 0 : height
    layout.invalidateLayout()
  }

  func coverView(for id: String) -> UIView? {
    guard let path = source.indexPath(for: id) else { return nil }
    return (grid.cellForItem(at: path) as? JHGalleryListCell)?.cover
  }

  func scrollToTop(animated: Bool) {
    initialOffset = nil
    grid.setContentOffset(CGPoint(x: 0, y: -grid.adjustedContentInset.top),
                          animated: animated && !UIAccessibility.isReduceMotionEnabled)
    publishOffset()
  }

  func installSoftEdge(for header: UIView, in controller: UIViewController) {
    controller.setContentScrollView(grid, for: .top)
    grid.topEdgeEffect.isHidden = false
    jhInstallSoftEdge(on: header, for: grid)
  }

  private func number(_ name: String, fallback: CGFloat = 0) -> CGFloat {
    (data[name] as? NSNumber).map { CGFloat(truncating: $0) } ?? fallback
  }

  func display(_ next: [String: Any]) {
    if applyingSnapshot {
      pendingPacket = next
      return
    }
    guard !NSDictionary(dictionary: data).isEqual(to: next) else { return }
    let old = source.snapshot()
    let oldRows = rows
    let oldData = data
    data = next
    var entries: [String] = []
    rows.removeAll(keepingCapacity: true)
    for row in next["cards"] as? [Packet] ?? [] {
      guard let id = row["id"] as? String, rows[id] == nil else { continue }
      entries.append(id)
      rows[id] = row
    }
    let loading = data["loading"] as? String ?? "idle"
    if loading == "loading" || loading == "error" || (loading != "idle" && entries.isEmpty) {
      entries.append(Self.status)
    }
    if loading != oldData["loading"] as? String || entries.count != old.numberOfItems {
      loadRequested = false
    }
    overrideUserInterfaceStyle = next["dark"] as? Bool == true ? .dark : .light
    backgroundColor = jhDetailColor(data["background"]) ?? .systemBackground
    grid.backgroundColor = backgroundColor
    backSwipe.recognizer.isEnabled = data["swipe"] as? Bool == true
    setNeedsLayout()

    let oldIDs = old.itemIdentifiers
    let wasPrepended = oldIDs.first != entries.first && oldIDs.first.map { rows[$0] != nil } == true
    let anchor: (String, CGFloat)? = wasPrepended && !refresh.isRefreshing ? visibleAnchor() : nil
    let perListKeys: Set<String> = ["cards", "loading", "refreshing", "offset", "top", "bottom", "swipe",
                                    "startDrawer", "endDrawer", "drawerEdgeWidth"]
    let restyle = !NSDictionary(dictionary: oldData.filter { !perListKeys.contains($0.key) })
      .isEqual(to: next.filter { !perListKeys.contains($0.key) })
    let updated = entries.filter { id in
      if id == Self.status { return old.indexOfItem(id) != nil && loading != oldData["loading"] as? String }
      guard let previous = oldRows[id], let current = rows[id] else { return false }
      return restyle || !NSDictionary(dictionary: previous).isEqual(to: current)
    }
    if oldIDs != entries || restyle || !updated.isEmpty {
      applyingSnapshot = true
      layout.configure(grid: data["grid"] as? Bool == true, requestedColumns: Int(number("columns")),
                       columnWidth: number("columnWidth", fallback: 150), rowHeight: number("cardHeight", fallback: 125),
                       trailing: number("right"), style: JHGalleryCardStyle(data), cards: entries.map { rows[$0] })
      var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
      snapshot.appendSections([0])
      snapshot.appendItems(entries)
      snapshot.reconfigureItems(updated)
      source.apply(snapshot, animatingDifferences: false) { [weak self] in
        guard let self else { return }
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          self.applyingSnapshot = false
          if let packet = self.pendingPacket {
            self.pendingPacket = nil
            self.display(packet)
          }
          self.requestNextPageIfNeeded()
        }
        guard let anchor, !self.grid.isDragging, !self.grid.isDecelerating,
              let path = self.source.indexPath(for: anchor.0) else { return }
        self.grid.layoutIfNeeded()
        if let attributes = self.layout.layoutAttributesForItem(at: path) {
          self.grid.contentOffset.y = attributes.frame.minY - anchor.1
          self.publishOffset()
        }
      }
    }
  }

  private func visibleAnchor() -> (String, CGFloat)? {
    let visible = grid.indexPathsForVisibleItems.compactMap { path -> (String, CGFloat)? in
      guard let id = source.itemIdentifier(for: path), id != Self.status,
            let attributes = layout.layoutAttributesForItem(at: path) else { return nil }
      return (id, attributes.frame.minY - grid.contentOffset.y)
    }
    return visible.min { $0.1 < $1.1 }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    grid.frame = bounds
    let top = number("top")
    let bottom = number("bottom")
    let insets = UIEdgeInsets(top: top, left: 0, bottom: bottom + 20, right: 0)
    viewportInsets.apply(insets, indicators: UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0), to: grid)
    if let initialOffset, !rows.isEmpty, bounds.width > 0, !grid.isTracking, !refresh.isRefreshing {
      self.initialOffset = nil
      grid.layoutIfNeeded()
      let maxOffset = max(0, grid.contentSize.height - bounds.height + insets.top + insets.bottom)
      grid.contentOffset.y = min(initialOffset, maxOffset) - top
    }
    publishTitleEdge()
  }

  @objc private func requestRefresh() {
    connection.send("refresh", arguments: nil) { [weak self] _ in
      guard let self else { return }
      if self.grid.isDragging {
        self.refreshFinishedWhileDragging = true
      } else {
        self.refresh.endRefreshing()
      }
    }
  }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer === drawerPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
    guard let window, let origin = drawerPan.originInWindow else { return false }
    let point = convert(origin, from: window)
    let movement = drawerPan.movementInWindow
    guard abs(movement.x) > abs(movement.y) * 1.25 else { return false }
    let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
    let leading = movement.x * (rtl ? -1 : 1) > 0
    let section = leading ? "start" : "end"
    let distance = (leading != rtl) ? point.x : bounds.width - point.x
    let strip = min(bounds.width * 0.4, number("drawerEdgeWidth"))
    guard data[section + "Drawer"] as? Bool == true, distance >= 0, distance <= strip else { return false }
    if distance > 20, isTagStrip(at: point) { return false }
    pendingDrawer = (section, movement.x > 0 ? 1 : -1)
    return true
  }

  private func isTagStrip(at point: CGPoint) -> Bool {
    guard let path = grid.indexPathForItem(at: convert(point, to: grid)),
          let cell = grid.cellForItem(at: path) as? JHGalleryListCell else { return false }
    return cell.tagScrollContains(convert(point, to: cell))
  }

  @objc private func dragDrawer() {
    switch drawerPan.state {
    case .ended:
      if let pendingDrawer, drawerPan.movementInWindow.x * pendingDrawer.direction >= 28 {
        connection.send("drawer", arguments: pendingDrawer.section)
      }
      pendingDrawer = nil
    case .cancelled, .failed:
      pendingDrawer = nil
    default: break
    }
  }

  @objc private func openMenu(_ recognizer: UILongPressGestureRecognizer) {
    guard recognizer.state == .began, let path = grid.indexPathForItem(at: recognizer.location(in: grid)) else { return }
    dispatchCard("menu", path)
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    collectionView.deselectItem(at: indexPath, animated: false)
    if source.itemIdentifier(for: indexPath) == Self.status {
      let loading = data["loading"] as? String
      if loading == "error" || loading == "noData" { connection.send("loadMore", arguments: nil) }
    } else {
      dispatchCard("open", indexPath)
    }
  }

  private func dispatchCard(_ method: String, _ path: IndexPath) {
    guard let id = source.itemIdentifier(for: path), id != Self.status,
          let cell = grid.cellForItem(at: path) as? JHGalleryListCell else { return }
    publishOffset()
    let frame = cell.cover.convert(cell.cover.bounds, to: self)
    var packet: [Any] = [id, frame.minX, frame.minY, frame.width, frame.height]
    if method == "open", let bytes = cell.coverPreview {
      packet.append(FlutterStandardTypedData(bytes: bytes as Data))
    }
    connection.send(method, arguments: packet)
  }

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
    initialOffset = nil
    lastY = scrollView.contentOffset.y
  }

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    guard !viewportInsets.isApplying else { return }
    publishTitleEdge()
    let offset = scrollView.contentOffset.y
    if scrollView.isDragging && abs(offset - lastY) > 1 {
      let towardTop = offset < lastY
      lastY = offset
      if lastDirection != towardTop {
        lastDirection = towardTop
        connection.send("direction", arguments: towardTop)
      }
    }
    if connection.isLocal {
      let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
      let pastThreshold = offset > 140
      let direction = lastDirection ?? false
      if pastThreshold != lastPublishedReturn || (pastThreshold && direction != lastPublishedDirection) {
        lastPublishedReturn = pastThreshold
        lastPublishedDirection = direction
        connection.send("scrollPosition", arguments: [offset, direction])
      }
    }
    requestNextPageIfNeeded()
  }

  func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
    if data["grid"] as? Bool != true, let card = cell as? JHGalleryListCell, let id = card.galleryID {
      connection.send("progress", arguments: id) { [weak card] value in
        guard let card, card.galleryID == id else { return }
        card.readProgress = (value as? NSNumber).map { CGFloat(truncating: $0) } ?? 0
      }
    }
    if indexPath.item >= source.snapshot().numberOfItems - 3 {
      requestNextPageIfNeeded()
    }
  }

  private func requestNextPageIfNeeded() {
    guard !paginationScheduled, !applyingSnapshot, !loadRequested, window != nil,
          grid.contentOffset.y + bounds.height + 180 >= grid.contentSize.height else { return }
    paginationScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.paginationScheduled = false
      self.sendPageRequestIfNeeded()
    }
  }

  private func sendPageRequestIfNeeded() {
    guard window != nil, !applyingSnapshot, !refresh.isRefreshing, data["refreshing"] as? Bool != true,
          !loadRequested, !rows.isEmpty, data["loading"] as? String == "idle",
          grid.contentSize.height > 0, grid.contentOffset.y + bounds.height + 180 >= grid.contentSize.height else { return }
    loadRequested = true
    connection.send("loadMore", arguments: nil)
  }

  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { publishOffset() }
  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { publishOffset() }
  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if refreshFinishedWhileDragging {
      refreshFinishedWhileDragging = false
      refresh.endRefreshing()
    }
    if !decelerate { publishOffset() }
  }

  private func publishOffset() {
    connection.send("offset", arguments: max(0, grid.contentOffset.y + grid.adjustedContentInset.top))
  }

  private func publishTitleEdge() {
    let level = Int(max(0, min(8, ((grid.contentOffset.y + grid.adjustedContentInset.top) / 3).rounded())))
    guard lastTitleEdge != level else { return }
    lastTitleEdge = level
    connection.send("titleEdge", arguments: level)
  }

  private func loadCover(id: String, url: String, completion: @escaping (UIImage?, Bool) -> Void) {
    if let image = pictures.object(forKey: url as NSString) { completion(image, true); return }
    if imageWaiters[url] != nil {
      imageWaiters[url]?.append(completion)
      return
    }
    imageWaiters[url] = [completion]
    connection.send("image", arguments: id) { [weak self] result in
      guard let self else { return }
      guard let bytes = (result as? FlutterStandardTypedData)?.data else {
        self.completeCover(url, image: nil)
        return
      }
      self.imageQueue.async { [weak self] in
        let source = CGImageSourceCreateWithData(bytes as CFData, nil)
        let decoded = source.flatMap {
          CGImageSourceCreateThumbnailAtIndex($0, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720,
            kCGImageSourceShouldCacheImmediately: true,
          ] as CFDictionary)
        }.map { UIImage(cgImage: $0) }
        let flightBytes = decoded?.jpegData(compressionQuality: 0.80)
        DispatchQueue.main.async { [weak self] in
          if let flightBytes {
            self?.flightPictures.setObject(flightBytes as NSData, forKey: url as NSString, cost: flightBytes.count)
          }
          self?.completeCover(url, image: decoded)
        }
      }
    }
  }

  private func completeCover(_ url: String, image: UIImage?) {
    if let image, let bitmap = image.cgImage {
      pictures.setObject(image, forKey: url as NSString, cost: bitmap.bytesPerRow * bitmap.height)
    }
    imageWaiters.removeValue(forKey: url)?.forEach { $0(image, false) }
  }
}

/// The refresh control can temporarily adjust the scroll view's insets.
final class JHScrollViewportInsets {
  private var base: UIEdgeInsets?
  private(set) var isApplying = false

  func apply(_ content: UIEdgeInsets, indicators: UIEdgeInsets, to scroll: UIScrollView) {
    guard base != content else { return }
    let previousTop = scroll.adjustedContentInset.top
    let offset = scroll.contentOffset
    let refreshInset = base.map { scroll.contentInset.top - $0.top } ?? 0
    base = content
    isApplying = true
    scroll.contentInset = UIEdgeInsets(top: content.top + refreshInset, left: content.left,
                                      bottom: content.bottom, right: content.right)
    scroll.verticalScrollIndicatorInsets = indicators
    let delta = scroll.adjustedContentInset.top - previousTop
    if delta != 0, !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating, scroll.refreshControl?.isRefreshing != true {
      scroll.contentOffset = CGPoint(x: offset.x, y: offset.y - delta)
    }
    isApplying = false
  }
}

private final class JHGalleryLayout: UICollectionViewLayout {
  private var frames: [UICollectionViewLayoutAttributes] = []
  private var columnFrames: [[UICollectionViewLayoutAttributes]] = []
  private var height: CGFloat = 0
  var headerHeight: CGFloat = 0
  private var header: UICollectionViewLayoutAttributes?
  private var inGrid = false
  private var requestedColumns = 0
  private var columnWidth: CGFloat = 150
  private var rowHeight: CGFloat = 125
  private var trailing: CGFloat = 0
  private var style = JHGalleryCardStyle([:])
  private var cards: [[String: Any]?] = []

  func configure(grid: Bool, requestedColumns: Int, columnWidth: CGFloat, rowHeight: CGFloat, trailing: CGFloat,
                 style: JHGalleryCardStyle, cards: [[String: Any]?]) {
    inGrid = grid
    self.requestedColumns = requestedColumns
    self.columnWidth = columnWidth
    self.rowHeight = rowHeight
    self.trailing = trailing
    self.style = style
    self.cards = cards
    invalidateLayout()
  }

  override func prepare() {
    guard let collectionView else { return }
    let margin: CGFloat = 10
    let columnSpacing: CGFloat = 5
    let rowSpacing: CGFloat = inGrid && style.mode != "waterfallFlowBig" ? 5 : 10
    let available = max(1, collectionView.bounds.width - margin - (trailing > 0 ? trailing : margin))
    let columnCount = inGrid ? max(1, min(12, requestedColumns > 0 ? requestedColumns : Int(ceil(available / columnWidth)))) : 1
    let width = max(1, (available - (CGFloat(columnCount) - 1) * columnSpacing) / CGFloat(columnCount))
    if headerHeight > 0 {
      let attributes = UICollectionViewLayoutAttributes(
        forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, with: IndexPath(item: 0, section: 0)
      )
      attributes.frame = CGRect(x: 0, y: 0, width: collectionView.bounds.width, height: headerHeight)
      header = attributes
    } else {
      header = nil
    }
    var ends = Array(repeating: headerHeight + 5, count: columnCount)
    columnFrames = Array(repeating: [], count: columnCount + 1)
    frames = []
    for (index, card) in cards.enumerated() {
      let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
      if let card {
        let column = ends.indices.min { ends[$0] < ends[$1] } ?? 0
        let x = margin + CGFloat(column) * (width + columnSpacing)
        let height = inGrid ? style.gridHeight(for: card, width: width) : rowHeight
        attributes.frame = CGRect(x: x, y: ends[column], width: width, height: height)
        columnFrames[column].append(attributes)
        ends[column] = attributes.frame.maxY + rowSpacing
      } else {
        let y = ends.max() ?? 0
        attributes.frame = CGRect(x: margin, y: y, width: available, height: 64)
        columnFrames[columnCount].append(attributes)
        ends[0] = attributes.frame.maxY
      }
      frames.append(attributes)
    }
    height = ends.max() ?? 0
  }

  override var collectionViewContentSize: CGSize { CGSize(width: collectionView?.bounds.width ?? 0, height: height) }

  override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
    newBounds.width != collectionView?.bounds.width
  }

  override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
    frames.indices.contains(indexPath.item) ? frames[indexPath.item] : nil
  }

  override func layoutAttributesForSupplementaryView(ofKind elementKind: String, at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
    guard elementKind == UICollectionView.elementKindSectionHeader, header?.indexPath == indexPath else { return nil }
    return header
  }

  override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
    var visible: [UICollectionViewLayoutAttributes] = []
    if let header, header.frame.intersects(rect) { visible.append(header) }
    for column in columnFrames {
      var lower = 0
      var upper = column.count
      while lower < upper {
        let mid = (lower + upper) / 2
        if column[mid].frame.maxY < rect.minY { lower = mid + 1 } else { upper = mid }
      }
      for attributes in column.dropFirst(lower) {
        if attributes.frame.minY > rect.maxY { break }
        if attributes.frame.intersects(rect) { visible.append(attributes) }
      }
    }
    return visible
  }
}

private struct JHGalleryCardStyle {
  let mode: String
  let title: UIFont
  let body: UIFont
  let category: UIFont
  let tag: UIFont
  let maxCover: CGFloat

  init(_ data: [String: Any]) {
    mode = data["visual"] as? String ?? "listWithTags"
    func size(_ key: String, _ fallback: CGFloat) -> CGFloat {
      CGFloat(truncating: data[key] as? NSNumber ?? NSNumber(value: Double(fallback)))
    }
    title = .systemFont(ofSize: size("titleSize", 15))
    body = .systemFont(ofSize: size("bodySize", 12))
    category = .systemFont(ofSize: size("categorySize", 15))
    tag = .systemFont(ofSize: size("tagSize", 12))
    maxCover = size("gridMaxCoverHeight", 400)
  }

  var grid: Bool { mode.hasPrefix("waterfallFlow") }
  var big: Bool { mode == "waterfallFlowBig" }
  var medium: Bool { mode == "waterfallFlowMedium" }
  var round: Bool { !mode.hasPrefix("flat") }
  var tagLine: CGFloat { max(grid ? 14 : 20, ceil(tag.lineHeight) + 4) }
  var starSize: CGFloat { grid ? 11 : 16 }
  var footerRow: CGFloat { max(grid ? 14 : 22, ceil(category.lineHeight) + 3, ceil(body.lineHeight)) }

  func tagRows(count: Int, width: CGFloat) -> Int {
    guard count > 0 else { return 0 }
    return grid ? min(3, max(1, Int(ceil(CGFloat(count) * 32 / max(1, width))))) : 3
  }

  func titleHeight(_ text: String, width: CGFloat) -> CGFloat {
    let preferred = (text as NSString).boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: title], context: nil).height
    return min(ceil(preferred), ceil(title.lineHeight) * (grid ? 3 : 2))
  }

  func coverHeight(for card: [String: Any], width: CGFloat) -> CGFloat {
    let ratio = CGFloat(truncating: card["ratio"] as? NSNumber ?? 1.333)
    return min(maxCover, max(1, width * ratio))
  }

  func gridHeight(for card: [String: Any], width: CGFloat) -> CGFloat {
    let boxWidth = max(1, width - 8)
    let image = coverHeight(for: card, width: boxWidth)
    if !big { return image + (medium ? footerRow + 4 : 0) + 8 }
    let tags = card["tags"] as? [[String: Any]] ?? []
    let rows = tagRows(count: tags.count, width: boxWidth - 12)
    let tagHeight = rows > 0 ? CGFloat(rows) * (tagLine + 4) : 0
    return image + footerRow + titleHeight(card["title"] as? String ?? "", width: boxWidth - 12) + tagHeight + 24
  }
}

private final class JHGalleryListCell: UICollectionViewCell {
  let cover = UIImageView()
  private let title = UILabel()
  private let uploader = UILabel()
  private let languageChip = UILabel()
  private let counts = UILabel()
  private let time = UILabel()
  private let category = UILabel()
  private let stars = UIStackView()
  private let heart = UIImageView(image: UIImage(systemName: "heart.fill"))
  private let download = UIImageView(image: UIImage(systemName: "arrow.down.circle.fill"))
  private let progressTrack = CAShapeLayer()
  private let progressFill = CAShapeLayer()
  var readProgress: CGFloat = 0 {
    didSet {
      if oldValue != readProgress { setNeedsLayout() }
    }
  }
  private let tagScroll = UIScrollView()
  private let blocked = UILabel()
  private let line = UIView()
  private let activity = UIActivityIndicatorView(style: .medium)
  private var tagViews: [UILabel] = []
  private var style = JHGalleryCardStyle([:])
  private var row: [String: Any] = [:]
  private var coverRight = false
  private var coverWidth: CGFloat = 140
  private var status = false
  private(set) var imageKey: String?
  private(set) var galleryID: String?
  var coverPreview: NSData?
  var activate: (() -> Bool)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    cover.contentMode = .scaleAspectFit
    cover.clipsToBounds = true
    title.lineBreakMode = .byTruncatingTail
    uploader.lineBreakMode = .byTruncatingTail
    time.textAlignment = .right
    counts.textAlignment = .right
    for label in [category, languageChip] {
      label.textAlignment = .center
      label.clipsToBounds = true
      label.layer.cornerRadius = 4
    }
    for _ in 0..<5 {
      let star = UIImageView()
      star.contentMode = .scaleAspectFit
      stars.addArrangedSubview(star)
    }
    stars.distribution = .fillEqually
    heart.contentMode = .scaleAspectFit
    download.contentMode = .scaleAspectFit
    tagScroll.showsHorizontalScrollIndicator = false
    tagScroll.contentInsetAdjustmentBehavior = .never
    tagScroll.isDirectionalLockEnabled = true
    blocked.textAlignment = .center
    blocked.numberOfLines = 2
    [cover, title, uploader, counts, time, category, languageChip, download, heart, stars, tagScroll, blocked, line, activity].forEach(contentView.addSubview)
    contentView.clipsToBounds = true
    for progress in [progressTrack, progressFill] {
      progress.fillColor = nil
      progress.lineWidth = 2
      contentView.layer.addSublayer(progress)
    }
    progressTrack.isHidden = true
    progressFill.isHidden = true
    isAccessibilityElement = true
    accessibilityTraits = [.button]
  }

  required init?(coder: NSCoder) { nil }

  override func accessibilityActivate() -> Bool { activate?() ?? false }

  func tagScrollContains(_ point: CGPoint) -> Bool {
    !tagScroll.isHidden && tagScroll.contentSize.width > tagScroll.bounds.width &&
      tagScroll.bounds.contains(convert(point, to: tagScroll))
  }

  override func prepareForReuse() {
    super.prepareForReuse()
    imageKey = nil
    coverPreview = nil
    galleryID = nil
    activate = nil
    cover.image = nil
    cover.alpha = 1
    readProgress = 0
    tagScroll.contentOffset = .zero
  }

  func showCard(_ row: [String: Any], theme: [String: Any]) {
    status = false
    self.row = row
    galleryID = row["id"] as? String
    let key = row["cover"] as? String
    if imageKey != key {
      cover.image = nil
      coverPreview = nil
    }
    imageKey = key
    style = JHGalleryCardStyle(theme)
    coverRight = theme["coverRight"] as? Bool == true
    coverWidth = CGFloat(truncating: theme["coverWidth"] as? NSNumber ?? 140)
    let fill = jhDetailColor(theme[style.grid ? "surface" : "background"]) ?? .systemBackground
    let isDark = theme["dark"] as? Bool == true
    let isPureBlack = theme["pureBlack"] as? Bool == true || (isDark && Self.isPureBlackColor(fill))
    contentView.backgroundColor = fill
    contentView.layer.cornerRadius = style.round ? (style.grid ? (style.big ? 12 : 8) : 15) : 0
    if style.round && isPureBlack {
      contentView.layer.borderWidth = 0.5
      contentView.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
    } else {
      contentView.layer.borderWidth = 0
      contentView.layer.borderColor = nil
    }
    let fallbackShadow = isDark ? UIColor.white.withAlphaComponent(isPureBlack ? 0.30 : 0.20) : UIColor.black.withAlphaComponent(0.18)
    let shadowColor = isPureBlack
      ? (jhDetailColor(theme["shadow"]) ?? fallbackShadow)
      : (jhDetailColor(theme["shadow"]) ?? fallbackShadow)
    layer.shadowColor = shadowColor.cgColor
    layer.shadowOpacity = style.round ? 1 : 0
    layer.shadowRadius = isPureBlack ? 3.5 : 3
    layer.shadowOffset = CGSize(width: 2, height: 2)
    let ink = jhDetailColor(theme["foreground"]) ?? .label
    let secondary = jhDetailColor(theme["secondary"]) ?? .secondaryLabel
    let categoryFill = jhDetailColor(row["categoryColor"]) ?? .secondarySystemFill
    cover.backgroundColor = jhDetailColor(theme["coverFill"])
    title.font = style.title
    title.numberOfLines = style.grid ? 3 : 2
    title.textColor = ink
    title.text = row["title"] as? String
    title.textAlignment = .natural
    uploader.font = style.body
    uploader.text = row["uploader"] as? String
    uploader.textColor = secondary
    let language = row["language"] as? String
    let pages = row["pages"] as? String
    counts.font = style.body
    counts.text = [style.grid && !style.big ? nil : language, pages].compactMap { $0 }.joined(separator: " ")
    counts.textColor = secondary
    time.font = style.body
    time.textColor = secondary
    if let date = row["time"] as? String {
      time.attributedText = NSAttributedString(string: date, attributes: row["expunged"] as? Bool == true ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue] : [:])
    } else {
      time.attributedText = nil
    }
    category.font = style.category
    category.backgroundColor = categoryFill
    category.textColor = .white
    category.text = row["category"] as? String
    let luminance = categoryFill.jhLuminance
    languageChip.font = style.body
    languageChip.text = language
    languageChip.backgroundColor = categoryFill
    languageChip.textColor = luminance >= 0.5 ? .black : .white
    let favorite = jhDetailColor(row["favoriteColor"])
    heart.tintColor = favorite
    download.tintColor = secondary
    progressTrack.strokeColor = secondary.withAlphaComponent(0.2).cgColor
    progressFill.strokeColor = secondary.cgColor
    let rating = (row["rating"] as? NSNumber)?.doubleValue ?? 0
    for (index, image) in stars.arrangedSubviews.enumerated() {
      guard let star = image as? UIImageView else { continue }
      let fraction = rating - Double(index)
      let state = fraction >= 0.75 ? 0 : fraction >= 0.25 ? 1 : 2
      let names = ["star.fill", "star.leadinghalf.filled", "star"]
      let icons = theme["starIcons"] as? [[String: Any]] ?? []
      let definition: [String: Any] = ["symbol": names[state], "icon": icons.indices.contains(state) ? icons[state] : [:]]
      star.image = jhToolbarImage(definition, size: style.starSize)
      let color = fraction < 0.25 ? "emptyStar" : (row["rated"] as? Bool == true ? "ratedStar" : "star")
      star.tintColor = jhDetailColor(theme[color]) ?? .systemOrange
    }
    line.backgroundColor = jhDetailColor(theme["divider"]) ?? .separator
    line.isHidden = style.round
    cover.isHidden = false
    title.isHidden = style.grid && !style.big
    uploader.isHidden = style.grid
    languageChip.isHidden = !style.grid || style.big || (language?.isEmpty ?? true)
    [counts, stars].forEach { $0.isHidden = style.grid && !style.big && !style.medium }
    time.isHidden = style.grid
    category.isHidden = style.grid && !style.big
    heart.isHidden = favorite == nil || stars.isHidden
    download.isHidden = row["downloaded"] as? Bool != true || stars.isHidden

    tagViews.forEach { $0.removeFromSuperview() }
    tagViews = (row["tags"] as? [[String: Any]] ?? []).map { tag in
      let pill = UILabel()
      pill.font = style.tag
      pill.text = tag["title"] as? String
      pill.textColor = jhDetailColor(tag["ink"] ?? NSNull()) ?? jhDetailColor(theme["tagInk"]) ?? .label
      pill.backgroundColor = jhDetailColor(tag["fill"] ?? NSNull()) ?? jhDetailColor(theme["tagFill"])
      pill.textAlignment = .center
      pill.lineBreakMode = .byTruncatingTail
      pill.layer.cornerRadius = style.grid ? 6 : 8
      pill.clipsToBounds = true
      tagScroll.addSubview(pill)
      return pill
    }
    tagScroll.isHidden = tagViews.isEmpty
    let isBlocked = row["blocked"] as? Bool == true
    blocked.isHidden = !isBlocked
    if isBlocked {
      cover.image = nil
      blocked.font = style.title
      blocked.textColor = ink
      blocked.text = "⊘\n" + (theme["filtered"] as? String ?? "")
      blocked.backgroundColor = fill.withAlphaComponent(0.94)
    }
    accessibilityLabel = isBlocked ? blocked.text : [title.text, uploader.text, category.text, counts.text].compactMap { $0 }.joined(separator: ", ")
    activity.stopAnimating()
    setNeedsLayout()
  }

  func showStatus(_ loading: String, empty: Bool, emptyLabel: String?, retryLabel: String?) {
    status = true
    imageKey = nil
    galleryID = nil
    layer.shadowOpacity = 0
    contentView.layer.borderWidth = 0
    contentView.layer.borderColor = nil
    contentView.backgroundColor = .clear
    contentView.subviews.forEach { $0.isHidden = true }
    title.isHidden = false
    title.textColor = .secondaryLabel
    title.textAlignment = .center
    title.text = loading == "error" ? retryLabel : empty && loading != "loading" ? emptyLabel : nil
    accessibilityLabel = title.text
    activity.isHidden = loading != "loading"
    if loading == "loading" { activity.startAnimating() } else { activity.stopAnimating() }
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = contentView.bounds.width
    let h = contentView.bounds.height
    line.frame = CGRect(x: 0, y: h - 0.5, width: w, height: 0.5)
    if status {
      progressTrack.isHidden = true
      progressFill.isHidden = true
      title.frame = contentView.bounds
      activity.center = CGPoint(x: w / 2, y: h / 2)
      return
    }
    blocked.frame = contentView.bounds
    layer.shadowPath = style.round ? UIBezierPath(roundedRect: bounds, cornerRadius: contentView.layer.cornerRadius).cgPath : nil
    if style.grid {
      layoutGrid(width: w, height: h)
    } else {
      layoutList(width: w, height: h)
    }
  }

  private func layoutList(width: CGFloat, height: CGFloat) {
    let imageWidth = min(coverWidth, max(1, width - 80))
    cover.frame = CGRect(x: coverRight ? width - imageWidth : 0, y: 0, width: imageWidth, height: height)
    let x = coverRight ? 6 : imageWidth + 6
    let available = max(1, width - imageWidth - 16)
    let titleHeight = style.titleHeight(title.text ?? "", width: available)
    title.frame = CGRect(x: x, y: 6, width: available, height: titleHeight)
    let uploaderHeight = uploader.text?.isEmpty != false ? 0 : ceil(style.body.lineHeight) + 2
    uploader.frame = CGRect(x: x, y: title.frame.maxY + 2, width: available, height: uploaderHeight)
    let footer = height - 5 - style.footerRow - max(16, ceil(style.body.lineHeight))
    if !tagScroll.isHidden {
      let rows = style.tagRows(count: tagViews.count, width: available)
      let desired = CGFloat(rows) * (style.tagLine + 4) - 4
      let room = max(0, footer - uploader.frame.maxY - 6)
      let top = uploader.frame.maxY + 3 + max(0, room - desired) / 2
      layoutTags(x: x, y: top, width: available, height: min(room, desired))
    }
    layoutInformation(x: x, y: footer, width: available, withCategory: true, inlineStars: false)
    let starY = footer + style.footerRow + 1
    let starsWidth = min(available * 0.52, style.starSize * 5)
    stars.frame = CGRect(x: x, y: starY, width: starsWidth, height: style.starSize)
    time.frame = CGRect(x: stars.frame.maxX + 3, y: starY, width: max(0, available - starsWidth - 3), height: style.starSize)
  }

  private func layoutGrid(width: CGFloat, height: CGFloat) {
    let coverWidth = max(1, width - 8)
    let coverHeight = style.coverHeight(for: row, width: coverWidth)
    cover.frame = CGRect(x: 4, y: 4, width: coverWidth, height: coverHeight)
    if !languageChip.isHidden {
      let w = languageChip.intrinsicContentSize.width + 8
      languageChip.frame = CGRect(x: cover.frame.maxX - w - 4, y: cover.frame.maxY - 17, width: w, height: 13)
    }
    guard style.big || style.medium else { return }
    let x: CGFloat = 10
    let available = max(1, width - 20)
    let top = cover.frame.maxY + (style.big ? 6 : 2)
    layoutInformation(x: x, y: top, width: available, withCategory: style.big, inlineStars: true)
    if style.big {
      let titleTop = top + style.footerRow + 4
      let titleHeight = style.titleHeight(title.text ?? "", width: available)
      title.frame = CGRect(x: x, y: titleTop, width: available, height: titleHeight)
      if !tagScroll.isHidden {
        let tagTop = title.frame.maxY + 4
        layoutTags(x: x, y: tagTop, width: available, height: max(0, height - tagTop - 5))
      }
    }
  }

  private func layoutInformation(x: CGFloat, y: CGFloat, width: CGFloat, withCategory: Bool, inlineStars: Bool) {
    let rowHeight = style.footerRow
    let badgeHeight = min(rowHeight, ceil(style.category.lineHeight) + (style.grid ? 2 : 5))
    var left = x
    if inlineStars {
      let starsWidth = min(width * 0.46, style.starSize * 5)
      stars.frame = CGRect(x: x, y: y + (rowHeight - style.starSize) / 2, width: starsWidth, height: style.starSize)
      left = stars.frame.maxX + 3
    }
    let countWidth = min(max(0, width * 0.45), counts.intrinsicContentSize.width)
    let right = x + width
    counts.frame = CGRect(x: right - countWidth, y: y, width: countWidth, height: rowHeight)
    var iconsEnd = counts.frame.minX - 4
    for icon in [heart, download] where !icon.isHidden {
      icon.frame = CGRect(x: iconsEnd - 11, y: y + (rowHeight - 11) / 2, width: 11, height: 11)
      iconsEnd -= 15
    }
    if withCategory {
      let badgeWidth = min(max(1, iconsEnd - left), category.intrinsicContentSize.width + 6)
      category.frame = CGRect(x: left, y: y + (rowHeight - badgeHeight) / 2, width: badgeWidth, height: badgeHeight)
    }
    let showsProgress = !style.grid && readProgress > 0 && iconsEnd - category.frame.maxX >= 13
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    progressTrack.isHidden = !showsProgress
    progressFill.isHidden = !showsProgress
    if showsProgress {
      let path = UIBezierPath(arcCenter: CGPoint(x: iconsEnd - 5, y: y + rowHeight / 2),
                              radius: 3.5, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
      progressTrack.path = path
      progressFill.path = path
      progressFill.strokeEnd = readProgress
    }
    CATransaction.commit()
  }

  private func layoutTags(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
    tagScroll.frame = CGRect(x: x, y: y, width: width, height: height)
    let rows = min(style.tagRows(count: tagViews.count, width: width), max(1, Int((height + 4) / (style.tagLine + 4))))
    var ends = Array(repeating: CGFloat.zero, count: rows)
    guard !ends.isEmpty else { return }
    for label in tagViews {
      let lane = ends.indices.min { ends[$0] < ends[$1] } ?? 0
      let chipWidth = min(width, label.intrinsicContentSize.width + (style.grid ? 8 : 12))
      label.frame = CGRect(x: ends[lane], y: CGFloat(lane) * (style.tagLine + 4), width: chipWidth, height: style.tagLine)
      ends[lane] = label.frame.maxX + 4
    }
    tagScroll.contentSize = CGSize(width: max(width, (ends.max() ?? 4) - 4), height: height)
  }

  private static func isPureBlackColor(_ color: UIColor) -> Bool {
    color.jhLuminance < 0.004
  }
}

private extension UIColor {
  var jhLuminance: CGFloat {
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    getRed(&red, green: &green, blue: &blue, alpha: nil)
    func linear(_ channel: CGFloat) -> CGFloat {
      channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }
}
