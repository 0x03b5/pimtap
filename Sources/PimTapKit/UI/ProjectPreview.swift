import AppKit

final class ProjectPreview: Canvas {
    let list = ResultList(compact: true)
    let heading = Style.label(size: 18, weight: .semibold)
    let expand = Button("Tab", icon: "arrow.up.left.and.arrow.down.right", hint: L.text("projectPreview.expandAndSearchRecentProjects"), size: 12)
    let shortcut = Button(icon: "keyboard", hint: L.text("projectPreview.setAppShortcut"), size: 16)
    let pick = Button(L.text("navigation.chooseFolder"), icon: "folder.badge.plus", size: 14)
    let message = Style.paragraph(size: 13)
    private let rule = Line()
    private var token: UUID?
    private var showingResults = false
    var active: Bool { token != nil }

    init() {
        super.init(frame: .zero)
        expand.useTint = true
        expand.soft = true
        expand.imagePosition = .imageTrailing
        pick.useTint = true
        pick.soft = true
        pick.isHidden = true
        message.alignment = .center
        install(heading, shortcut, expand, rule, list, message, pick)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func clear() {
        guard active else { return }
        token = nil
        isHidden = true
        heading.stringValue = ""
        message.stringValue = ""
        pick.isHidden = true
        list.show(Results(), tags: [:])
    }

    func show(_ app: DiskObject, catalog: ProjectCatalog, keyboardNavigation: Bool, canBind: Bool) {
        isHidden = false
        list.setAccessibilityLabel(L.text("projectPreview.recentProjectsClickToOpen"))
        heading.stringValue = app.title
        heading.toolTip = app.url.path
        shortcut.isHidden = !canBind
        expand.title = keyboardNavigation ? "⌃Tab" : "Tab"
        expand.toolTip = L.text("projectPreview.searchRecentProjects", expand.title)
        let ready = !catalog.loading
        if token != catalog.token || showingResults != ready {
            var results = Results()
            let request = results.begin(.none)
            results.merge(catalog.snapshot.items.map { Hit($0) }, generation: request)
            list.show(results, tags: [:])
            message.isHidden = !results.rows.isEmpty
            pick.isHidden = !ready || ProjectProvider.isAggregate(app) || catalog.snapshot.editorCount == 0
            pick.title = message.isHidden ? "" : L.text("navigation.chooseFolder")
            pick.imagePosition = message.isHidden ? .imageOnly : .imageLeading
            pick.toolTip = L.text("navigation.chooseFolder")
            pick.setAccessibilityLabel(L.text("projectPreview.chooseProjectFolder"))
            message.stringValue = ready ? catalog.snapshot.message : L.text("navigation.loadingRecentProjects")
            token = catalog.token
            showingResults = ready
        }
        needsLayout = true
    }

    func showRunningApps(_ results: Results, keyboardNavigation: Bool) {
        isHidden = false
        heading.stringValue = L.text("projectPreview.runningApps", results.rows.count)
        heading.toolTip = nil
        shortcut.isHidden = true
        pick.isHidden = true
        expand.title = keyboardNavigation ? "⌃Tab" : "Tab"
        expand.toolTip = L.text("projectPreview.chooseAnAppToQuit", expand.title)
        list.setAccessibilityLabel(L.text("projectPreview.runningAppsClickToChoose"))
        if token != results.generation {
            token = results.generation
            list.show(results, tags: [:])
            message.isHidden = !results.rows.isEmpty
            message.stringValue = L.text("navigation.noMatchingRunningApps")
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let buttonWidth: CGFloat = expand.title == "Tab" ? 64 : 76
        let end = width - buttonWidth - 12
        expand.place(end, 11, buttonWidth, 30)
        let inline = !pick.isHidden && message.isHidden
        let shortcutEdge = end - (inline ? 38 : 0)
        shortcut.place(shortcutEdge - 39, 11, 32, 30)
        heading.place(17, 12, shortcutEdge - (shortcut.isHidden ? 20 : 60), 28)
        rule.place(17, 51, width - 34, 1)
        list.place(8, 54, width - 16, bounds.height - 61)
        let y = max(60, bounds.midY - (pick.isHidden ? 8 : 42))
        message.place(24, y, width - 48, 56)
        if inline { pick.place(end - 39, 11, 32, 30) }
        else { pick.place((width - 160) / 2, y + 62, 160, 32) }
    }
}
