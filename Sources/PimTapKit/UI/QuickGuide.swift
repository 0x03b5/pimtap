import AppKit

/// Each example opens a scope or a settings pane. Showing this panel only uses
/// the application index and never needs to load an editor history.
struct GuideRow {
    enum Target: Equatable { case scope(Scope), settings(SettingsPage), utilities }
    let title: String
    let description: String
    let keys: String
    let symbol: String
    let target: Target

    static func choices(_ apps: [Item], navigation: Bool, preferences: Preferences = Preferences()) -> [GuideRow] {
        let tab = navigation ? "  ⌃Tab" : "  Tab"
        var rows = [GuideRow(title: L.text("quickGuide.recentProjectsAcrossEditors"), description: L.text("quickGuide.typeAProjectNamePinyin"), keys: "prj" + tab,
                             symbol: "clock.arrow.circlepath", target: .scope(.category(.recentProjects)))]
        let shortcuts = [(JetBrainsHistory.toolbox, "tool"), ("dev.zed.zed", "zed"), ("com.microsoft.vscode", "vscode"),
                         ("com.todesktop.230313mzl4w4u92", "cursor"), ("com.jetbrains.intellij", "idea")]
        for (bundle, term) in shortcuts where rows.count < 3 {
            let matches = apps.compactMap(\.object.projectHost).filter { $0.bundleID?.lowercased() == bundle }
            guard matches.count == 1, let app = matches.first else { continue }
            let detail = ProjectProvider.isAggregate(app) ? L.text("quickGuide.groupedByIdeSelectA") : L.text("quickGuide.returnOpensAProjectO")
            rows.append(GuideRow(title: app.title, description: detail, keys: term + tab, symbol: "folder", target: .scope(.projects(app))))
        }
        rows.append(GuideRow(title: L.text("items.filesFolders"), description: L.text("quickGuide.usePdfForPdfsOr"), keys: L.text("quickGuide.pdfKeyword"),
                             symbol: "folder", target: .scope(.category(.files))))
        rows.append(GuideRow(title: L.text("searchSession.localCalculator"), description: L.text("quickGuide.returnCopiesPressToContinue"), keys: "calc" + tab,
                             symbol: "equal.square", target: .scope(.category(.calculator))))
        rows.append(GuideRow(title: L.text("execution.quitApp"), description: L.text("quickGuide.chooseByNameOrPid"), keys: "kill" + tab,
                             symbol: "xmark.octagon", target: .scope(.category(.quitApps))))
        rows.append(GuideRow(title: L.text("navigation.runTerminalCommands"), description: L.text("quickGuide.setTheTriggerTerminalAnd"), keys: L.text("quickGuide.settings"),
                             symbol: "terminal", target: .settings(.terminal)))
        rows.append(GuideRow(title: L.text("pimTapController.backupAndDiagnostics"), description: L.text("quickGuide.backUpOrRestoreSettings"), keys: L.text("quickGuide.settings"),
                             symbol: "arrow.left.arrow.right", target: .settings(.backup)))
        rows.append(GuideRow(title: L.text("power.guide"), description: L.text("power.guideHint"),
                             keys: "wake", symbol: "cup.and.saucer", target: .utilities))
        return rows.filter { row in
            switch row.target {
            case .scope(.category(let category)): preferences.allows(category)
            case .settings(.terminal): preferences.enabled(.terminal)
            default: true
            }
        }
    }
}

final class GuideButton: Button {
    private let symbol = NSImageView()
    private let name = Style.label(size: 14, weight: .medium)
    private let detail = Style.label(size: 12, color: Style.muted)
    private let keyBackground = Canvas()
    private let keys = Style.label(size: 12, weight: .medium, color: Style.muted)

