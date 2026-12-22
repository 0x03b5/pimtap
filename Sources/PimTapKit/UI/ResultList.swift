import AppKit

private final class ResultRow: Canvas {
    let iconView = NSImageView()
    let title = Style.label(size: 15.5, weight: .medium)
    let subtitle = Style.label(size: 12.5, color: .secondaryLabelColor, truncate: .byTruncatingMiddle)
    let trailing = Style.label(size: 12, weight: .medium, color: .secondaryLabelColor)
    let editor = Style.label(size: 12.5, weight: .medium, color: Style.muted, truncate: .byTruncatingMiddle)
    var choose: ((String, Bool) -> Void)?
    private var identity = ""
    private var iconGeneration: UUID?
    private var highlighted = false
    private var hovered = false
    private var tracking: NSTrackingArea?
    private var isProject = false
    private var compact = false
    private var detailTag = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        install(iconView, title, subtitle, trailing, editor)
        editor.alignment = .right
        iconView.imageScaling = .scaleProportionallyUpOrDown
        trailing.alignment = .right
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ hit: Hit, selected: Bool, tag: String, compact: Bool, hint: String?, inlineEditor: Bool, tabIcons: TabIcons?) {
        let item = hit.item
        if identity != item.id || (item.kind == .tab && iconGeneration != tabIcons?.generation) {
            identity = item.id
            iconGeneration = tabIcons?.generation
            iconView.image = Icons.shared.image(for: item)
            if case .tab(let tab) = item.object {
                tabIcons?.load(tab) { [weak self, id = item.id] icon in
                    guard let self, identity == id else { return }
                    iconView.image = icon
                }
            }
        }
        isProject = item.kind == .project
        self.compact = compact
        subtitle.isHidden = isProject && compact
        title.font = .systemFont(ofSize: isProject ? (compact ? 14 : 15) : 15.5, weight: .medium)
        highlighted = selected
        title.lineBreakMode = isProject ? .byTruncatingMiddle : .byTruncatingTail
        title.stringValue = item.title + (hint.map { "  ·  " + $0 } ?? "")
        subtitle.stringValue = item.subtitle
        editor.isHidden = !isProject || !inlineEditor
        editor.stringValue = editor.isHidden ? "" : item.object.project?.group ?? ""
        editor.textColor = selected ? .white : .secondaryLabelColor
        detailTag = tag
        trailing.stringValue = compact && hovered ? "打开 ↗" : tag
        title.textColor = selected ? .white : .labelColor
        subtitle.textColor = selected ? .white : Style.muted
        trailing.textColor = selected ? .white : Style.muted
        iconView.contentTintColor = selected ? .white : Style.blue
        toolTip = item.title + "\n" + (item.object.local?.url.path ?? item.subtitle)
        if let project = item.object.project {
            toolTip = "用 " + project.group + " 打开\n" + project.target.url.path
                + (project.lastUsed.map { "\n最近使用  " + $0.formatted(date: .numeric, time: .shortened) } ?? "")
        }
        setAccessibilityLabel([item.title, item.object.project?.group ?? item.kind.rawValue, item.subtitle, tag].joined(separator: "，"))
        setAccessibilitySelected(selected)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let tagWidth = min(112, ceil(trailing.cell?.cellSize.width ?? trailing.intrinsicContentSize.width) + 6)
        if isProject {
            let height = bounds.height
            let iconWidth: CGFloat = compact ? 21 : 24
            let x = iconWidth + 19
            let editorWidth = editor.isHidden ? 0 : min(width * 0.24, ceil(editor.cell?.cellSize.width ?? 0) + 10)
            let textWidth = max(0, width - x - tagWidth - editorWidth - 22)
            editor.place(width - tagWidth - editorWidth - 17, (height - 18) / 2, editorWidth, 18)
            let nameWidth = compact ? textWidth : min(textWidth * 0.52, ceil(title.cell?.cellSize.width ?? 0) + 6)
            iconView.place(10, (height - iconWidth) / 2, iconWidth, iconWidth)
            title.place(x, (height - 21) / 2, nameWidth, 21)
            if !compact { subtitle.place(x + nameWidth + 7, (height - 18) / 2, textWidth - nameWidth - 7, 18) }
            trailing.place(width - tagWidth - 11, (height - 18) / 2, tagWidth, 18)
            return
        }
        iconView.place(10, 10, 40, 40)
        title.place(59, 8, width - 78 - tagWidth, 23)
        subtitle.place(59, 32, width - 78 - tagWidth, 19)
        trailing.place(width - tagWidth - 11, 20, tagWidth, 20)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    private func setHover(_ on: Bool) {
        hovered = on
        if compact && isProject {
            trailing.stringValue = on ? "打开 ↗" : detailTag
            needsLayout = true
        }
        needsDisplay = true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) { choose?(identity, event.clickCount == 2) }
    override func accessibilityPerformPress() -> Bool { choose?(identity, false); return true }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 0.5), xRadius: 10, yRadius: 10)
        if highlighted {
            NSGradient(starting: NSColor(srgbRed: 0.02, green: 0.45, blue: 0.87, alpha: 1), ending: Style.selected)?.draw(in: path, angle: 16)
        } else if hovered {
            Style.soft.setFill()
            path.fill()
        }
    }
}

