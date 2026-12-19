import Flutter
import UIKit

@available(iOS 27.1, *)
final class JHSearchFormController: UITableViewController {
  typealias Packet = [String: Any]
  private enum Row {
    case text(String, number: Bool = false)
    case pageRange
    case toggle(String, String)
    case choice(String, String, [Packet])
    case ratingSlider(String, String)
    case categoryGrid([JHCategoryPillItem])
    case favoriteGrid([JHCategoryPillItem])
    case suggestion(Packet)
    case tag(Int, Packet)
  }

  private let schema: Packet
  private let suggest: (String, @escaping FlutterResult) -> Void
  private let save: (String, Packet, @escaping (String?) -> Void) -> Void
  private let delete: ((@escaping (String?) -> Void) -> Void)?
  private let cancelled: () -> Void
  private var config: Packet
  private var name: String
  private var suggestions: [Packet] = []
  private var suggestionRequest: DispatchWorkItem?
  private var saving = false
  private var finished = false

  private static let categoryOrder = [
    "includeDoujinshi", "includeManga",
    "includeImageSet", "includeGameCg",
    "includeArtistCG", "includeCosplay",
    "includeNonH", "includeAsianPorn",
    "includeWestern", "includeMisc",
  ]

  init(schema: Packet, suggest: @escaping (String, @escaping FlutterResult) -> Void,
       save: @escaping (String, Packet, @escaping (String?) -> Void) -> Void,
       delete: ((@escaping (String?) -> Void) -> Void)? = nil, cancelled: @escaping () -> Void = {}) {
    self.schema = schema
    config = schema["config"] as? Packet ?? [:]
    name = schema["name"] as? String ?? ""
    self.suggest = suggest
    self.save = save
    self.delete = delete
    self.cancelled = cancelled
    super.init(style: .insetGrouped)
  }

  required init?(coder: NSCoder) { nil }

  private struct SectionModel {
    let id: String
    let title: String?
    let rows: [Row]
  }

  var formTitle: String { schema["title"] as? String ?? "" }
  var hasDeleteAction: Bool { delete != nil }
  var isFavoriteForm: Bool { isFavorite }
  func formLabel(_ key: String) -> String { label(key) }

