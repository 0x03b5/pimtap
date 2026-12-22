import AppKit

enum SettingsPage: String, CaseIterable {
    case general = "通用", keys = "快捷键", files = "文件", browsers = "书签与标签页", features = "功能", plugins = "插件", privacy = "排序与隐私", backup = "备份与诊断"
    case terminal = "终端"

    var displayName: String {
        switch self {
        case .general: L.text("pimTapController.general")
        case .keys: L.text("backupSettings.shortcuts")
        case .files: L.text("items.files")
        case .browsers: L.text("pimTapController.bookmarksAndTabs")
        case .features: L.text("pimTapController.features")
        case .plugins: L.text("navigation.plugins")
        case .privacy: L.text("pimTapController.rankingAndPrivacy")
        case .backup: L.text("pimTapController.backupAndDiagnostics")
        case .terminal: L.text("featureSettings.terminal")
        }
    }

    static let tabs = allCases.filter { $0 != .terminal }
    var tab: SettingsPage { self == .terminal ? .features : self }
}

@MainActor
final class PimTapController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let panel = SearchPanel()
    var runUtility: ((PowerCommand) -> Void)?
    let session: SearchSession
    let pasteboard: NSPasteboard
    let store: PreferenceStore
    var view: SearchSurface { panel.view }
    var field: QueryField { view.input }
    var selected: Item? { session.results.selected }
    var preferences: Preferences { store.value }
    var settings: ((SettingsPage, Item?) -> Void)?
    var refreshSources: (() -> Void)?
    var refreshApplicationIndex: (() -> Void)?
    var validateBookmark: ((Item) async -> Bool)?
    var activateTab: ((Tab) async -> Bool)?
    var verifyTab: ((Tab) async -> Bool)?
    var onOpen: ((Item, Query?) -> Void)?
    var didLaunch: ((NSRunningApplication) -> Void)?
    var runTerminal: (TerminalApp, String) async throws -> Void = { try await $0.run($1) }
    var openProject: (URL, URL) async throws -> Void = PimTapController.openInIDE
    var openWebPage: (URL, URL?) async throws -> Void = PimTapController.openInBrowser
    var onEnd: (() -> Void)?
    var openClips: (() -> Void)?
    var contextSettings: SettingsPage {
        if session.inTerminal { return .terminal }
        if session.calculating { return .features }
        if case .plugin = selected?.object { return .plugins }
        return .general
    }
    var showRanking: (() -> Void)?
    var pinned = false
    var suspended = false
    var executing = false
    var pluginProcess: PluginProcess?
    var openDialog: NSPanel?
    var editing = false { didSet { view.setEditing(editing) } }
    var commandHeld = false
    var optionHeld = false
    var replacing = false
    var sessionID = UUID()
    var hasSession = false
    var wasComposing = false
    var executionTask: Task<Void, Never>?
    private var previousApp: NSRunningApplication?
    private var outsideClickMonitor: Any?
    private var isRendering = false
    private var previousGeneration: UUID?
    private var previousSelected: String?
    private var savedSettings: (position: ReturnPoint, action: Action?, mode: Mode, style: Bool, selection: NSRange)?
    private var restoreAction: (generation: UUID, id: String, action: Action)?

    init(store: PreferenceStore, pasteboard: NSPasteboard = .general, projects: ProjectCatalog = ProjectCatalog(),
         faviconSupport: URL = AppLocations.current.support) {
        self.store = store
        self.session = SearchSession(store: store, projects: projects)
        self.pasteboard = pasteboard
        super.init()
        let icons = TabIcons(support: faviconSupport)
        view.list.tabIcons = icons
        view.preview.tabIcons = icons
        field.delegate = self
        field.didClick = { [weak self] in self?.beginEditing() }
        session.didUpdate = { [weak self] in self?.render() }
        session.scrollOffset = { [weak self] in self?.view.list.offset ?? 0 }
        panel.intercept = { [weak self] event in self?.handle(event) ?? false }
        panel.flags = { [weak self] flags in self?.flagsChanged(flags) }
        panel.delegate = self
        view.onAction = { [weak self] in self?.run($0) }
        view.list.didScroll = { [weak self] in
            guard let self, !isRendering else { return }
            session.results.freeze()
        }
        view.list.onSelect = { [weak self] id, double in
            guard let self, !executing, !field.isComposing, !suspended, session.results.rows.contains(where: { $0.id == id }) else { return }
            endEditing()
            session.results.select(id, user: true)
            render()
            panel.focus()
            if double { runDefault() }
        }
        view.top.handler = { [weak self] in
            guard let self else { return }
            pinned.toggle()
            render()
            panel.focus()
        }
        view.guide.handler = { [weak self] in self?.showGuide() }
        view.filter.handler = { [weak self] in self?.chooseScope() }
        view.chooseProject.handler = { [weak self] in self?.chooseProjectFolder() }
        view.quick.handler = { [weak self] in
            guard let self else { return }
            navigate { session.quick(!session.isQuick || !session.expanded) }
        }
        view.clear.handler = { [weak self] in self?.navigate { self?.session.type("") } }
        view.back.handler = { [weak self] in self?.goBack() }
        view.favorite.handler = { [weak self] in self?.pinSelected() }
        view.settings.handler = { [weak self] in
            guard let self else { return }
            showSettings(contextSettings)
        }
        view.preview.shortcut.handler = { [weak self] in self?.showSettings(.keys, item: self?.selected) }
        view.projectPreview.shortcut.handler = view.preview.shortcut.handler
        view.projectPreview.expand.handler = { [weak self] in self?.enterSelection() }
        view.projectPreview.pick.handler = { [weak self] in
            guard let self, let host = selected?.object.projectHost, session.projects.host == host else { return }
            enterSelection()
            if session.scope.projectEditor == host { chooseProjectFolder() }
        }
        view.projectPreview.list.onSelect = { [weak self] id, _ in
            guard let self, hasSession, !suspended, !executing, !field.isComposing else { return }
            if selected?.object == .entry(.quitApps) {
                navigate { session.enter(.category(.quitApps), select: .restore(id)) }
                return
            }
            guard let host = selected?.object.projectHost, session.projects.host == host,
                  let item = session.projects.snapshot.items.first(where: { $0.id == id }) else { return }
            session.results.freeze()
            execute(item, action: .open)
        }
        view.detail.handler = { [weak self] in self?.view.showDetails.toggle() }
        view.status.handler = { [weak self] in self?.statusAction() }
        view.emptyButton.handler = { [weak self] in self?.emptyAction() }
        view.calculation.sample.handler = { [weak self] in
            guard let self, session.calculating, session.text.isEmpty else { return }
            navigate { session.type("128 × 3.5") }
        }
    }

    func toggle() {
        if let dialog = openDialog { dialog.makeKeyAndOrderFront(nil); return }
        guard !suspended, !executing, !field.isComposing else { return }
        if panel.isVisible && panel.isKeyWindow { dismiss(restore: true) }
        else if panel.isVisible && pinned { panel.focus() }
        else { show() }
    }

    func show() {
        if let pluginProcess { pluginProcess.focus(); return }
        if hasSession { panel.focus(); return }
        previousApp = NSWorkspace.shared.frontmostApplication
        hasSession = true
        sessionID = UUID()
        editing = false
        suspended = false
        wasComposing = false
        commandHeld = false
        optionHeld = false
        view.showDetails = false
        field.stringValue = ""
        panel.position(mouseScreen: preferences.mouseScreen, expanded: preferences.expanded)
        session.start()
        panel.focus()
        // A nonactivating panel can leave the clicked app frontmost throughout
        // the session, without a key-window transition when the user clicks back.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.dismissOnBlur()
        }
        field.editor?.setSelectedRange(NSRange(location: 0, length: 0))
    }

    func dismiss(restore: Bool) {
        pluginProcess?.stop()
        pluginProcess = nil
        guard hasSession else { return }
        hasSession = false
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        sessionID = UUID()
        executing = false
        executionTask?.cancel()
        executionTask = nil
        suspended = false
        savedSettings = nil
        restoreAction = nil
        if let dialog = openDialog as? Dialog { dialog.end(false) }
        if let picker = openDialog as? NSOpenPanel { picker.cancel(nil) }
        openDialog = nil
        panel.orderOut(nil)
        panel.makeFirstResponder(nil)
        field.stringValue = ""
        session.close()
        view.list.tabIcons?.clear()
        view.list.show(session.results, tags: [:])
        view.preview.clear()
        view.projectPreview.clear()
        view.notice("")
        view.calculation.clear()
        view.showActions([], selected: 0, option: false)
        if restore { restoreFocus() }
        previousApp = nil
        onEnd?()
    }

    func restoreFocus() {
        // A nonactivating panel normally returns keyboard focus as soon as it is ordered out.
        // Only reactivate the captured owner if PimTap itself became the foreground process.
        guard let previousApp, !previousApp.isTerminated, previousApp != NSRunningApplication.current,
              NSWorkspace.shared.frontmostApplication == .current else { return }
        previousApp.activate()
    }

    func windowDidResignKey(_ notification: Notification) {
        commandHeld = false
        optionHeld = false
        view.list.removeNumbers()
        let id = sessionID
        Task { @MainActor [weak self] in
            guard let self, sessionID == id, !panel.isKeyWindow else { return }
            dismissOnBlur()
        }
    }

    func dismissOnBlur() {
        guard hasSession, panel.isVisible, !suspended, !executing, openDialog == nil, !pinned, !field.isComposing else { return }
        dismiss(restore: false)
    }

    func showSettings(_ page: SettingsPage, item: Item? = nil) {
        guard let settings, !field.isComposing, !executing, !suspended else { return }
        suspendPanel()
        settings(page, item)
    }

    func suspendPanel() {
        savedSettings = (session.savePosition(), actions[safe: session.results.action], preferences.mode, preferences.expanded, field.selection)
        suspended = true
        panel.orderOut(nil)
        session.suspend()
        view.list.tabIcons?.clear()
        view.preview.clear()
        view.projectPreview.clear()
        view.calculation.clear()
        view.list.show(session.results, tags: [:])
    }

    func resume() {
        guard hasSession, let savedSettings else { suspended = false; return }
        self.savedSettings = nil
        session.resume(savedSettings.position, previousMode: savedSettings.mode, previousStyle: savedSettings.style)
        if let id = savedSettings.position.selected, let action = savedSettings.action {
            restoreAction = (session.results.generation, id, action)
        }
        suspended = false
        field.stringValue = session.text
        panel.position(mouseScreen: preferences.mouseScreen, expanded: session.visible)
        render()
        panel.focus()
        if NSMaxRange(savedSettings.selection) <= (session.text as NSString).length {
            field.editor?.setSelectedRange(savedSettings.selection)
        }
    }

    func navigate(_ change: () -> Void) {
        guard !field.isComposing, !executing else { return }
        endEditing()
        view.showDetails = false
        change()
        field.stringValue = session.text
        // Navigation may update a hidden panel. Only explicit presentation should order it front.
        guard panel.isVisible else { return }
        panel.focus(selectAll: session.query.isPath)
        if !session.query.isPath { field.editor?.setSelectedRange(NSRange(location: (session.text as NSString).length, length: 0)) }
    }

    func goBack() { navigate { session.back() } }

    func refreshFromKeyboard() {
        view.list.tabIcons?.clear()
        if session.scope.inQuitApps || selected?.object == .entry(.quitApps) {
            session.runningAppsChanged()
            view.notice(L.text("pimTapController.runningAppsRefreshed"))
            return
        }
        if session.scope.inProjects, let refreshApplicationIndex {
            refreshApplicationIndex()
            view.notice(L.text("pimTapController.refreshingAppsAndRecentProjects"))
            return
        }
        if !session.scope.inProjects && !session.calculating && !session.inTerminal { refreshSources?() }
        refreshResults()
    }

    // The app index and bookmarks can finish in either order. Keep an explicit
    // action across both updates, including while the target is still pending.
    func refreshResults(sourceUpdated: Bool = false) {
        guard hasSession, !suspended else { return }
        if sourceUpdated && session.inTerminal { return }
        if sourceUpdated && session.query.groupsBySource && session.results.followsFirst && session.address == nil {
            session.search()
            return
        }
        let id = session.results.idToRestore
        let action = actions[safe: session.results.action] ?? (restoreAction?.id == id ? restoreAction?.action : nil)
        session.refresh()
        if let id, let action {
            restoreAction = (session.results.generation, id, action)
            render()
        }
    }

    func canSave(_ item: Item) -> Bool {
        if let disk = item.object.local { return !session.fromPath && !session.query.isPath && disk.canRemember }
        if case .bookmark(let mark) = item.object { return mark.automationPath == nil }
        return false
    }

    func canBind(_ item: Item) -> Bool {
        guard canSave(item) else { return false }
        if case .bookmark(let bookmark) = item.object {
            return preferences.bookmarks[bookmark.browser] == .direct && !bookmark.address.needsConfirmation
        }
        return item.object.local?.isSafeToOpen == true
    }

    func running(_ item: Item) -> NSRunningApplication? {
        if let app = item.object.runningApp { return app.resolve() }
        guard let disk = item.object.local, let bundleID = disk.bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            $0.bundleURL?.resolvingSymlinksInPath().path == disk.url.resolvingSymlinksInPath().path && !$0.isTerminated
        }
    }

    var actions: [Action] {
        guard let selected else { return [] }
        var available = Action.available(for: selected, in: session.scope, running: running(selected) != nil,
                                         isPath: session.query.isPath, canSave: canSave(selected))
        if available.contains(.editFolder) || available.contains(.chooseEditor) {
            let source = selected.object.project?.editor.app.id
            if !session.applications.contains(where: { item in
                guard let app = item.object.projectHost else { return false }
                return app.id != source && !ProjectProvider.isAggregate(app)
            }) {
                available.removeAll { $0 == .editFolder || $0 == .chooseEditor }
            }
        }
        return available
    }

    func render() {
        guard hasSession && !suspended && !isRendering else { return }
        isRendering = true
        defer { isRendering = false }
        if let saved = restoreAction {
            if saved.generation != session.results.generation || session.results.frozen { restoreAction = nil }
            else if selected?.id == saved.id {
                if let index = actions.firstIndex(of: saved.action) {
                    if index != 0 { session.results.chooseAction(index) }
                } else {
                    session.results.select(nil)
                    session.results.numberSelectsOnly = true
                }
                restoreAction = nil
            } else if !session.pending { restoreAction = nil }
        }
        let results = session.results
        if session.tabs.isEmpty { view.list.tabIcons?.clear() }
        let changed = previousGeneration != results.generation
        let reveal = changed || previousSelected != results.selectedID
        previousGeneration = results.generation
        previousSelected = results.selectedID
        if !session.scope.inProjects {
            let preview = selected?.object.projectHost.map(ProjectSource.host)
            session.projects.show(preview, applications: session.applications, preferences: preferences)
        }
        view.configure(session, pinned: pinned)
        panel.expand(session.visible, calculating: session.calculating)
        if !session.visible {
            view.preview.clear()
            view.projectPreview.clear()
            view.list.show(results, tags: [:])
            return
        }
        let pins = Set(preferences.pins.map(\.id))
        var tags = [String: String]()
        for hit in results.rows where !session.scope.inProjects {
            if session.isQuick { tags[hit.id] = pins.contains(hit.id) ? L.text("pimTapController.pinned") : L.text("pimTapController.recentlyOpened") }
            else if case .command(let command) = hit.item.object { tags[hit.id] = command.source == nil ? L.text("pimTapController.run") : L.text("pimTapController.history") }
            else if results.added.contains(hit.id) { tags[hit.id] = L.text("pimTapController.new", hit.item.kind.displayName) }
            else if hit.item.object.projectHost != nil { tags[hit.id] = preferences.keyboardNavigation ? L.text("pimTapController.projectsTab") : L.text("pimTapController.projectsTabLabel") }
            else if hit.item.object.destination != nil { tags[hit.id] = hit.item.kind.displayName + "  ⇥" }
            else if hit.rank == 0 && !session.text.isEmpty && preferences.aliases[session.query.normalized] == hit.id { tags[hit.id] = L.text("aliasEditor.alias") }
        }
        view.list.show(results, tags: tags, restore: session.restoreOffset, reveal: reveal, inlineEditor: session.scope.combinesEditors)
        if !results.rows.isEmpty { session.restoreOffset = nil }
        let countTitle = session.inTerminal ? L.text("items.terminalCommand") : session.scope.inQuitApps ? L.text("pimTapController.runningApps") : session.scope.inProjects ? L.text("actions.recentProjects") : session.isQuick ? L.text("pimTapController.quickAccess") : L.text("pimTapController.searchResults")
        view.count.stringValue = countTitle + "  \(results.rows.count.formatted(.number.locale(L.locale)))"
        let empty = results.rows.isEmpty
        view.emptyBody.isHidden = !empty
        view.emptyTitle.isHidden = !empty
        view.emptyButton.isHidden = !empty || session.pending || (session.isQuick && session.indexing)
        view.favorite.isHidden = true
        view.blankPreview.isHidden = selected != nil || view.slim || session.scope.inProjects
        view.blankPreview.stringValue = empty ? L.text("pimTapController.selectAnItemToPreview") : L.text("pimTapController.useToSelectAnItem")
        if session.scope.inProjects || session.scope.inQuitApps || session.calculating {
            view.projectPreview.clear()
            view.preview.clear()
        } else if let item = selected {
            if item.object == .entry(.quitApps) {
                view.preview.clear()
                view.projectPreview.showRunningApps(session.runningPreview, keyboardNavigation: preferences.keyboardNavigation)
            } else if let app = item.object.projectHost {
                view.preview.clear()
                view.projectPreview.show(app, catalog: session.projects, keyboardNavigation: preferences.keyboardNavigation, canBind: canBind(item))
            } else {
                view.projectPreview.clear()
                view.preview.show(item, generation: results.generation, preferences: preferences, running: running(item) != nil,
                                  shortcutAllowed: canBind(item), browser: session.preferredBrowser)
            }
            view.favorite.isHidden = item.object.local == nil || !canSave(item)
            view.favorite.title = pins.contains(item.id) ? L.text("pimTapController.unpin") : L.text("pimTapController.pin")
            view.favorite.image = Style.icon(pins.contains(item.id) ? "star.fill" : "star", size: 12)
        } else { view.preview.clear(); view.projectPreview.clear() }
        updateStatus()
        let currentActions = actions
        if session.results.action >= currentActions.count && session.results.action != 0 { session.results.chooseAction(0) }
        view.showActions(currentActions, selected: session.results.action, option: optionHeld)
        view.needsLayout = true
        panel.contentView?.layoutSubtreeIfNeeded()
    }
}

extension Collection where Index == Int {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