final class ResultList: NSScrollView {
    var tabIcons: TabIcons?
    private let canvas = Canvas()
    private var views: [String: ResultRow] = [:]
    private var rows: [Hit] = []
    private var selected: String?
    private var labels: [String: String] = [:]
    private var updating = false
    private var numbers: [String] = []
    private var generation: UUID?
    private let compact: Bool
    private(set) var inlineEditor = false
    private var projectTops = [CGFloat]()
    private var headers: [(label: NSTextField, y: CGFloat)] = []
    private var projectDates = [String: String]()
    private static let relativeDate: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    private var parentHints = [String: String]()
    private var rowHeight: CGFloat { projectTops.isEmpty ? Style.rowHeight : (compact ? 37 : 40) }
    private func top(_ index: Int) -> CGFloat { projectTops[safe: index] ?? CGFloat(index) * Style.rowHeight }
    var sectionCount: Int { headers.count }
    var didScroll: (() -> Void)?
    var onSelect: ((String, Bool) -> Void)?
    var offset: CGFloat { contentView.bounds.origin.y }
    var visibleCount: Int { views.count }
    var numberedIDs: [String] { numbers }
    var visibleTagsFit: Bool {
        views.values.allSatisfy { $0.trailing.bounds.width >= ($0.trailing.cell?.cellSize.width ?? 0) }
    }

