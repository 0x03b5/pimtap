import AppKit

/// Filtering changes only the rows. Keep the search field and its input method attached.
final class BrowserDirectory: Canvas, NSSearchFieldDelegate {
    struct Entry {
        let browser: Browser
        let name: String
        let detail: String
        let status: String
        let icon: NSImage
    }

    let search = NSSearchField()
    private let empty = Style.label(L.text("browserDirectory.empty"), color: Style.muted)
    private var entries: [Entry] = []
    private(set) var rows: [GuideButton] = []
    private var dividers: [Line] = []
    var onSelect: ((Browser) -> Void)?
    var onResize: ((CGFloat) -> Void)?
    var savedOffset = NSPoint.zero

    init() {
        super.init(frame: .zero)
        let title = Style.label(L.text("browserDirectory.title"), size: 15, weight: .semibold)
        search.placeholderString = L.text("browserDirectory.search")
        search.setAccessibilityLabel(search.placeholderString)
        search.delegate = self
        install(title, search, empty)
        title.place(0, 5, 220, 23)
        search.place(252, 0, 244, 30)
        empty.alignment = .center
        empty.place(0, 76, 496, 24)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ entries: [Entry]) {
        self.entries = entries
        reload()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (search.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        reload()
    }

    private func reload() {
        let focused = rows.first { $0 === window?.firstResponder }?.identifier
        rows.forEach { $0.removeFromSuperview() }
        dividers.forEach { $0.removeFromSuperview() }
        rows = []
        dividers = []
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var y: CGFloat = 43
        for entry in entries where query.isEmpty || entry.name.localizedCaseInsensitiveContains(query) {
            if !rows.isEmpty {
                let divider = Line()
                addSubview(divider)
                divider.place(50, y - 2, 440, 1)
                dividers.append(divider)
            }
            let row = GuideButton(entry.name, detail: entry.detail, trailing: entry.status + "   ›",
                                  image: entry.icon)
            row.identifier = .init(entry.browser.bundleID)
            row.setAccessibilityLabel([entry.name, entry.detail, entry.status].joined(separator: " · "))
            row.handler = { [weak self] in self?.onSelect?(entry.browser) }
            addSubview(row)
            row.place(0, y, 496, 52)
            rows.append(row)
            y += 57
        }
        empty.isHidden = !rows.isEmpty
        onResize?(max(y, 112))
        window?.recalculateKeyViewLoop()
        if let focused, let row = rows.first(where: { $0.identifier == focused }) { window?.makeFirstResponder(row) }
    }

    func handle(_ code: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        guard let window else { return false }
        let editing = search.currentEditor() != nil
        if flags == .command && code == 3 {
            search.scrollToVisible(search.bounds)
            window.makeFirstResponder(search)
            search.selectText(nil)
            return true
        }
        guard flags.isEmpty else { return false }
        if code == 53 && !search.stringValue.isEmpty {
            search.stringValue = ""
            reload()
            return true
        }
        if editing && [36, 76].contains(code) {
            rows.first?.performClick(nil)
            return true
        }
        guard [125, 126].contains(code), !rows.isEmpty else { return false }
        let index = rows.firstIndex { $0 === window.firstResponder }
        guard editing || index != nil else { return false }
        let next = (index ?? -1) + (code == 125 ? 1 : -1)
        let target: NSView = next < 0 ? search : rows[min(rows.count - 1, next)]
        window.makeFirstResponder(target)
        target.scrollToVisible(target.bounds)
        return true
    }
}
