import Flutter
import UIKit

@available(iOS 26.0, *)
final class JHNativeMenuFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    JHNativeMenu(frame: frame, id: id, data: args as? [String: Any] ?? [:], messenger: messenger)
  }
}

@available(iOS 26.0, *)
final class JHNativeMenu: UIView, FlutterPlatformView, UITableViewDataSource, UITableViewDelegate {
  var isSectionReady: Bool {
    guard data["sectionTitle"] as? Bool == true else { return false }
    layoutIfNeeded()
    table.layoutIfNeeded()
    return !table.visibleCells.isEmpty
  }

  var isSubpageReady: Bool {
    guard data["sectionTitle"] as? Bool != true else { return false }
    layoutIfNeeded()
    table.layoutIfNeeded()
    return !table.visibleCells.isEmpty
  }

  func syncSectionScrollOffset(_ offset: CGFloat) {
    guard data["sectionTitle"] as? Bool == true else { return }
    layoutIfNeeded()
    table.layoutIfNeeded()
    let minY = -table.contentInset.top
    let maxY = max(minY, table.contentSize.height + table.contentInset.bottom - table.bounds.height)
    let targetY = min(max(minY, offset + minY), maxY)
    if abs(table.contentOffset.y - targetY) > 0.5 {
      table.contentOffset.y = targetY
    }
  }

  private let channel: FlutterMethodChannel
  private let table = UITableView(frame: .zero, style: .plain)
  private let header = JHDetailTitle()
  private var data: [String: Any] = [:]
  private var rows: [[String: Any]] = []
  private var firstScrollOffset: CGFloat = 0
  private lazy var backSwipe = JHSurfaceBackSwipe { [weak self] method, value in
    self?.channel.invokeMethod(method, arguments: value)
  }
  private lazy var singleMotion = JHSingleMotionObserver(
    onStart: { [weak self] in
      guard let self else { return }
      self.firstScrollOffset = self.table.contentOffset.y
    },
    onMotion: { [weak self] _, delta in
      guard let self, abs(delta.y) >= abs(delta.x) else { return }
      jhApplySingleMotion(to: self.table, start: self.firstScrollOffset, delta: delta.y, horizontal: false)
    }
  )