    init(compact: Bool = false) {
        self.compact = compact
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        documentView = canvas
        verticalScrollElasticity = .none
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
        setAccessibilityLabel("搜索结果")
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func scrolled() {
        guard !updating else { return }
        didScroll?()
        numbers = []
        paint()
    }

    override func layout() {
        super.layout()
        resizeDocument()
        paint()
    }

    private func resizeDocument() {
        let total = projectTops.last.map { $0 + rowHeight } ?? CGFloat(rows.count) * Style.rowHeight
        let size = NSSize(width: contentSize.width, height: max(contentSize.height, total))
        for header in headers { header.label.place(9, header.y + 5, size.width - 18, 21) }
        if canvas.frame.size != size { canvas.setFrameSize(size) }
    }

    func show(_ results: Results, tags: [String: String], restore: CGFloat? = nil, reveal: Bool = false, inlineEditor: Bool = false) {
        updating = true
        let fresh = generation != results.generation
        generation = results.generation
        if fresh || numbers.contains(where: { id in !results.rows.contains(where: { $0.id == id }) }) { numbers = [] }
        let changeSections = fresh || rows.count != results.rows.count || self.inlineEditor != inlineEditor
        self.inlineEditor = inlineEditor
        rows = results.rows
        if changeSections { rebuildSections() }
        selected = results.selectedID
        labels = tags
        resizeDocument()
        var destination = restore ?? (fresh ? 0 : offset)
        if reveal || restore != nil, let index = results.selectedIndex {
            let rowTop = top(index)
            if rowTop < destination { destination = index == 0 ? 0 : rowTop }
            if rowTop + rowHeight > destination + contentSize.height { destination = rowTop + rowHeight - contentSize.height }
        }
        scrollTo(destination)
        paint()
        updating = false
    }

    private func rebuildSections() {
        headers.forEach { $0.label.removeFromSuperview() }
        headers.removeAll()
        projectTops.removeAll()
        projectDates.removeAll()
        parentHints.removeAll()
        guard rows.first?.item.kind == .project else { return }
        parentHints = ProjectSnapshot.parentHints(for: rows)
        var current: FileIdentity?
        var y: CGFloat = 0
        for row in rows {
            guard let project = row.item.object.project else { continue }
            if !inlineEditor && current != project.editor.app.identity {
                current = project.editor.app.identity
                let label = Style.label(project.group, size: 13, weight: .semibold, color: Style.muted, truncate: .byTruncatingMiddle)
                label.toolTip = project.editor.app.url.path
                label.setAccessibilityLabel(project.group + " 最近项目")
                canvas.addSubview(label)
                headers.append((label, y))
                y += 31
            }
            projectTops.append(y)
            y += rowHeight
        }
    }

    // A broad search can include hundreds of projects. Format dates only when
    // a row scrolls into view, after a numbered shortcut has been released.
    private func dateLabel(_ row: Hit) -> String? {
        guard let project = row.item.object.project else { return nil }
        guard let date = project.lastUsed else { return "" }
        if let cached = projectDates[row.id] { return cached }
        let now = Date()
        let label = now.timeIntervalSince(date) < 60 ? "刚刚" : Self.relativeDate.localizedString(for: date, relativeTo: now)
        projectDates[row.id] = label
        return label
    }

    func scrollTo(_ y: CGFloat) {
        let offset = max(0, min(y, canvas.bounds.height - contentSize.height))
        if abs(contentView.bounds.origin.y - offset) > 0.1 {
            contentView.scroll(to: NSPoint(x: 0, y: offset))
            reflectScrolledClipView(contentView)
        }
    }

    func numberVisible() {
        let bottom = offset + contentSize.height
        numbers = visibleIndices().filter { top($0) >= offset && top($0) + rowHeight <= bottom }.prefix(9).map { rows[$0].id }
        paint()
    }

    func removeNumbers() {
        if !numbers.isEmpty { numbers = []; paint() }
    }

    private func visibleIndices() -> Range<Int> {
        let bottom = offset + contentSize.height
        if !projectTops.isEmpty {
            let first = projectTops.firstIndex { $0 + rowHeight > offset } ?? rows.count
            let end = projectTops[first...].firstIndex { $0 >= bottom } ?? rows.count
            return first..<end
        }
        let lower = max(0, Int(floor(offset / Style.rowHeight)))
        let upper = min(rows.count, Int(ceil(bottom / Style.rowHeight)))
        return lower..<max(lower, upper)
    }

    private func paint() {
        let visible = visibleIndices()
        let ids = Set(visible.map { rows[$0].id })
        for id in views.keys.filter({ !ids.contains($0) }) { views.removeValue(forKey: id)?.removeFromSuperview() }
        for index in visible {
            let row = rows[index]
            let view = views[row.id] ?? ResultRow(frame: .zero)
            if view.superview == nil {
                canvas.addSubview(view)
                view.choose = { [weak self] id, twice in self?.onSelect?(id, twice) }
                views[row.id] = view
            }
            view.place(0, top(index), canvas.bounds.width, rowHeight)
            let label = numbers.firstIndex(of: row.id).map { "⌘\($0 + 1)" } ?? dateLabel(row) ?? labels[row.id] ?? row.item.kind.rawValue
            view.show(row, selected: row.id == selected, tag: label, compact: compact, hint: parentHints[row.id], inlineEditor: inlineEditor, tabIcons: tabIcons)
        }
    }
}