  private var palette: Packet { schema["palette"] as? Packet ?? [:] }
  private var isDark: Bool {
    if let dark = palette["dark"] as? Bool { return dark }
    return traitCollection.userInterfaceStyle == .dark
  }
  private var sheetBackground: UIColor {
    isDark ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .systemGroupedBackground
  }
  private var cardBackground: UIColor {
    isDark ? UIColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1) : .secondarySystemGroupedBackground
  }
  private var foregroundColor: UIColor {
    jhDetailColor(palette["foreground"]) ?? (isDark ? .white : .label)
  }
  private var secondaryColor: UIColor {
    jhDetailColor(palette["secondary"]) ?? .secondaryLabel
  }
  private var accentColor: UIColor {
    jhDetailColor(palette["accent"]) ?? .tintColor
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = formTitle
    overrideUserInterfaceStyle = isDark ? .dark : .light
    view.backgroundColor = sheetBackground
    tableView.backgroundColor = sheetBackground
    tableView.separatorColor = jhDetailColor(palette["divider"]) ?? .separator
    tableView.keyboardDismissMode = .onDrag
    tableView.insetsContentViewsToSafeArea = false
    tableView.insetsLayoutMarginsFromSafeArea = false
    tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
    tableView.separatorInsetReference = .fromCellEdges
    tableView.separatorInset = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
    tableView.estimatedRowHeight = 38
    tableView.sectionHeaderTopPadding = 0
    tableView.sectionFooterHeight = 2
    tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
    tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: CGFloat.leastNormalMagnitude))
    tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: CGFloat.leastNormalMagnitude))
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    let dismissing = isBeingDismissed || parent?.isBeingDismissed == true || navigationController?.isBeingDismissed == true
    if !finished, dismissing {
      finished = true
      cancelled()
    }
  }

  func triggerCancel() {
    guard !saving, !finished else { return }
    finished = true
    (parent ?? self).dismiss(animated: true, completion: cancelled)
  }

  func triggerReset() { reset() }
  func triggerConfirm() { confirm() }
  func triggerDelete() { confirmDeletion() }

  func estimatedContentHeight() -> CGFloat {
    if isFavorite {
      let rows = max(1, (favoriteItems().count + 1) / 2)
      return 38 + 20 + CGFloat(rows) * 32 + 20
    }
    // identity (38) + category header (20) + 5 rows * 32 (160) + 8 compact option rows * 38 (304) + gaps (22)
    return 544
  }

  private func label(_ key: String) -> String { (schema["labels"] as? [String: String])?[key] ?? key }

  private var isFavorite: Bool { config["searchType"] as? Int == schema["favoriteType"] as? Int }

  private func categoryItems() -> [JHCategoryPillItem] {
    let categories = schema["categories"] as? [String: String] ?? [:]
    let colors = schema["categoryColors"] as? [String: Any] ?? [:]
    return Self.categoryOrder.compactMap { id in
      guard let title = categories[id] else { return nil }
      let color: UIColor = id == "includeMisc" ? .white : (jhDetailColor(colors[id]) ?? .systemBlue)
      return JHCategoryPillItem(id: id, title: title, color: color, selected: config[id] as? Bool == true)
    }
  }

  private func favoriteItems() -> [JHCategoryPillItem] {
    let options = (schema["favoriteCategories"] as? [Packet] ?? []).filter { ($0["value"] as? Int ?? -1) >= 0 }
    let colors = schema["favoriteCategoryColors"] as? [Any] ?? []
    let current = config["searchFavoriteCategoryIndex"] as? Int
    return options.compactMap { option in
      guard let index = option["value"] as? Int, let title = option["title"] as? String else { return nil }
      let color = colors.indices.contains(index) ? (jhDetailColor(colors[index]) ?? .systemBlue) : .systemBlue
      let selected = current == nil || current == index
      return JHCategoryPillItem(id: String(index), title: title, color: color, selected: selected)
    }
  }

  private var hasTagsSection: Bool {
    !(config["tags"] as? [Packet] ?? []).isEmpty || !suggestions.isEmpty
  }

  private var sections: [SectionModel] {
    var identity: [Row] = []
    if schema["mode"] as? String != "filter" { identity.append(.text("quickSearchName")) }
    if schema["mode"] as? String == "add" {
      identity.append(.choice("searchType", label("category"), schema["types"] as? [Packet] ?? []))
    }
    identity.append(.text("keyword"))
    let tags = config["tags"] as? [Packet] ?? []
    let suggestionsAndTags = tags.enumerated().map { Row.tag($0.offset, $0.element) } + suggestions.map(Row.suggestion)
    var result: [SectionModel] = [SectionModel(id: "identity", title: nil, rows: identity)]
    if !suggestionsAndTags.isEmpty {
      result.append(SectionModel(id: "tags", title: nil, rows: suggestionsAndTags))
    }
    if isFavorite {
      result.append(SectionModel(id: "favorite", title: label("favorite"), rows: [.favoriteGrid(favoriteItems())]))
      return result
    }
    result.append(SectionModel(id: "category", title: label("category"), rows: [.categoryGrid(categoryItems())]))
    result.append(SectionModel(id: "options", title: nil, rows: [
      .choice("language", label("language"), schema["languages"] as? [Packet] ?? []),
      .toggle("searchExpungedGalleries", label("searchExpungedGalleries")),
      .toggle("onlyShowGalleriesWithTorrents", label("onlyShowGalleriesWithTorrents")),
      .pageRange,
      .ratingSlider("minimumRating", label("minimumRating")),
      .toggle("disableFilterForLanguage", label("disableFilterForLanguage")),
      .toggle("disableFilterForUploader", label("disableFilterForUploader")),
      .toggle("disableFilterForTags", label("disableFilterForTags")),
    ]))
    return result
  }

  override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

  override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }

  override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
    if sections[section].title == nil {
      return 4
    }
    return 20
  }

  override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
    switch sections[indexPath.section].rows[indexPath.row] {
    case .text, .pageRange, .ratingSlider, .toggle, .choice:
      return 38
    case .categoryGrid, .favoriteGrid, .suggestion, .tag:
      return UITableView.automaticDimension
    }
  }

  override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
    guard let title = sections[section].title else { return UIView() }
    let container = UIView()
    let heading = UILabel()
    heading.text = title
    heading.font = .systemFont(ofSize: 12, weight: .medium)
    heading.textColor = secondaryColor
    heading.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(heading)
    NSLayoutConstraint.activate([
      heading.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
      heading.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -14),
      heading.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
    ])
    return container
  }

  override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
    2
  }

  override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
    UIView()
  }

  override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let row = sections[indexPath.section].rows[indexPath.row]
    switch row {
    case .categoryGrid(let items):
      let cell = JHCategoryGridCell(
        items: items,
        onTap: { [weak self] id, gridCell in
          guard let self else { return }
          self.view.endEditing(true)
          let next = !(self.config[id] as? Bool == true)
          self.config[id] = next
          gridCell.update(items: self.categoryItems())
        },
        onLongPress: { [weak self] id, gridCell in
          guard let self else { return }
          self.view.endEditing(true)
          for key in Self.categoryOrder {
            self.config[key] = (key == id)
          }
          UIImpactFeedbackGenerator(style: .light).impactOccurred()
          gridCell.update(items: self.categoryItems())
        }
      )
      return cell
    case .favoriteGrid(let items):
      let cell = JHCategoryGridCell(
        items: items,
        onTap: { [weak self] id, gridCell in
          guard let self, let index = Int(id) else { return }
          self.view.endEditing(true)
          let current = self.config["searchFavoriteCategoryIndex"] as? Int
          self.config["searchFavoriteCategoryIndex"] = (current == index) ? NSNull() : index
          gridCell.update(items: self.favoriteItems())
        },
        onLongPress: nil
      )
      return cell
    default:
      break
    }

    let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
    var backgroundConfig = UIBackgroundConfiguration.listGroupedCell()
    backgroundConfig.backgroundColor = cardBackground
    cell.backgroundConfiguration = backgroundConfig
    cell.selectionStyle = .none
    var content = cell.defaultContentConfiguration()
    content.textProperties.color = foregroundColor
    content.textProperties.font = .systemFont(ofSize: 13.5)
    content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)

    switch row {
    case let .text(key, number):
      let field = UITextField()
      let value = key == "quickSearchName" ? name : config[key]
      field.text = value as? String ?? (value as? NSNumber)?.stringValue
      field.font = .systemFont(ofSize: 13.5)
      field.textColor = foregroundColor
      field.tintColor = accentColor
      field.attributedPlaceholder = NSAttributedString(string: label(key), attributes: [.foregroundColor: secondaryColor])
      field.accessibilityLabel = label(key)
      field.keyboardType = number ? .numberPad : .default
      field.clearButtonMode = .whileEditing
      field.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(field)
      NSLayoutConstraint.activate([
        field.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
        field.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -10),
        field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
        field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
      ])
      field.addAction(UIAction { [weak self, weak field] _ in
        guard let self, let text = field?.text else { return }
        if key == "quickSearchName" { self.name = text }
        else if number { self.config[key] = Int(text) as Any? ?? NSNull() }
        else { self.config[key] = text; self.lookup(text) }
      }, for: .editingChanged)
      return cell

    case .pageRange:
      let minField = makeCompactNumberField(key: "pageAtLeast")
      let maxField = makeCompactNumberField(key: "pageAtMost")
      let dash = UILabel()
      dash.text = "–"
      dash.font = .systemFont(ofSize: 13.5, weight: .medium)
      dash.textColor = secondaryColor
      dash.setContentHuggingPriority(.required, for: .horizontal)
      let stack = UIStackView(arrangedSubviews: [minField, dash, maxField])
      stack.axis = .horizontal
      stack.alignment = .center
      stack.spacing = 8
      stack.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(stack)
      NSLayoutConstraint.activate([
        minField.widthAnchor.constraint(equalTo: maxField.widthAnchor),
        stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
        stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -14),
        stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
        stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
      ])
      return cell

    case let .ratingSlider(id, title):
      let current = max(1, min(5, (config[id] as? NSNumber)?.intValue ?? 1))
      let titleLabel = UILabel()
      titleLabel.text = title
      titleLabel.font = .systemFont(ofSize: 13.5)
      titleLabel.textColor = foregroundColor
      titleLabel.setContentHuggingPriority(.required, for: .horizontal)
      titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

      let valueLabel = UILabel()
      valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
      valueLabel.textAlignment = .right
      valueLabel.text = "\(current)★"
      valueLabel.textColor = current > 1 ? accentColor : secondaryColor
      valueLabel.widthAnchor.constraint(equalToConstant: 28).isActive = true

      let slider = JHStepSlider(step: 1)
      slider.minimumValue = 1
      slider.maximumValue = 5
      slider.value = Float(current)
      slider.minimumTrackTintColor = accentColor
      slider.maximumTrackTintColor = secondaryColor.withAlphaComponent(0.28)
      slider.accessibilityLabel = title
      slider.addAction(UIAction { [weak self, weak slider, weak valueLabel] _ in
        guard let self, let slider else { return }
        let snapped = max(1, min(5, Int(slider.value.rounded())))
        let previous = (self.config[id] as? NSNumber)?.intValue ?? 1
        if previous != snapped {
          self.config[id] = snapped
          slider.selectionChanged(to: Float(snapped))
        }
        valueLabel?.text = "\(snapped)★"
        valueLabel?.textColor = snapped > 1 ? self.accentColor : self.secondaryColor
      }, for: .valueChanged)

      let stack = UIStackView(arrangedSubviews: [titleLabel, slider, valueLabel])
      stack.axis = .horizontal
      stack.alignment = .center
      stack.spacing = 10
      stack.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(stack)
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
        stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -14),
        stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
        stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
        stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
      ])
      return cell

    case let .toggle(id, title):
      let titleLabel = UILabel()
      titleLabel.text = title
      titleLabel.font = .systemFont(ofSize: 13.5)
      titleLabel.textColor = foregroundColor
      let toggle = UISwitch()
      toggle.accessibilityLabel = title
      toggle.isOn = config[id] as? Bool == true
      toggle.onTintColor = accentColor
      toggle.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
      toggle.setContentHuggingPriority(.required, for: .horizontal)
      toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
      toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.config[id] = toggle?.isOn ?? false }, for: .valueChanged)
      let stack = UIStackView(arrangedSubviews: [titleLabel, toggle])
      stack.axis = .horizontal
      stack.alignment = .center
      stack.spacing = 8
      stack.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(stack)
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
        stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -10),
        stack.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
      ])
      return cell

    case let .choice(id, title, options):
      let titleLabel = UILabel()
      titleLabel.text = title
      titleLabel.font = .systemFont(ofSize: 13.5)
      titleLabel.textColor = foregroundColor
      let current = config[id] ?? NSNull()
      func isCurrent(_ value: Any) -> Bool {
        if current is NSNull { return value as? Int == -1 || value as? String == "" }
        return (current as? NSObject)?.isEqual(value) == true
      }
      var buttonConfig = UIButton.Configuration.plain()
      let currentOption = options.first { option in option["value"].map(isCurrent) == true }
      buttonConfig.title = currentOption?["title"] as? String ?? label("nope")
      buttonConfig.baseForegroundColor = accentColor
      buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 0)
      buttonConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
        var out = $0
        out.font = .systemFont(ofSize: 13.5, weight: .medium)
        return out
      }
      let button = UIButton(configuration: buttonConfig)
      button.accessibilityLabel = title
      button.accessibilityValue = buttonConfig.title
      button.showsMenuAsPrimaryAction = true
      button.setContentHuggingPriority(.required, for: .horizontal)
      button.setContentCompressionResistancePriority(.required, for: .horizontal)
      button.menu = UIMenu(children: options.compactMap { option in
        guard let value = option["value"], let title = option["title"] as? String else { return nil }
        return UIAction(title: title, state: isCurrent(value) ? .on : .off) { [weak self] _ in
          guard let self else { return }
          self.view.endEditing(true)
          self.config[id] = value as? Int == -1 || value as? String == "" ? NSNull() : value
          if id == "searchType" { self.tableView.reloadData() }
          else { self.tableView.reloadRows(at: [indexPath], with: .none) }
        }
      })
      let stack = UIStackView(arrangedSubviews: [titleLabel, button])
      stack.axis = .horizontal
      stack.alignment = .center
      stack.spacing = 8
      stack.translatesAutoresizingMaskIntoConstraints = false
      cell.contentView.addSubview(stack)
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 14),
        stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -14),
        stack.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
      ])
      return cell

    case .suggestion(let option):
      let title = option["title"] as? String ?? ""
      let raw = option["raw"] as? String
      if let raw, !raw.isEmpty, raw != title {
        let attributed = NSMutableAttributedString(
          string: title,
          attributes: [.foregroundColor: foregroundColor, .font: UIFont.systemFont(ofSize: 13.5)]
        )
        attributed.append(NSAttributedString(
          string: "  \(raw)",
          attributes: [.foregroundColor: secondaryColor, .font: UIFont.systemFont(ofSize: 11.5)]
        ))
        content.attributedText = attributed
      } else {
        content.text = title
      }
      content.image = UIImage(systemName: "plus.circle.fill")
      content.imageProperties.tintColor = accentColor
      cell.selectionStyle = .default

    case let .tag(_, tag):
      let name = tag["tagName"] as? String
      let ns = tag["namespace"] as? String ?? ""
      let key = tag["key"] as? String ?? ""
      let raw = ns.isEmpty ? key : "\(ns):\(key)"
      if let name, !name.isEmpty, name != raw {
        let attributed = NSMutableAttributedString(
          string: name,
          attributes: [.foregroundColor: foregroundColor, .font: UIFont.systemFont(ofSize: 13.5)]
        )
        attributed.append(NSAttributedString(
          string: "  \(raw)",
          attributes: [.foregroundColor: secondaryColor, .font: UIFont.systemFont(ofSize: 11.5)]
        ))
        content.attributedText = attributed
      } else {
        content.text = raw
      }
      content.image = UIImage(systemName: "xmark.circle.fill")
      content.imageProperties.tintColor = accentColor
      cell.selectionStyle = .default

    case .categoryGrid, .favoriteGrid:
      break
    }
    cell.contentConfiguration = content
    return cell
  }

  private func makeCompactNumberField(key: String) -> UITextField {
    let field = UITextField()
    let value = config[key]
    field.text = value as? String ?? (value as? NSNumber)?.stringValue
    field.font = .systemFont(ofSize: 13.5)
    field.textColor = foregroundColor
    field.tintColor = accentColor
    field.attributedPlaceholder = NSAttributedString(string: label(key), attributes: [.foregroundColor: secondaryColor])
    field.accessibilityLabel = label(key)
    field.keyboardType = .numberPad
    field.clearButtonMode = .whileEditing
    field.addAction(UIAction { [weak self, weak field] _ in
      guard let self, let text = field?.text else { return }
      self.config[key] = Int(text) as Any? ?? NSNull()
    }, for: .editingChanged)
    return field
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    var tags = config["tags"] as? [Packet] ?? []
    switch sections[indexPath.section].rows[indexPath.row] {
    case .suggestion(let option):
      guard let tag = option["tag"] as? Packet else { return }
      if !tags.contains(where: { $0["key"] as? String == tag["key"] as? String && $0["namespace"] as? String == tag["namespace"] as? String }) {
        tags.append(tag)
      }
      let keyword = config["keyword"] as? String ?? ""
      config["keyword"] = keyword.lastIndex(where: \.isWhitespace).map { String(keyword[...$0]) } ?? ""
    case .tag(let index, _):
      tags.remove(at: index)
    default: return
    }
    config["tags"] = tags
    view.endEditing(true)
    suggestionRequest?.cancel()
    suggestions = []
    tableView.reloadData()
  }

  private func updateSuggestions(_ next: [Packet]) {
    let hadTags = hasTagsSection
    suggestions = next
    let hasTags = hasTagsSection
    UIView.performWithoutAnimation {
      tableView.performBatchUpdates {
        switch (hadTags, hasTags) {
        case (false, true): tableView.insertSections(IndexSet(integer: 1), with: .none)
        case (true, false): tableView.deleteSections(IndexSet(integer: 1), with: .none)
        case (true, true): tableView.reloadSections(IndexSet(integer: 1), with: .none)
        case (false, false): break
        }
      }
    }
  }

  private func lookup(_ text: String) {
    suggestionRequest?.cancel()
    updateSuggestions([])
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let request = DispatchWorkItem { [weak self] in
      self?.suggest(text) { [weak self] result in
        guard let self, (self.config["keyword"] as? String) == text, !self.finished else { return }
        self.updateSuggestions(Array((result as? [Packet] ?? []).prefix(8)))
      }
    }
    suggestionRequest = request
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: request)
  }

  private func reset() {
    guard !saving else { return }
    view.endEditing(true)
    suggestionRequest?.cancel()
    suggestions = []
    let type = config["searchType"]
    config = schema["defaults"] as? Packet ?? [:]
    config["searchType"] = type
    tableView.reloadData()
  }

  private func confirm() {
    guard !saving else { return }
    view.endEditing(true)
    if schema["mode"] as? String != "filter", name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      showError(label("pleaseInputValidName"))
      return
    }
    saving = true
    save(name, config) { [weak self] error in self?.complete(error) }
  }

  private func confirmDeletion() {
    guard !saving, let delete else { return }
    let alert = UIAlertController(title: label("delete"), message: nil, preferredStyle: .alert)
    alert.overrideUserInterfaceStyle = isDark ? .dark : .light
    alert.addAction(UIAlertAction(title: label("cancel"), style: .cancel))
    alert.addAction(UIAlertAction(title: label("delete"), style: .destructive) { [weak self] _ in
      self?.saving = true
      delete { [weak self] error in self?.complete(error) }
    })
    jhPresentAlert(alert)
  }

  private func complete(_ error: String?) {
    saving = false
    if let error { showError(error); return }
    finished = true
    (parent ?? self).dismiss(animated: true)
  }

  private func showError(_ message: String) {
    let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
    alert.overrideUserInterfaceStyle = isDark ? .dark : .light
    alert.addAction(UIAlertAction(title: label("confirm"), style: .default))
    jhPresentAlert(alert)
  }
}

