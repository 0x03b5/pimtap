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
    private var selectionStyle = ResultList.SelectionStyle.inactive
    private var contrast = false
    private var tagWidth: CGFloat = 0
    private var iconColor = Style.blue
    private var hovered = false
    private var tracking: NSTrackingArea?
    private var isProject = false
    private var process: RunningApp?
    private var sample: ProcessSample?
    private var compact = false
    private var detailTag = ""
    private var displayedFile: Item?
    private var fileTag = ""
    private var textScale: CGFloat = 1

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

    func show(_ hit: Hit, selected: Bool, tag: String, number: String?, compact: Bool, hint: String?, inlineEditor: Bool, tabIcons: TabIcons?, scale: CGFloat) {
        let item = hit.item
        // Item is immutable. Moving between visible files only changes selection,
        // while a new search can supply updated metadata for the same path.
        if displayedFile === item, fileTag == tag, detailTag == (number ?? tag), textScale == scale {
            if highlighted != selected {
                highlighted = selected
                setAccessibilitySelected(selected)
                needsDisplay = true
            }
            return
        }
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
        process = item.object.runningApp
        subtitle.isHidden = (isProject || process != nil) && compact
        if textScale != scale {
            textScale = scale
            subtitle.font = .systemFont(ofSize: 12.5 * scale)
            trailing.font = .systemFont(ofSize: 12 * scale, weight: .medium)
            editor.font = .systemFont(ofSize: 12.5 * scale, weight: .medium)
        }
        title.font = .systemFont(ofSize: (isProject ? (compact ? 14 : 15) : 15.5) * scale, weight: .medium)
        highlighted = selected
        title.lineBreakMode = isProject ? .byTruncatingMiddle : .byTruncatingTail
        title.stringValue = item.title + (hint.map { "  ·  " + $0 } ?? "")
        if item.kind == .file, let date = item.object.local?.modified {
            if displayedFile !== item {
                displayedFile = item
                let stamp = date.formatted(.dateTime.month(.abbreviated).day().locale(L.locale))
                subtitle.stringValue = L.text("resultList.pathAndDate", item.subtitle, stamp)
            }
            fileTag = tag
        } else { subtitle.stringValue = item.subtitle }
        editor.isHidden = !isProject || !inlineEditor
        editor.stringValue = editor.isHidden ? "" : item.object.project?.group ?? ""
        detailTag = number ?? tag
        trailing.stringValue = compact && isProject && hovered ? L.text("resultList.open") : detailTag
        // A temporary shortcut replaces the tag without changing the title or path width.
        iconColor = item.object == .entry(.quitApps) ? .systemRed : Style.blue
        let tagSize = (tag as NSString).size(withAttributes: [.font: trailing.font ?? NSFont.systemFont(ofSize: 12)]).width
        tagWidth = min(112 * scale, max((compact ? 52 : 36) * scale, ceil(tagSize) + 6))
        toolTip = item.title + "\n" + (item.object.local?.url.path ?? item.subtitle)
        if let process {
            toolTip = item.title + " · " + item.subtitle + "\n" + process.url.path
            title.stringValue = item.title + (number.map { "  ·  " + $0 } ?? "")
            editor.isHidden = compact
            if compact { trailing.stringValue = item.subtitle }
            else { displayUsage() }
        }
        if let project = item.object.project {
            toolTip = L.text("resultList.openWithN", project.group, project.target.url.path)
                + (project.lastUsed.map { L.text("resultList.lastUsed", $0.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: L.locale))) } ?? "")
        }
        setAccessibilityLabel([item.title, item.object.project?.group ?? item.kind.displayName, subtitle.stringValue, detailTag].joined(separator: L.text("clipDialogs.comma")))
        setAccessibilitySelected(selected)
        needsLayout = true
        needsDisplay = true
    }

    func styleSelection(_ style: ResultList.SelectionStyle, contrast: Bool) {
        selectionStyle = style
        let emphasized = highlighted && style == .row
        self.contrast = contrast
        title.textColor = emphasized ? Style.selectedText : .labelColor
        let secondary = emphasized ? Style.selectedText : contrast ? NSColor.labelColor : Style.toolLabel
        for label in [editor, subtitle, trailing] { label.textColor = secondary }
        iconView.contentTintColor = emphasized ? Style.selectedText : iconColor
        needsDisplay = true
    }

    private var cpu = "—"
    func sampleUsage() {
        guard let process, !compact else { return }
        let next = ProcessSample(pid: process.pid)
        cpu = next?.cpu(since: sample) ?? "—"
        sample = next
        displayUsage()
    }

    private func displayUsage() {
        editor.stringValue = "CPU  " + cpu
        let memory = sample.map { $0.memory.formatted(.byteCount(style: .memory).locale(L.locale)) } ?? "—"
        trailing.stringValue = L.text("resultList.memory", memory)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let line = ceil(20 * textScale)
        let nameLine = ceil(22 * textScale)
        let y = (bounds.height - line) / 2
        if process != nil {
            let mid = bounds.midY
            let size: CGFloat = compact ? 23 : 28
            let start = size + 21
            let showUsage = !compact && width >= 510 * textScale
            let resources: CGFloat = showUsage ? 236 * textScale : 0
            let pidWidth = ceil(88 * textScale)
            let pid = width - resources - pidWidth - 13
            iconView.place(10, mid - size / 2, size, size)
            title.place(start, mid - nameLine / 2, pid - start - 6, nameLine)
            editor.isHidden = !showUsage
            trailing.isHidden = !showUsage && !compact
            if compact { trailing.place(pid, y, pidWidth, line) }
            else {
                subtitle.alignment = .right
                subtitle.place(pid, y, pidWidth, line)
                editor.place(width - resources, y, 102 * textScale, line)
                trailing.place(width - 130 * textScale, y, 115 * textScale, line)
            }
            return
        }
        if isProject {
            let height = bounds.height
            let iconWidth: CGFloat = compact ? 21 : 24
            let x = iconWidth + 19
            let editorWidth = editor.isHidden ? 0 : min(width * 0.24, ceil(editor.cell?.cellSize.width ?? 0) + 10)
            let textWidth = max(0, width - x - tagWidth - editorWidth - 22)
            editor.place(width - tagWidth - editorWidth - 17, y, editorWidth, line)
            let nameWidth = compact ? textWidth : min(textWidth * 0.52, ceil(title.cell?.cellSize.width ?? 0) + 6)
            iconView.place(10, (height - iconWidth) / 2, iconWidth, iconWidth)
            title.place(x, (height - nameLine) / 2, nameWidth, nameLine)
            if !compact { subtitle.place(x + nameWidth + 7, y, textWidth - nameWidth - 7, line) }
            trailing.place(width - tagWidth - 11, y, tagWidth, line)
            return
        }
        iconView.place(10, bounds.midY - 20, 40, 40)
        title.place(59, 8 * textScale, width - 78 - tagWidth, 23 * textScale)
        subtitle.place(59, 31 * textScale, width - 78 - tagWidth, 19 * textScale)
        trailing.place(width - tagWidth - 11, y, tagWidth, line)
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
            trailing.stringValue = on ? L.text("resultList.open") : detailTag
            needsLayout = true
        }
        needsDisplay = true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) { choose?(identity, event.clickCount == 2) }
    override func accessibilityPerformPress() -> Bool { choose?(identity, false); return true }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Style.selectionRadius, yRadius: Style.selectionRadius)
        if highlighted {
            switch selectionStyle {
            case .row: Style.selected.setFill()
            case .action: Style.tint.setFill()
            case .inactive: NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
            }
            path.fill()
            if selectionStyle == .action {
                Style.blue.setFill()
                let marker = NSRect(x: 4, y: floor(bounds.midY - 10), width: 3, height: 20)
                NSBezierPath(roundedRect: marker, xRadius: 1.5, yRadius: 1.5).fill()
            }
            if contrast {
                NSColor.labelColor.setStroke()
                path.lineWidth = 2
                path.stroke()
            }
        } else if hovered {
            Style.soft.setFill()
            path.fill()
        }
    }
}

