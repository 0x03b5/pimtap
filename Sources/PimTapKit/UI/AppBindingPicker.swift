import AppKit

@MainActor
final class AppBindingPicker: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let dialog = Dialog(L.text("appBindingPicker.addApp"), size: NSSize(width: 468, height: 416), confirm: L.text("appBindingPicker.next"))
    let search = NSSearchField()
    let table = NSTableView()
    private let apps: [Item]
    private let bound: Set<String>
    private var matches: [Hit] = []
    private let empty = Style.label(L.text("appBindingPicker.noMatchingApps"), size: 13, color: .secondaryLabelColor)
    var selected: Item? { matches[safe: table.selectedRow]?.item }

    init(apps: [Item], bindings: [Binding]) {
        self.apps = apps.filter { $0.kind == .app && $0.object.local?.canRemember == true }
        bound = Set(bindings.map { $0.target.id })
        super.init()
        dialog.defaultOK = true
        search.placeholderString = L.text("appBindingPicker.searchByAppNameOr")
        search.setAccessibilityLabel(L.text("appBindingPicker.searchApps"))
        search.delegate = self
        search.place(20, 17, 428, 28)
        let scroll = NSScrollView()
        scroll.place(20, 56, 428, 266)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        column.width = scroll.contentSize.width
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 41
        table.style = .plain
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsEmptySelection = false
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(choose)
        table.setAccessibilityLabel(L.text("appBindingPicker.appList"))
        scroll.documentView = table
        empty.alignment = .center
        empty.place(42, 172, 384, 24)
        dialog.surface.install(search, scroll, empty)
        _ = dialog.note(L.text("appBindingPicker.canTFindAnApp"), y: 331, height: 22, size: 12)
        dialog.validate = { [weak self] in self?.selected != nil }
        dialog.handleKey = { [weak self] event in
            guard let self, [125, 126].contains(event.keyCode),
                  event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty else { return false }
            select(table.selectedRow + (event.keyCode == 125 ? 1 : -1))
            return true
        }
        reload()
    }

    @objc private func choose() {
        if table.clickedRow >= 0 { dialog.end(true) }
    }

    private func select(_ row: Int) {
        guard matches.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func controlTextDidChange(_ notification: Notification) { reload() }

    private func reload() {
        let query = Query(search.stringValue, scope: .category(.apps))
        matches = query.ordered(apps.compactMap { query.match($0) })
        table.reloadData()
        select(0)
        empty.isHidden = !matches.isEmpty
        dialog.ok.isEnabled = !matches.isEmpty
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = matches[row].item
        let cell = NSTableCellView()
        let icon = NSImageView()
        icon.image = Icons.shared.image(for: item)
        icon.place(5, 5, 30, 30)
        let name = Style.label(item.title, size: 13, weight: .medium, truncate: .byTruncatingTail)
        name.place(43, 21, 300, 18)
        let path = Style.label(item.object.local?.url.path ?? "", size: 11, color: .secondaryLabelColor, truncate: .byTruncatingMiddle)
        path.place(43, 3, 350, 16)
        cell.install(icon, name, path)
        if bound.contains(item.id) {
            let badge = Style.label(L.text("appBindingPicker.configured"), size: 11.5, color: .secondaryLabelColor)
            badge.place(352, 21, 45, 18)
            cell.addSubview(badge)
        }
        cell.toolTip = path.stringValue
        cell.textField = name
        cell.imageView = icon
        return cell
    }
}