    convenience init(_ row: GuideRow) {
        let icon: NSImage?
        if case .scope(.projects(let host)) = row.target { icon = Icons.shared.image(for: host) }
        else { icon = Style.icon(row.symbol, size: 22) }
        self.init(row.title, detail: row.description, trailing: row.keys, image: icon)
    }
    init(_ title: String, detail text: String, trailing: String, image: NSImage?) {
        super.init(hint: [title, text, trailing].filter { !$0.isEmpty }.joined(separator: L.text("clipDialogs.comma")))
        symbol.image = image
        name.stringValue = title
        detail.stringValue = text
        detail.lineBreakMode = .byTruncatingMiddle
        keyBackground.radius = 7
        keyBackground.fill = Style.soft
        keyBackground.isHidden = trailing.isEmpty
        keys.alignment = .center
        keys.stringValue = trailing
        install(symbol, name, detail, keyBackground, keys)
        for item in subviews { item.setAccessibilityElement(false) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func updateStyle() {
        super.updateStyle()
        keys.textColor = currentlySelected ? .labelColor : Style.muted
        keyBackground.fill = currentlySelected ? Style.tint : Style.soft
        symbol.contentTintColor = currentlySelected ? Style.blue : Style.toolLabel
        setAccessibilitySelected(currentlySelected)
    }
    override func becomeFirstResponder() -> Bool { currentlySelected = true; return true }
    override func resignFirstResponder() -> Bool { currentlySelected = false; return true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func layout() {
        super.layout()
        symbol.place(12, 13, 26, 26)
        let width = keys.stringValue.isEmpty ? 0 : min(132, ceil(keys.intrinsicContentSize.width) + 16)
        let x = bounds.width - 14 - width
        name.place(50, 6, x - 60, 20)
        detail.place(50, 27, x - 60, 18)
        keyBackground.place(x, 14, width, 24)
        keys.place(x, 17, width, 18)
    }
}

extension Dialog {
    func routeChoices(in container: NSView, includeCancel: Bool = false) {
        handleKey = { [weak self, weak container] event in
            guard let self, let container else { return false }
            var choices = container.subviews.compactMap { $0 as? GuideButton }.map { $0 as NSButton }
            if includeCancel { choices.append(cancel) }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.keyCode
            guard !choices.isEmpty, mods.isEmpty || (key == 48 && mods == .shift) else { return false }
            let current = choices.firstIndex { $0 === firstResponder }
            if [36, 76, 49].contains(key) {
                if !event.isARepeat {
                    if let current { choices[current].performClick(nil) }
                    else { end(false) }
                }
                return true
            }
            guard [125, 126, 48].contains(key) else { return false }
            let offset = key == 126 || mods == .shift ? -1 : 1
            let index = current ?? (includeCancel ? choices.count - 1 : 0)
            let next = choices[(index + offset + choices.count) % choices.count]
            makeFirstResponder(next)
            next.scrollToVisible(next.bounds)
            return true
        }
    }
}

extension PimTapController {
    func guideDialog(_ rows: [GuideRow], select: @escaping (GuideRow.Target) -> Void) -> Dialog {
        let size = NSSize(width: 516, height: 119 + 54 * rows.count)
        let dialog = Dialog(L.text("quickGuide.pimtapQuickStart"), size: size)
        _ = dialog.note(L.text("quickGuide.tryIt"), y: 15, height: 27, size: 19, title: true)
        _ = dialog.note(L.text("quickGuide.selectReturnToEnterEsc"), y: 47, height: 23)
        for (i, row) in rows.enumerated() {
            let button = GuideButton(row)
            button.handler = { [weak dialog] in select(row.target); dialog?.end(true) }
            dialog.surface.addSubview(button)
            button.place(12, 75 + CGFloat(i * 54), size.width - 24, 52)
        }
        _ = dialog.note(L.text("quickGuide.guideDPinChooseAction"), y: size.height - 33, height: 20)
        dialog.routeChoices(in: dialog.surface)
        return dialog
    }

    func showGuide() {
        guard hasSession, !suspended, !executing, openDialog == nil, !field.isComposing else { return }
        let rows = GuideRow.choices(session.applications, navigation: preferences.keyboardNavigation, preferences: preferences)
        var chosen: GuideRow.Target?
        let dialog = guideDialog(rows) { chosen = $0 }
        let first = dialog.surface.subviews.first { $0 is GuideButton }
        present(dialog, responder: first) { [weak self] ok in
            guard let self, ok, let chosen else { return }
            switch chosen {
            case .utilities:
                navigate { session.start(); session.type("wake") }
            case .scope(let next):
                if let host = next.projectHost, !session.applications.contains(where: { $0.object.local == host }) || !isCurrent(host) {
                    view.notice(L.text("quickGuide.editorChangedPressRAnd"))
                    return
                }
                if session.scope != next { navigate { session.enter(next) } }
            case .settings(let page): showSettings(page)
            }
        }
    }
}