final class ResultList: NSScrollView {
    var tabIcons: TabIcons?
    var textScale: CGFloat = 1 {
        didSet {
            guard textScale != oldValue else { return }
            numbers = []
            if !projectTops.isEmpty { rebuildSections() }
            revealAfterScaling = true
            needsLayout = true
        }
    }
    enum SelectionStyle { case row, action, inactive }
    var selectionStyle = SelectionStyle.row {
        didSet {
            guard oldValue != selectionStyle, let selected else { return }
            views[selected]?.styleSelection(selectionStyle, contrast: increaseContrast)
        }
    }
    var increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
        didSet { for row in views.values { row.styleSelection(selectionStyle, contrast: increaseContrast) } }
    }
    private let canvas = Canvas()
    private var views: [String: ResultRow] = [:]
    private var rows: [Hit] = []
    private var selected: String?
    private var tagForHit: ((Hit) -> String?)?
    private var updating = false
    private var revealAfterScaling = false
    private var numbers: [String] = []
    private var generation: UUID?
    private let compact: Bool
    private(set) var inlineEditor = false
    private var projectTops = [CGFloat]()
    private var headers: [(label: NSTextField, y: CGFloat)] = []
    private var projectDates = [String: String]()
    private static let relativeDate: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = L.locale
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    private var parentHints = [String: String]()
    private var sampling: Task<Void, Never>?
    private var rowHeight: CGFloat {
        if rows.first?.item.kind == .running { return ceil((compact ? 37 : 43) * textScale) }
        return ceil((projectTops.isEmpty ? Style.rowHeight : compact ? 37 : 40) * textScale)
    }
    private func top(_ index: Int) -> CGFloat { projectTops[safe: index] ?? CGFloat(index) * rowHeight }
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
        setAccessibilityLabel(L.text("pimTapController.searchResults"))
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
        if revealAfterScaling {
            revealAfterScaling = false
            if let selected, let index = rows.firstIndex(where: { $0.id == selected }) {
                scrollTo(max(top(index) + rowHeight - contentSize.height, min(top(index), offset)))
            }
        }
        paint()
    }

    private func resizeDocument() {
        let total = projectTops.last.map { $0 + rowHeight } ?? CGFloat(rows.count) * rowHeight
        let size = NSSize(width: contentSize.width, height: max(contentSize.height, total))
        for header in headers { header.label.place(9, header.y + 5, size.width - 18, ceil(21 * textScale)) }
        if canvas.frame.size != size { canvas.setFrameSize(size) }
    }

    func show(_ results: Results, tagForHit: ((Hit) -> String?)? = nil,
              restore: CGFloat? = nil, reveal: Bool = false, inlineEditor: Bool = false) {
        updating = true
        let fresh = generation != results.generation
        generation = results.generation
        if fresh || numbers.contains(where: { id in !results.rows.contains(where: { $0.id == id }) }) { numbers = [] }
        let changeSections = fresh || rows.count != results.rows.count || self.inlineEditor != inlineEditor
        self.inlineEditor = inlineEditor
        rows = results.rows
        if !compact && rows.first?.item.kind == .running {
            if sampling == nil {
                sampling = Task { [weak self] in
                    while !Task.isCancelled && self != nil {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        self?.views.values.forEach { $0.sampleUsage() }
                    }
                }
            }
        } else {
            sampling?.cancel()
            sampling = nil
        }
        if changeSections { rebuildSections() }
        selected = results.selectedID
        self.tagForHit = tagForHit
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
                let label = Style.label(project.group, size: 13 * textScale, weight: .semibold, color: Style.toolLabel, truncate: .byTruncatingMiddle)
                label.toolTip = project.editor.app.url.path
                label.setAccessibilityLabel(L.text("resultList.recentProjects", project.group))
                canvas.addSubview(label)
                headers.append((label, y))
                y += ceil(21 * textScale) + 10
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
        let label = now.timeIntervalSince(date) < 60 ? L.text("resultList.justNow") : Self.relativeDate.localizedString(for: date, relativeTo: now)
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
        let lower = max(0, Int(floor(offset / rowHeight)))
        let upper = min(rows.count, Int(ceil(bottom / rowHeight)))
        return lower..<max(lower, upper)
    }

    private func paint() {
        let visible = visibleIndices()
        let ids = Set(visible.map { rows[$0].id })
        for id in views.keys.filter({ !ids.contains($0) }) { views.removeValue(forKey: id)?.removeFromSuperview() }
        for index in visible {
            let row = rows[index]
            let view = views[row.id] ?? ResultRow(frame: .zero)
            let newRow = view.superview == nil
            if newRow {
                canvas.addSubview(view)
                view.choose = { [weak self] id, twice in self?.onSelect?(id, twice) }
                views[row.id] = view
            }
            view.place(0, top(index), canvas.bounds.width, rowHeight)
            let label = dateLabel(row) ?? tagForHit?(row) ?? row.item.kind.displayName
            let number = numbers.firstIndex(of: row.id).map { "⌘\($0 + 1)" }
            view.show(row, selected: row.id == selected, tag: label, number: number, compact: compact, hint: parentHints[row.id], inlineEditor: inlineEditor, tabIcons: tabIcons,
                      scale: textScale)
            view.styleSelection(selectionStyle, contrast: increaseContrast)
            if newRow && sampling != nil { view.sampleUsage() }
        }
    }
}