  init(frame: CGRect, id: Int64, data: [String: Any], messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "jhentai/native_menu/\(id)", binaryMessenger: messenger)
    super.init(frame: frame)
    table.register(JHNativeMenuCell.self, forCellReuseIdentifier: "command")
    table.register(JHSettingRowCell.self, forCellReuseIdentifier: "sectionRow")
    table.dataSource = self
    table.delegate = self
    table.rowHeight = UITableView.automaticDimension
    table.estimatedRowHeight = 56
    table.sectionHeaderTopPadding = 0
    table.separatorStyle = .none
    table.insetsContentViewsToSafeArea = false
    table.contentInsetAdjustmentBehavior = .never
    table.automaticallyAdjustsScrollIndicatorInsets = false
    table.bottomEdgeEffect.isHidden = true
    addSubview(table)
    addSubview(header)
    addGestureRecognizer(backSwipe.recognizer)
    addGestureRecognizer(singleMotion)
    table.panGestureRecognizer.require(toFail: backSwipe.recognizer)
    header.installSoftEdge(for: table)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "configure", let data = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.configure(data)
      result(nil)
    }
    configure(data)
  }

  required init?(coder: NSCoder) { nil }
  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { self }

  private func number(_ name: String) -> CGFloat { CGFloat(truncating: data[name] as? NSNumber ?? 0) }

  private func configure(_ next: [String: Any]) {
    guard !NSDictionary(dictionary: data).isEqual(to: next) else { return }
    let rowKeys = ["rows", "rowTitleSize", "rowSubtitleSize", "foreground", "secondary", "accent", "bodyRight", "choiceIcon"]
    let reload = !NSDictionary(dictionary: data.filter { rowKeys.contains($0.key) })
      .isEqual(to: next.filter { rowKeys.contains($0.key) })
    data = next
    rows = next["rows"] as? [[String: Any]] ?? []
    table.rowHeight = next["sectionTitle"] as? Bool == true ? 56 : UITableView.automaticDimension
    overrideUserInterfaceStyle = next["dark"] as? Bool == true ? .dark : .light
    backSwipe.recognizer.isEnabled = next["swipeBack"] as? Bool == true
    let color = jhDetailColor(next["background"]) ?? .systemBackground
    backgroundColor = color
    table.backgroundColor = color
    header.apply(next, foreground: jhDetailColor(next["foreground"]) ?? .label) { [weak self] action in
      self?.channel.invokeMethod("action", arguments: action)
    }
    setNeedsLayout()
    if reload { table.reloadData() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    table.frame = bounds
    let height = number("height")
    header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
    // A parent navigation bar can already end this pane above the home area.
    let homeClearance = window.map { window in
      let safeBottom = convert(window.safeAreaLayoutGuide.layoutFrame, from: window).maxY
      return max(0, bounds.maxY - safeBottom)
    } ?? number("bodyBottom")
    let railClearance = jhSettingsRailBottom(in: self, trailing: number("bodyRight"))
    let bottom = max(homeClearance, railClearance)
    let insets = UIEdgeInsets(top: height + number("rowTopSpacing"), left: 0, bottom: bottom + 16, right: 0)
    if table.contentInset != insets {
      let topChanged = table.contentInset.top != insets.top
      let offset = table.contentOffset.y + table.contentInset.top
      table.contentInset = insets
      if topChanged, !table.isTracking, !table.isDecelerating { table.contentOffset.y = offset - insets.top }
      table.verticalScrollIndicatorInsets = UIEdgeInsets(top: insets.top, left: 0, bottom: bottom, right: 0)
    }
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let row = rows[indexPath.row]
    if data["sectionTitle"] as? Bool == true,
       row["subtitle"] == nil,
       row["isOn"] == nil,
       row["choices"] == nil,
       row["trailingIcon"] == nil {
      let cell = tableView.dequeueReusableCell(withIdentifier: "sectionRow", for: indexPath) as! JHSettingRowCell
      let titleSize = number("rowTitleSize")
      cell.configure(
        row: row,
        foreground: jhDetailColor(data["foreground"]) ?? .label,
        secondary: jhDetailColor(data["secondary"]) ?? .secondaryLabel,
        fontSize: titleSize > 0 ? titleSize : 16,
        trailingInset: max(16, number("bodyRight"))
      )
      cell.accessibilityIdentifier = row["id"] as? String
      cell.selectionStyle = row["selectable"] as? Bool != false ? .default : .none
      return cell
    }
    let cell = tableView.dequeueReusableCell(withIdentifier: "command", for: indexPath) as! JHNativeMenuCell
    let foreground = jhDetailColor(data["foreground"]) ?? .label
    let secondary = jhDetailColor(data["secondary"]) ?? .secondaryLabel
    let titleSize = number("rowTitleSize")
    let subtitleSize = number("rowSubtitleSize")
    let config = jhBuildMenuRowConfig(
      row: row,
      foreground: foreground,
      secondary: secondary,
      titleSize: titleSize > 0 ? titleSize : 16,
      subtitleSize: subtitleSize > 0 ? subtitleSize : 14
    )
    cell.accessibilityIdentifier = row["id"] as? String
    let control = jhBuildMenuRowControl(
      row: row,
      accent: jhDetailColor(data["accent"]),
      secondary: secondary,
      choiceIcon: data["choiceIcon"]
    ) { [weak self] action in
      self?.channel.invokeMethod("action", arguments: action)
    }
    let trailingIcon = jhToolbarImage(["icon": row["trailingIcon"] as Any], size: 24)
    let decoration: UIImageView? = trailingIcon.map { image in
      let view = UIImageView(image: image)
      view.tintColor = secondary
      view.isAccessibilityElement = false
      return view
    }
    cell.install(config, trailing: control ?? decoration, rightClearance: number("bodyRight"), availableWidth: table.bounds.width)
    cell.selectionStyle = control == nil && row["selectable"] as? Bool != false ? .default : .none
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    table.deselectRow(at: indexPath, animated: true)
    guard !singleMotion.suppressesTaps else { return }
    let row = rows[indexPath.row]
    guard row["selectable"] as? Bool != false, row["isOn"] == nil, row["choices"] == nil else { return }
    channel.invokeMethod("action", arguments: row["id"])
  }

  func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                 point: CGPoint) -> UIContextMenuConfiguration? {
    let row = rows[indexPath.row]
    guard row["destructiveAction"] as? Bool == true, let id = row["id"] as? String else { return nil }
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
      UIMenu(children: [UIAction(title: row["title"] as? String ?? "", image: UIImage(systemName: "trash.fill"),
                                  attributes: .destructive) { [weak self] _ in
        self?.channel.invokeMethod("action", arguments: "\(id):destructive")
      }])
    }
  }
}

@available(iOS 26.0, *)
func jhBuildMenuRowConfig(
  row: [String: Any],
  foreground: UIColor,
  secondary: UIColor,
  titleSize: CGFloat = 16,
  subtitleSize: CGFloat = 14
) -> UIListContentConfiguration {
  var config = UIListContentConfiguration.subtitleCell()
  config.text = row["title"] as? String
  config.secondaryText = row["subtitle"] as? String
  config.textProperties.color = foreground
  config.secondaryTextProperties.color = secondary
  config.textProperties.numberOfLines = 0
  config.secondaryTextProperties.numberOfLines = 0
  config.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: titleSize))
  config.secondaryTextProperties.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: subtitleSize))
  config.image = jhToolbarImage(row, size: 24)
  config.imageProperties.tintColor = secondary
  config.imageProperties.reservedLayoutSize = CGSize(width: 24, height: 24)
  config.imageProperties.maximumSize = CGSize(width: 24, height: 24)
  config.imageToTextPadding = 16
  config.directionalLayoutMargins = .zero
  return config
}

