import AppKit

extension ClipGroup {
    static let colors: [NSColor] = [.systemGreen, .systemPurple, .systemBlue, .systemPink, .systemYellow, .systemTeal, .systemRed]
    var tint: NSColor { Self.colors[safe: color] ?? .systemGreen }
}

private final class GroupButton: Button {
    var dragged: ((NSPoint, Bool) -> Void)?
    override func mouseDown(with event: NSEvent) {
        guard let dragged, let window else { super.mouseDown(with: event); return }
        var moving = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if abs(next.locationInWindow.x - event.locationInWindow.x) > 4 { moving = true }
            if moving {
                autoscroll(with: next)
                dragged(next.locationInWindow, next.type == .leftMouseUp)
            }
            if next.type == .leftMouseUp {
                if !moving { performClick(nil) }
                break
            }
        }
    }
}

private final class ClipRow: Canvas {
    let icon = NSImageView()
    let name = Style.label(size: 15, weight: .medium)
    let detail = Style.label(size: 12)
    let badge = Style.label(size: 12)
    let dot = Canvas()

    override init(frame: NSRect) {
        super.init(frame: frame)
        install(icon, name, detail, badge, dot)
        icon.imageScaling = .scaleProportionallyUpOrDown
        radius = 11
        dot.radius = 4
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ clip: Clip, group: ClipGroup?, selected: Bool) {
        fill = selected ? Style.selected : nil
        name.textColor = selected ? .white : .labelColor
        detail.textColor = selected ? .white.withAlphaComponent(0.85) : Style.muted
        badge.textColor = detail.textColor
        dot.fill = group?.tint
        icon.contentTintColor = selected ? .white : Style.blue
        if let data = clip.png, let cg = ClipBoard.image(data, pixels: 100) {
            icon.image = NSImage(cgImage: cg, size: .zero)
        } else if !clip.source.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.source) {
            icon.image = Icons.shared.fileIcon(at: url)
        } else {
            icon.image = Style.icon(clip.isLink ? "link" : clip.isSnippet ? "doc.text" : "doc.on.clipboard", size: 24)
        }
        name.stringValue = clip.title.isEmpty ? clip.summary : clip.title
        let source = clip.sourceName ?? clip.source.split(separator: ".").last.map(String.init) ?? ""
        detail.stringValue = clip.isSnippet ? (clip.title.isEmpty ? clip.kind : clip.summary) :
            (source.isEmpty ? clip.kind : source + " · " + clip.kind)
        badge.stringValue = group?.name ?? clip.date.formatted(.relative(presentation: .named).locale(L.locale))
        setAccessibilityLabel([name.stringValue, detail.stringValue, badge.stringValue].joined(separator: L.text("clipDialogs.comma")))
        setAccessibilitySelected(selected)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let tag = min(130, ceil(badge.cell?.cellSize.width ?? badge.intrinsicContentSize.width) + 9)
        icon.place(13, 11, 40, 40)
        name.place(66, 9, width - tag - 108, 22)
        detail.place(66, 33, width - tag - 108, 19)
        badge.alignment = .right
        badge.place(width - tag - 16, 21, tag, 19)
        dot.place(width - tag - 30, 27, 8, 8)
    }
}

private final class ClipTable: NSTableView {
    var choose: ((Int, Bool) -> Void)?
    var context: ((Int, NSEvent) -> Void)?
    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { choose?(row, event.clickCount == 2) }
    }
    override func rightMouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { context?(row, event) }
    }
}