private struct JHCategoryPillItem {
  let id: String
  let title: String
  let color: UIColor
  let selected: Bool
}

@available(iOS 27.1, *)
private final class JHCategoryGridCell: UITableViewCell {
  private var buttons: [String: UIButton] = [:]
  private let grid = UIStackView()
  private let onTap: (String, JHCategoryGridCell) -> Void
  private let onLongPress: ((String, JHCategoryGridCell) -> Void)?

  init(
    items: [JHCategoryPillItem],
    onTap: @escaping (String, JHCategoryGridCell) -> Void,
    onLongPress: ((String, JHCategoryGridCell) -> Void)?
  ) {
    self.onTap = onTap
    self.onLongPress = onLongPress
    super.init(style: .default, reuseIdentifier: nil)
    selectionStyle = .none
    backgroundColor = .clear
    contentView.backgroundColor = .clear
    backgroundConfiguration = UIBackgroundConfiguration.clear()
    clipsToBounds = false
    contentView.clipsToBounds = false
    layer.masksToBounds = false
    contentView.layer.masksToBounds = false

    grid.axis = .vertical
    grid.spacing = 4
    grid.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(grid)
    NSLayoutConstraint.activate([
      grid.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
      grid.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
      grid.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      grid.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
    ])

    var index = 0
    while index < items.count {
      let row = UIStackView()
      row.axis = .horizontal
      row.distribution = .fillEqually
      row.spacing = 6
      for offset in 0..<2 where index + offset < items.count {
        let item = items[index + offset]
        let button = makeButton(item)
        buttons[item.id] = button
        row.addArrangedSubview(button)
      }
      if row.arrangedSubviews.count == 1 {
        row.addArrangedSubview(UIView())
      }
      grid.addArrangedSubview(row)
      index += 2
    }
  }