@available(iOS 26.0, *)
func jhBuildMenuRowControl(
  row: [String: Any],
  accent: UIColor?,
  secondary: UIColor,
  choiceIcon: Any?,
  onAction: @escaping (String) -> Void
) -> UIView? {
  guard let id = row["id"] as? String else { return nil }
  if let isOn = row["isOn"] as? Bool {
    let toggle = UISwitch()
    toggle.isOn = isOn
    toggle.onTintColor = accent
    toggle.accessibilityLabel = row["title"] as? String
    toggle.addAction(UIAction { [weak toggle] _ in
      guard let toggle else { return }
      let value = toggle.isOn
      if row["canChange"] as? Bool == false { toggle.setOn(isOn, animated: true) }
      onAction("\(id):\(value)")
    }, for: .valueChanged)
    return toggle
  }
  if let options = row["choices"] as? [[String: Any]] {
    var config = UIButton.Configuration.plain()
    config.title = row["value"] as? String
    config.titleLineBreakMode = .byWordWrapping
    config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 0)
    config.imagePlacement = .trailing
    config.image = jhToolbarImage(["symbol": "chevron.down", "icon": choiceIcon as Any], size: 24)
    config.baseForegroundColor = secondary
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var attributes = $0
      attributes.font = .systemFont(ofSize: 14)
      return attributes
    }
    let button = UIButton(configuration: config)
    button.accessibilityLabel = row["title"] as? String
    button.accessibilityValue = config.title
    button.showsMenuAsPrimaryAction = true
    button.menu = UIMenu(children: options.compactMap { item in
      guard let choice = item["id"] as? String, let title = item["title"] as? String else { return nil }
      let enabled = item["enabled"] as? Bool ?? true
      let selected = item["selected"] as? Bool ?? false
      return UIAction(title: title, attributes: enabled ? [] : .disabled, state: selected ? .on : .off) { _ in
        onAction(choice)
      }
    })
    return button
  }
  return nil
}

@available(iOS 26.0, *)
final class JHNativeMenuCell: UITableViewCell {
  private let row = UIStackView()
  private let text = UIListContentView(configuration: .subtitleCell())
  private var trailing: UIView?
  private var right: NSLayoutConstraint!

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    insetsLayoutMarginsFromSafeArea = false
    contentView.insetsLayoutMarginsFromSafeArea = false
    row.insetsLayoutMarginsFromSafeArea = false
    text.insetsLayoutMarginsFromSafeArea = false
    row.alignment = .center
    row.spacing = 12
    row.translatesAutoresizingMaskIntoConstraints = false
    row.addArrangedSubview(text)
    text.setContentHuggingPriority(.defaultLow, for: .horizontal)
    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    contentView.addSubview(row)
    right = row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      right,
      row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
      row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
      contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func install(_ config: UIListContentConfiguration, trailing: UIView?, rightClearance: CGFloat, availableWidth: CGFloat) {
    text.configuration = config
    right.constant = -(16 + rightClearance)
    let menu = trailing as? UIButton
    let rowWidth = max(1, availableWidth - 32 - rightClearance)
    let stacked = menu.map { $0.intrinsicContentSize.width + 12 > rowWidth * 0.42 } ?? false
    row.axis = stacked ? .vertical : .horizontal
    row.alignment = stacked ? .fill : .center
    row.spacing = stacked ? 0 : 12
    menu?.contentHorizontalAlignment = .trailing
    self.trailing?.removeFromSuperview()
    self.trailing = trailing
    if let trailing {
      row.addArrangedSubview(trailing)
      trailing.setContentHuggingPriority(.required, for: .horizontal)
      trailing.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
      if trailing is UIButton {
        if !stacked {
          trailing.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.45).isActive = true
        }
        trailing.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
      }
    }
  }
}

@available(iOS 26.0, *)
final class JHSettingRowCell: UITableViewCell {
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private var trailingConstraint: NSLayoutConstraint!

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    backgroundColor = .clear
    selectionStyle = .default
    insetsLayoutMarginsFromSafeArea = false
    preservesSuperviewLayoutMargins = false
    contentView.insetsLayoutMarginsFromSafeArea = false
    contentView.preservesSuperviewLayoutMargins = false

    iconView.contentMode = .scaleAspectFit
    iconView.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.numberOfLines = 1
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.adjustsFontForContentSizeCategory = true

    contentView.addSubview(iconView)
    contentView.addSubview(titleLabel)
    trailingConstraint = titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
    NSLayoutConstraint.activate([
      iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
      iconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 24),
      iconView.heightAnchor.constraint(equalToConstant: 24),
      titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 16),
      trailingConstraint,
      titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
    ])
  }

  required init?(coder: NSCoder) { nil }

  func configure(
    row: [String: Any],
    foreground: UIColor,
    secondary: UIColor,
    fontSize: CGFloat = 16,
    trailingInset: CGFloat
  ) {
    titleLabel.text = row["title"] as? String
    titleLabel.textColor = foreground
    titleLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: fontSize))
    iconView.image = jhToolbarImage(row, size: 24)
    iconView.tintColor = secondary
    trailingConstraint.constant = -max(16, trailingInset)
  }
}