final class ClipSurface: Canvas, NSTableViewDelegate, NSTableViewDataSource {
    static let size = NSSize(width: 680, height: 556)
    let input = QueryField()
    let add = Button(icon: "plus.circle", hint: L.text("clipDialogs.newGroup"), size: 18)
    let new = Button(L.text("clipSurface.newSnippet"), icon: "plus", hint: L.text("clipSurface.newSnippetN"))
    let more = Button(icon: "ellipsis.circle", hint: L.text("clipSurface.historyGroupsAndMoreActions"), size: 18)
    let status = Button()
    let preview = Button(L.text("clipSurface.previewY"))
    let edit = Button()
    let copy = Button(L.text("clipController.copyC"))
    let enablePaste = Button(L.text("clipSurface.enablePaste"), hint: L.text("clipDialogs.autoPasteAccessibility"))
    let paste = Button(L.text("clipSurface.paste"))
    let empty = Style.label(size: 15, weight: .medium)
    let hint = Style.label(size: 13, color: Style.muted)
    let start = Button()
    let notice = Style.label(size: 12, weight: .medium, color: Style.blue)
    private let tabs = NSScrollView(), strip = Canvas(), scroll = NSScrollView(), table = ClipTable()
    private let topLine = Line(), middleLine = Line(), bottomLine = Line()
    private var groups = [ClipGroup]()
    private var rows = [Clip]()
    private var selection: Int?
    var choose: ((Int, Bool) -> Void)? { didSet { table.choose = choose } }
    var context: ((Int, NSEvent) -> Void)? { didSet { table.context = context } }
    var selectScope: ((ClipScope) -> Void)?
    var moveGroup: ((UUID, UUID) -> Void)?
    var groupMenu: ((ClipGroup) -> NSMenu)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        radius = 19
        fill = .textBackgroundColor
        input.placeholderAttributedString = NSAttributedString(string: L.text("clipSurface.searchClipboardAndSnippets"), attributes: [.foregroundColor: NSColor.secondaryLabelColor])
        input.setAccessibilityLabel(L.text("clipSurface.searchClipboardAndSnippets"))
        input.font = .systemFont(ofSize: 21)
        tabs.drawsBackground = false
        tabs.documentView = strip
        let column = NSTableColumn(identifier: .init("clips"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.intercellSpacing = .init(width: 0, height: 2)
        table.rowHeight = 62
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L.text("clipSurface.clipboardAndSnippetsList"))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        for label in [empty, hint, notice] { label.alignment = .center }
        start.currentlySelected = true
        paste.currentlySelected = true
        enablePaste.isHidden = true
        enablePaste.currentlySelected = true
        notice.isHidden = true
        install(tabs, add, topLine, input, new, more, middleLine, scroll, bottomLine, status, enablePaste, preview, edit, copy, paste, empty, hint, start, notice)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        tabs.place(12, 9, w - 64, 34)
        add.place(w - 46, 9, 34, 34)
        topLine.place(0, 51, w, 1)
        let newWidth = max(94, ceil(new.intrinsicContentSize.width) + 12)
        input.place(20, 67, w - 92 - newWidth, 32)
        new.place(w - 52 - newWidth, 64, newWidth, 34)
        more.place(w - 48, 64, 34, 34)
        middleLine.place(0, 110, w, 1)
        scroll.place(10, 119, w - 20, h - 174)
        table.tableColumns.first?.width = scroll.contentSize.width
        bottomLine.place(0, h - 48, w, 1)
        let y = h - 40
        let pasteWidth = max(78, ceil(paste.intrinsicContentSize.width) + 16)
        let right = !enablePaste.isHidden ? w - 134 : (paste.isHidden ? w : w - pasteWidth - 2)
        status.place(12, y, min(218, right - 362), 32)
        enablePaste.place(w - 144, y, 132, 32)
        preview.place(right - 336, y, 102, 32)
        edit.place(right - 232, y, 140, 32)
        copy.place(right - 89, y, 78, 32)
        paste.place(w - pasteWidth - 12, y, pasteWidth, 32)
        notice.place(14, y + 6, w - 28, 22)
        empty.place(10, h/2 - 30, w - 20, 24)
        hint.place(10, h/2 + 1, w - 20, 20)
        start.place(w/2 - 84, h/2 + 40, 168, 34)
    }

    func showTabs(_ groups: [ClipGroup], _ scope: ClipScope, history: Bool = true) {
        self.groups = groups
        strip.subviews.forEach { $0.removeFromSuperview() }
        var fixed: [(ClipScope, String, NSColor)] = [(.all, L.text("clipSurface.all"), .systemGray)]
        if history && !groups.isEmpty {
            fixed.append((.history, L.text("clipLibrary.clipboard"), .systemOrange))
            fixed.append((.snippets, L.text("clipSurface.allSnippets"), .systemBlue))
        }
        var x: CGFloat = 0
        var active: NSView?
        for (key, name, tint) in fixed + groups.map({ (.group($0.id), $0.name, $0.tint) }) {
            let button = GroupButton("  " + name, icon: "circle.fill", hint: name, size: 10) { [weak self] in self?.selectScope?(key) }
            button.currentlySelected = key == scope
            button.image = Style.icon("circle.fill", size: 10)?.withSymbolConfiguration(.init(paletteColors: [tint]))
            button.contentTintColor = nil
            button.font = .systemFont(ofSize: 14, weight: key == scope ? .semibold : .regular)
            let width = min(154, button.intrinsicContentSize.width + 22)
            strip.addSubview(button)
            button.place(x, 0, width, 34)
            x += width + 3
            if key == scope { active = button }
            if case .group(let id) = key, let group = groups.first(where: { $0.id == id }) {
                button.menu = groupMenu?(group)
                button.toolTip = name + L.text("clipSurface.dragToReorderRightClick")
                button.dragged = { [weak self] point, end in self?.drag(id, point, end) }
            }
        }
        strip.place(0, 0, x, 34)
        if let active { active.scrollToVisible(active.bounds) }
    }

    private func drag(_ id: UUID, _ point: NSPoint, _ end: Bool) {
        let local = strip.convert(point, from: nil)
        for (group, view) in zip(groups, strip.subviews.suffix(groups.count)) {
            let over = view.frame.contains(local) && group.id != id
            (view as? Button)?.soft = !end && over
            if end && over { moveGroup?(id, group.id); return }
        }
    }

    func show(_ items: [Clip], selected: Int?) {
        rows = items
        selection = selected
        table.reloadData()
        if let selected { table.scrollRowToVisible(selected) }
        scroll.isHidden = items.isEmpty
        empty.isHidden = !items.isEmpty
        hint.isHidden = !items.isEmpty
        start.isHidden = !items.isEmpty
    }

    func select(_ index: Int) {
        let updated = IndexSet([selection, index].compactMap { $0 })
        selection = index
        table.reloadData(forRowIndexes: updated, columnIndexes: IndexSet(integer: 0))
        table.scrollRowToVisible(index)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let clip = rows[safe: row] else { return nil }
        let key = NSUserInterfaceItemIdentifier("clipRow")
        let view = tableView.makeView(withIdentifier: key, owner: self) as? ClipRow ?? ClipRow()
        view.identifier = key
        view.show(clip, group: groups.first { $0.id == clip.group }, selected: selection == row)
        return view
    }
}