  required init?(coder: NSCoder) { nil }

  override func layoutSubviews() {
    super.layoutSubviews()
    clipsToBounds = false
    contentView.clipsToBounds = false
    layer.cornerRadius = 0
    layer.mask = nil
    layer.masksToBounds = false
    contentView.layer.cornerRadius = 0
    contentView.layer.mask = nil
    contentView.layer.masksToBounds = false
  }

  func update(items: [JHCategoryPillItem]) {
    for item in items {
      guard let button = buttons[item.id] else { continue }
      apply(item, to: button)
    }
  }

  private func makeButton(_ item: JHCategoryPillItem) -> UIButton {
    let button = UIButton(type: .system)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.heightAnchor.constraint(equalToConstant: 28).isActive = true
    apply(item, to: button)
    button.addAction(UIAction { [weak self] _ in
      guard let self else { return }
      self.onTap(item.id, self)
    }, for: .touchUpInside)
    if onLongPress != nil {
      let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
      press.minimumPressDuration = 0.35
      button.accessibilityIdentifier = item.id
      button.addGestureRecognizer(press)
    }
    return button
  }

  @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
    guard recognizer.state == .began, let id = recognizer.view?.accessibilityIdentifier else { return }
    onLongPress?(id, self)
  }

  private func apply(_ item: JHCategoryPillItem, to button: UIButton) {
    var config: UIButton.Configuration = item.selected ? .prominentGlass() : .glass()
    config.cornerStyle = .capsule
    config.title = item.title
    config.titleLineBreakMode = .byTruncatingTail
    config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var out = incoming
      out.font = .systemFont(ofSize: 12.5, weight: .semibold)
      return out
    }
    if item.selected {
      config.baseBackgroundColor = item.color
      config.baseForegroundColor = Self.foregroundColor(on: item.color)
    } else {
      config.baseBackgroundColor = nil
      config.baseForegroundColor = .secondaryLabel
    }
    button.configuration = config
    button.accessibilityLabel = item.title
    button.accessibilityTraits = item.selected ? [.button, .selected] : [.button]
  }

  private static func foregroundColor(on background: UIColor) -> UIColor {
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    guard background.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
    let luminance = 0.299 * red + 0.587 * green + 0.114 * blue
    return luminance > 0.72 ? UIColor(white: 0.1, alpha: 1) : .white
  }
}
