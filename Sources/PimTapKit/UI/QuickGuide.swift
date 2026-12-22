import AppKit

/// Each example opens a scope or a settings pane. Showing this panel only uses
/// the application index and never needs to load an editor history.
struct GuideRow {
    enum Target: Equatable { case scope(Scope), settings(SettingsPage) }
    let title: String
    let description: String
    let keys: String
    let symbol: String
    let target: Target

    static func choices(_ apps: [Item], navigation: Bool) -> [GuideRow] {
        let tab = navigation ? "  ⌃Tab" : "  Tab"
        var rows = [GuideRow(title: "跨编辑器找最近项目", description: "输入项目名、拼音首字母或编辑器名称", keys: "prj" + tab,
                             symbol: "clock.arrow.circlepath", target: .scope(.category(.recentProjects)))]
        let shortcuts = [(JetBrainsHistory.toolbox, "tool"), ("dev.zed.zed", "zed"), ("com.microsoft.vscode", "vscode"),
                         ("com.todesktop.230313mzl4w4u92", "cursor"), ("com.jetbrains.intellij", "idea")]
        for (bundle, term) in shortcuts where rows.count < 3 {
            let matches = apps.compactMap(\.object.projectHost).filter { $0.bundleID?.lowercased() == bundle }
            guard matches.count == 1, let app = matches.first else { continue }
            let detail = ProjectProvider.isAggregate(app) ? "按 IDE 分组，选中项目后回车打开" : "回车打开项目，⌘O 另选一个文件夹"
            rows.append(GuideRow(title: app.title, description: detail, keys: term + tab, symbol: "folder", target: .scope(.projects(app))))
        }
        rows.append(GuideRow(title: "文件与目录", description: "用 pdf 筛选文件，用半角逗号只搜目录", keys: "pdf  关键词",
                             symbol: "folder", target: .scope(.category(.files))))
        rows.append(GuideRow(title: "本地计算器", description: "回车复制，按 = 回填后继续计算", keys: "calc" + tab,
                             symbol: "equal.square", target: .scope(.category(.calculator))))
        rows.append(GuideRow(title: "备份与恢复", description: "使用 iCloud 云盘或手动导入导出配置", keys: "设置",
                             symbol: "arrow.left.arrow.right", target: .settings(.backup)))
        return rows
    }
}

final class GuideButton: Button {
    private let symbol = NSImageView()
    private let name = Style.label(size: 14, weight: .medium)
    private let detail = Style.label(size: 12, color: Style.muted)
    private let keys = Style.label(size: 13, weight: .medium, color: Style.blue)

    convenience init(_ row: GuideRow) {
        let icon: NSImage?
        if case .scope(.projects(let host)) = row.target { icon = Icons.shared.image(for: host) }
        else { icon = Style.icon(row.symbol, size: 22) }
        self.init(row.title, detail: row.description, trailing: row.keys, image: icon)
    }
    init(_ title: String, detail text: String, trailing: String, image: NSImage?) {
        super.init(hint: [title, text, trailing].filter { !$0.isEmpty }.joined(separator: "，"))
        symbol.image = image
        symbol.contentTintColor = Style.blue
        name.stringValue = title
        detail.stringValue = text
        detail.lineBreakMode = .byTruncatingMiddle
        keys.alignment = .right
        keys.stringValue = trailing
        install(symbol, name, detail, keys)
        for item in subviews { item.setAccessibilityElement(false) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { currentlySelected = true; return true }
    override func resignFirstResponder() -> Bool { currentlySelected = false; return true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func layout() {
        super.layout()
        symbol.place(12, 13, 26, 26)
        name.place(50, 6, bounds.width - 180, 20)
        detail.place(50, 27, bounds.width - 180, 18)
        keys.place(bounds.width - 139, 15, 124, 21)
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
        let dialog = Dialog("PimTap 快速上手", size: size)
        _ = dialog.note("从这里试一次", y: 15, height: 27, size: 19, title: true)
        _ = dialog.note("↑ ↓ 选择，回车进入。按 Esc 返回当前搜索。", y: 47, height: 23)
        for (i, row) in rows.enumerated() {
            let button = GuideButton(row)
            button.handler = { [weak dialog] in select(row.target); dialog?.end(true) }
            dialog.surface.addSubview(button)
            button.place(12, 75 + CGFloat(i * 54), size.width - 24, 52)
        }
        _ = dialog.note("主框中按 ⌘/ 再看指南    ·    ⌘D 固定    ·    ← → 选动作", y: size.height - 33, height: 20)
        dialog.routeChoices(in: dialog.surface)
        return dialog
    }

    func showGuide() {
        guard hasSession, !suspended, !executing, openDialog == nil, !field.isComposing else { return }
        let rows = GuideRow.choices(session.applications, navigation: preferences.keyboardNavigation)
        var chosen: GuideRow.Target?
        let dialog = guideDialog(rows) { chosen = $0 }
        let first = dialog.surface.subviews.first { $0 is GuideButton }
        present(dialog, responder: first) { [weak self] ok in
            guard let self, ok, let chosen else { return }
            switch chosen {
            case .scope(let next):
                if let host = next.projectHost, !session.applications.contains(where: { $0.object.local == host }) || !isCurrent(host) {
                    view.notice("编辑器已变化，按 ⌘R 刷新后再试。")
                    return
                }
                if session.scope != next { navigate { session.enter(next) } }
            case .settings(let page): showSettings(page)
            }
        }
    }
}
