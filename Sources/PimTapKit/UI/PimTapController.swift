import AppKit
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable {
    case general = "通用", files = "文件", browsers = "书签与标签页", features = "功能", models, plugins = "插件", privacy = "排序与隐私", backup = "备份与诊断"
    case about = "关于"
    case recognition, translation, conversation, launcherShortcut, clips, bindings, itemShortcut
    case terminal = "终端", capture = "capture", websites = "websites"

    var displayName: String {
        switch self {
        case .general: L.text("pimTapController.general")
        case .launcherShortcut: L.text("appBindingEditor.globalShortcut")
        case .clips: L.text("clipController.clipboardSnippets")
        case .bindings: L.text("appBindingEditor.appAliasesShortcuts")
        case .itemShortcut: L.text("settings.itemShortcut")
        case .files: L.text("items.files")
        case .websites: L.text("website.title")
        case .browsers: L.text("pimTapController.bookmarksAndTabs")
        case .features: L.text("pimTapController.features")
        case .plugins: L.text("navigation.plugins")
        case .privacy: L.text("pimTapController.rankingAndPrivacy")
        case .backup: L.text("pimTapController.backupAndDiagnostics")
        case .about: L.text("about.title")
        case .terminal: L.text("featureSettings.terminal")
        case .models: L.text("language.models")
        case .recognition: LanguageCommand.scan.title
        case .translation: LanguageCommand.translate.title
        case .conversation: LanguageCommand.chat.title
        case .capture: L.text("capture.title")
        }
    }

    var languageFeature: Builtin? {
        switch self {
        case .recognition: .recognition
        case .translation: .translation
        case .conversation: .conversation
        default: nil
        }
    }
    static let tabs = allCases.filter { $0.tab == $0 }
    var parent: SettingsPage? {
        switch self {
        case .launcherShortcut: .general
        case .websites: .browsers
        case .recognition, .translation, .conversation, .terminal, .capture, .clips, .bindings: .features
        case .itemShortcut: .bindings
        default: nil
        }
    }
    var tab: SettingsPage { parent?.tab ?? self }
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
    var openApplication: (URL) async throws -> NSRunningApplication = PimTapController.launchApplication
    var notifyAfterDismiss: @MainActor (String) -> Void = { ActionReceipt.show($0) }
    var isPrivateSession: () -> Bool = { false }
    var runTerminal: (TerminalApp, String) async throws -> Void = { try await $0.run($1) }
    var openProject: (URL, URL) async throws -> Void = PimTapController.openInIDE
    var openWebPage: (URL, URL?) async throws -> Void = PimTapController.openURL
    var openFile: (URL, URL?) async throws -> Void = PimTapController.openURL
    var setDefaultApplication: (URL, UTType) async throws -> Void = { app, type in
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
    }
    var onAppMenuTracking: ((Bool) -> Void)?
    var onEnd: (() -> Void)?
    var openClips: (() -> Void)?
    var contextSettings: SettingsPage {
        if session.scope.website != nil || selected?.kind == .website { return .websites }
        if session.inTerminal { return .terminal }
        if session.calculating { return .features }
        if case .plugin = selected?.object { return .plugins }
        return .general
    }
    var showRanking: (() -> Void)?
    var takingScreenshot: () -> Bool = { false }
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
    private var invalidFileGeneration: UUID?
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
        view.preview.onInvalidFile = { [weak self] id in
            guard let self, selected?.id == id else { return }
            session.results.select(nil)
            session.results.numberSelectsOnly = true
            invalidFileGeneration = session.results.generation
            render()
        }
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
        view.preview.searchSite.handler = { [weak self] in self?.enterSelection() }
        view.preview.shortcut.handler = { [weak self] in self?.showSettings(.itemShortcut, item: self?.selected) }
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
        view.detail.handler = { [weak self] in
            guard let self, !field.isComposing else { return }
            let restoreCaret = field.editor == nil
            view.showDetails.toggle()
            panel.focus()
            if restoreCaret { field.editor?.setSelectedRange(NSRange(location: (field.stringValue as NSString).length, length: 0)) }
        }
        view.status.handler = { [weak self] in self?.statusAction() }
        view.emptyButton.handler = { [weak self] in self?.emptyAction() }
        view.webSearch.handler = { [weak self] in self?.searchWeb() }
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

    var allowsScreenshot: Bool {
        guard let openDialog else { return true }
        return openDialog is FileOpenDialog && CaptureWindows.activePanel(openDialog) != nil
    }

    func prepareForScreenshot(keepVisible: Bool = false) -> NSWindow? {
        if let dialog = openDialog as? FileOpenDialog { return CaptureWindows.activePanel(dialog) }
        guard hasSession, !suspended else { return nil }
        if pinned || keepVisible { return panel.isVisible ? panel : nil }
        dismiss(restore: true)
        return nil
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
        if session.scope.website != nil { field.editor?.undoManager?.removeAllActions() }
        panel.orderOut(nil)
        panel.makeFirstResponder(nil)
        field.stringValue = ""
        session.close()
        view.list.tabIcons?.clear()
        view.list.show(session.results)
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
        // System screenshot overlays can take key status without an outside click.
        // The outside-click monitor handles dismissal when the user actually clicks away.
    }

    func dismissOnBlur() {
        guard hasSession, panel.isVisible, !suspended, !executing, openDialog == nil, !pinned, !takingScreenshot(), !field.isComposing else { return }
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
        view.list.show(session.results)
    }

    func tryWebsite(_ site: WebsiteShortcut) {
        guard preferences.websites.contains(site) else { return }
        if !hasSession { show() }
        navigate {
            session.start()
            session.type(site.alias)
        }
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
        let previousSite = session.scope.website
        change()
        if previousSite != session.scope.website { field.editor?.undoManager?.removeAllActions() }
        field.stringValue = session.text
        // Navigation may update a hidden panel. Only explicit presentation should order it front.
        guard panel.isVisible else { return }
        panel.focus(selectAll: session.query.isPath)
        if !session.query.isPath { field.editor?.setSelectedRange(NSRange(location: (session.text as NSString).length, length: 0)) }
    }

    func goBack() { navigate { session.back() } }

    func refreshFromKeyboard() {
        if session.scope.website != nil { return }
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
        if sourceUpdated && (session.inTerminal || session.scope.website != nil) { return }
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
        if case .website(let site, _) = selected.object, !preferences.websites.contains(site) { return [] }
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
            view.list.show(results)
            return
        }
        let pins = Set(preferences.pins.map(\.id))
        // Resolve labels as rows enter the viewport. Capture values only, never the controller or full result set.
        let quick = session.isQuick, added = results.added, keyboard = preferences.keyboardNavigation
        let alias = session.text.isEmpty || preferences.bindings.isEmpty ? nil : preferences.aliases[session.query.normalized]
        let tag: (Hit) -> String? = { hit in
            if quick { return pins.contains(hit.id) ? L.text("pimTapController.pinned") : L.text("pimTapController.recentlyOpened") }
            if case .command(let command) = hit.item.object { return command.source == nil ? L.text("pimTapController.run") : L.text("pimTapController.history") }
            if added.contains(hit.id) { return L.text("pimTapController.new", hit.item.kind.displayName) }
            if hit.item.object.projectHost != nil { return keyboard ? L.text("pimTapController.projectsTab") : L.text("pimTapController.projectsTabLabel") }
            if hit.item.kind == .website { return Kind.website.displayName }
            if hit.item.object.destination != nil { return hit.item.kind.displayName + "  ⇥" }
            if hit.rank == 0 && alias == hit.id { return L.text("aliasEditor.alias") }
            return nil
        }
        view.list.show(results, tagForHit: session.scope.inProjects ? nil : tag, restore: session.restoreOffset,
                       reveal: reveal, inlineEditor: session.scope.combinesEditors)
        if !results.rows.isEmpty { session.restoreOffset = nil }
        let countTitle = session.inTerminal ? L.text("items.terminalCommand") : session.scope.inQuitApps ? L.text("pimTapController.runningApps") : session.isQuick ? L.text("pimTapController.quickAccess") : nil
        view.count.stringValue = countTitle.map { $0 + "  " + results.rows.count.formatted(.number.locale(L.locale)) }
            ?? L.text("searchSurface.results", results.rows.count)
        let empty = results.rows.isEmpty
        view.emptyBody.isHidden = !empty
        view.emptyTitle.isHidden = !empty
        view.emptyButton.isHidden = !empty || session.pending || (session.isQuick && session.indexing)
        view.favorite.isHidden = true
        view.webSearch.isHidden = !empty || session.pending || session.webSearch == nil
        view.blankPreview.isHidden = selected != nil || view.slim || session.scope.inProjects || !view.webSearch.isHidden
        view.blankPreview.stringValue = empty ? L.text("pimTapController.selectAnItemToPreview") : L.text("pimTapController.useToSelectAnItem")
        if !view.webSearch.isHidden, let search = session.webSearch {
            let browser = session.preferredBrowser?.title ?? L.text("preview.defaultBrowser")
            view.webTarget.stringValue = L.text("webSearch.target", search.address.host, browser)
            view.webTarget.toolTip = view.webTarget.stringValue
            view.webSearch.title = L.text("webSearch.button", search.engine.name)
            view.webSearch.toolTip = L.text("webSearch.hint", search.engine.name, search.address.host, browser)
            view.webSearch.setAccessibilityLabel(view.webSearch.toolTip)
        }
        if let site = session.scope.website {
            view.projectPreview.clear()
            view.preview.showSearch(site, session: session)
        } else if session.scope.inProjects || session.scope.inQuitApps || session.calculating {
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
                                  shortcutAllowed: canBind(item), browser: session.preferredBrowser, browsingPath: session.browsingPath)
            }
            view.favorite.isHidden = item.object.local == nil || !canSave(item)
            let pinnedItem = pins.contains(item.id)
            view.favorite.useTint = pinnedItem
            view.favorite.title = pinnedItem ? L.text("pimTapController.unpin") : L.text("pimTapController.pin")
            view.favorite.image = Style.icon(pinnedItem ? "star.fill" : "star", size: 12)
            view.favorite.setAccessibilityLabel(view.favorite.title)
        } else { view.preview.clear(); view.projectPreview.clear() }
        updateStatus()
        if selected != nil || invalidFileGeneration != results.generation { invalidFileGeneration = nil }
        if invalidFileGeneration != nil { view.help.stringValue = L.text("preview.fileUnavailable") }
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
