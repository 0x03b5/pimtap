import AppKit
import Darwin

@MainActor
public final class PimTapDelegate: NSObject, NSApplicationDelegate {
    private var status: NSStatusItem?
    private var menuRabbit: MenuRabbit?
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let store: PreferenceStore
    private let keys: HotKeys
    let launcher: PimTapController
    let settings: Settings
    private let bookmarks = Bookmarks(support: AppLocations.current.support)
    private let automation = BrowserAutomation()
    private lazy var learning = Learning(store)
    private var watchers = [DispatchSourceFileSystemObject]()
    private var scan: Task<[Item], Never>?
    private var scanTimer: Task<Void, Never>?
    private var requested = UUID()
    private var firstScan = true
    private var session: SearchSession { launcher.session }

    public override init() {
        let prefs = PreferenceStore()
        let hotKeys = HotKeys()
        store = prefs
        keys = hotKeys
        launcher = PimTapController(store: prefs)
        settings = Settings(store: prefs, keys: hotKeys)
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        connectSettings()
        connectLearning()
        connectBookmarks()
        connectTabs()
        keys.onPress = { [weak self] target in self?.trigger(target) }
        let presentSetup = settings.loginItem.shouldPresentSetup(configured: store.value.configured,
                                                                 event: NSAppleEventManager.shared().currentAppleEvent)
        _ = keys.replace(.launcher, with: store.value.shortcut)
        updateMenu()
        scanApps()
        observeApplications()
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(sleep), name: name, object: nil)
        }
        // A cold start stays in the menu bar. Only the first interactive launch offers setup.
        if presentSetup && !CommandLine.arguments.contains("--background") { settings.show(.keys, firstRun: true) }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if settings.isOpen { settings.focus() }
        else { launcher.show() }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        keys.stop()
        bookmarks.stop()
        automation.stop()
        scan?.cancel()
        scanTimer?.cancel()
        watchers.forEach { $0.cancel() }
        launcher.dismiss(restore: false)
        menuRabbit?.detach()
        if let status { NSStatusBar.system.removeStatusItem(status) }
    }

    @objc private func displayChanged() {
        menuRabbit?.reset()
        if launcher.hasSession {
            launcher.panel.position(mouseScreen: store.value.mouseScreen, expanded: session.visible)
        }
        if settings.isOpen { settings.panel.center() }
    }

    @objc private func appsChanged() {
        automation.applicationsChanged()
        launcher.render()
    }
    @objc private func sleep() {
        menuRabbit?.reset()
        launcher.dismiss(restore: false)
        automation.request([])
        if settings.isOpen { settings.close() }
    }

    private func makeMenu() {
        let main = NSMenu()
        let app = NSMenuItem()
        let applicationMenu = NSMenu(title: "PimTap")
        applicationMenu.addItem(MenuItem("退出 PimTap", key: "q") { NSApp.terminate(nil) })
        app.submenu = applicationMenu
        main.addItem(app)
        let edit = NSMenuItem()
        let submenu = NSMenu(title: "编辑")
        for (name, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"),
                                    ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")] {
            submenu.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        edit.submenu = submenu
        main.addItem(edit)
        NSApp.mainMenu = main
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let status, let image = Style.menuIcon() {
            menuRabbit = MenuRabbit(item: status, image: image)
        } else {
            // A bare SwiftPM executable has no app resource bundle.
            status?.button?.image = Style.icon("hare.fill", size: 17)
        }
        status?.button?.setAccessibilityLabel("PimTap")
    }

    func updateMenu() {
        let missingShortcut = store.value.shortcut != nil && keys.active(.launcher) == nil
        let key = keys.active(.launcher)?.display ?? (missingShortcut ? "唤起键不可用" : "仅用菜单栏")
        let title = version.map { "PimTap " + $0 } ?? "PimTap"
        status?.button?.toolTip = title + " · " + key
        let menu = NSMenu(title: "PimTap")
        menu.addItem(.sectionHeader(title: title))
        menu.addItem(MenuItem("显示启动器      " + key, icon: "magnifyingglass") { [weak self] in
            guard let self else { return }
            if settings.isOpen { settings.focus() }
            else if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil) }
            else { launcher.show() }
        })
        menu.addItem(MenuItem("快速上手…      ⌘/", icon: "questionmark.circle") { [weak self] in
            guard let self else { return }
            if settings.isOpen { settings.focus(); return }
            if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
            launcher.show()
            launcher.showGuide()
        })
        if missingShortcut {
            menu.addItem(MenuItem("唤起键已被占用或不可用，重新设置…", icon: "exclamationmark.triangle") { [weak self] in
                self?.openSettings(.keys)
            })
        }
        menu.addItem(.separator())
        for (page, icon) in [(SettingsPage.general, "slider.horizontal.3"), (.keys, "keyboard"), (.files, "folder"),
                             (.browsers, "globe"), (.privacy, "hand.raised"), (.backup, "icloud")] {
            let name = page == .general ? "搜索设置…" : page.rawValue + "…"
            menu.addItem(MenuItem(name, icon: icon) { [weak self] in self?.openSettings(page) })
        }
        menu.addItem(.separator())
        menu.addItem(MenuItem("刷新应用与书签", icon: "arrow.clockwise") { [weak self] in self?.refresh() })
        menu.addItem(MenuItem("退出 PimTap", key: "q", icon: "power") { NSApp.terminate(nil) })
        status?.menu = menu
    }

    private func openSettings(_ page: SettingsPage) {
        if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
        if launcher.hasSession && !settings.isOpen { launcher.showSettings(page) }
        else { settings.show(page) }
    }

    private func connectSettings() {
        launcher.settings = { [weak self] page, object in self?.settings.show(page, object: object) }
        launcher.refreshSources = { [weak self] in self?.refresh() }
        launcher.refreshApplicationIndex = { [weak self] in self?.scanApps() }
        settings.onClose = { [weak self] trial in
            guard let self else { return }
            session.browserApps = WebBrowsers.installed()
            if trial { launcher.show() }
            else { launcher.resume() }
            updateMenu()
        }
        settings.onRefresh = { [weak self] in self?.observeApplications(); self?.scanApps() }
        settings.didChangeSource = { [weak self] in self?.sourcesChanged() }
        settings.didChangeShortcuts = { [weak self] in self?.updateMenu() }
        settings.resolve = { [weak self] saved in self?.resolve(saved) }
        settings.applicationIndex = { [weak self] in
            guard let self, !session.indexing, scan == nil else { return nil }
            return session.applications
        }
        store.onError = { [weak self] message in
            if self?.settings.isOpen == true { self?.settings.message(message, error: true) }
            else { self?.launcher.view.notice(message) }
        }
    }

    private func resolve(_ saved: SavedTarget) -> Item? {
        if let disk = saved.disk {
            if disk.kind == .app { return session.applications.first { $0.id == saved.id } }
            if store.value.filePolicy.allowed(disk.url, folder: disk.kind == .folder) { return Item(disk) }
            return nil
        }
        return session.bookmarks.first { $0.id == saved.id }
    }

    private func trigger(_ target: HotTarget) {
        if settings.isOpen {
            if settings.recording, let key = keys.active(target) { settings.select(key) }
            else { settings.focus() }
            return
        }
        guard launcher.openDialog == nil, !launcher.field.isComposing else { return }
        switch target {
        case .launcher: launcher.toggle()
        case .item(let id):
            guard let binding = store.value.bindings.first(where: { $0.target.id == id }),
                  let item = resolve(binding.target), canDirect(item) else {
                _ = keys.replace(target, with: nil)
                openSettings(.keys)
                settings.message("目标不可用，该快捷键已暂停。", error: true)
                return
            }
            launcher.execute(item, action: .open, direct: true)
        }
    }

    private func canDirect(_ item: Item) -> Bool {
        if case .bookmark(let mark) = item.object { return store.value.bookmarks[mark.browser] == .direct && !mark.address.needsConfirmation }
        return item.object.local?.isSafeToOpen == true
    }

    func reconcileKeys() {
        var wanted = Set<HotTarget>([.launcher])
        for binding in store.value.bindings {
            let target = HotTarget.item(binding.target.id)
            guard let key = binding.shortcut, let item = resolve(binding.target), canDirect(item) else { continue }
            wanted.insert(target)
            if keys.active(target) == nil { _ = keys.replace(target, with: key) }
        }
        for target in keys.targets.subtracting(wanted) { _ = keys.replace(target, with: nil) }
    }

    func refresh() {
        scanApps()
        sourcesChanged()
        guard launcher.hasSession, !launcher.suspended else { return }
        requestBrowserData(session.tabScope, force: true)
    }

    func sourcesChanged() {
        learning.removeDisabledTabs()
        bookmarks.update(store.value)
        automation.configure(store.value)
        if launcher.suspended || !launcher.hasSession { automation.request([]) }
        reconcileKeys()
    }

    private func requestBrowserData(_ scope: Scope?, force: Bool = false) {
        guard let scope, launcher.hasSession, !session.isQuick, !session.calculating, !scope.inProjects else {
            automation.request([])
            return
        }
        let tabs = Browser.allCases.filter { browser in
            store.value.tabs[browser, default: .off].allows(scope, browser, category: .tabs)
        }
        let fallback = Browser.allCases.filter { browser in
            store.value.bookmarks[browser, default: .off].allows(scope, browser, category: .bookmarks) &&
            bookmarks.needsAutomation(browser)
        }
        automation.request(Set(tabs), bookmarks: Set(fallback), force: force)
    }

    private func connectTabs() {
        settings.checkTabAccess = { [weak self] browser in self?.automation.checkAccess(browser) }
        automation.accessIssue = { [weak self] message in self?.launcher.view.notice(message) }
        automation.didChange = { [weak self] pages, marks in
            guard let self else { return }
            session.updateTabs(pages, liveBookmarks: marks, pending: automation.isRefreshing, partial: automation.partial,
                               refresh: launcher.hasSession && !launcher.suspended)
        }
        automation.statusChanged = { [weak self] in
            guard let self, settings.isOpen, settings.page == .browsers else { return }
            settings.render(keepScroll: true)
        }
        session.demandTabs = { [weak self] scope in
            guard let self else { return false }
            requestBrowserData(scope)
            return automation.isRefreshing
        }
        launcher.verifyTab = { [weak self] tab in await self?.automation.perform(tab, activate: false) ?? false }
        launcher.activateTab = { [weak self] tab in await self?.automation.perform(tab, activate: true) ?? false }
        automation.configure(store.value)
    }

    private func bookmarkSummary(_ browser: Browser) -> String {
        guard store.value.bookmarks[browser, default: .off] != .off else { return "" }
        if bookmarks.loading { return "正在读取书签文件…" }
        let sources = bookmarks.sources.filter { $0.browser == browser }
        let automatic = store.value.discoversBookmarks(browser)
        if sources.isEmpty && !automatic { return "尚未选择书签文件。" }
        let count = bookmarks.items.reduce(0) { sum, item in
            if case .bookmark(let mark) = item.object, mark.browser == browser { return sum + 1 }
            return sum
        }
        let unavailable = sources.filter { bookmarks.failures.contains($0.id) }.count
        if bookmarks.restricted.contains(browser) {
            if automatic { return "本机书签 \(count) 条。" + automation.bookmarkSummary(browser) }
            return "本机书签 \(count) 条。系统限制了已选文件的访问，请重新选择文件或检查完全磁盘访问权限。"
        }
        if bookmarks.needsAutomation(browser) {
            let local = count > 0 ? "本机 \(count) 条书签，部分文件不可用。" : ""
            return local + automation.bookmarkSummary(browser)
        }
        let accounts = sources.contains { $0.location.lastPathComponent == "AccountBookmarks" && !bookmarks.failures.contains($0.id) }
        let summary = (automatic ? "自动加载 " : "已加载 ") + "\(count) 条书签" + (accounts ? "（含账号文件）" : "")
        return summary + (unavailable > 0 ? " · \(unavailable) 个文件不可用，请检查格式或访问权限。" : "")
    }

    private func connectBookmarks() {
        launcher.validateBookmark = { [weak self] item in
            guard let self else { return false }
            if case .bookmark(let mark) = item.object, mark.automationPath != nil { return await automation.validate(mark) }
            return await bookmarks.validate(item)
        }
        bookmarks.onRemoved = { [weak self] ids in self?.learning.removeObjects(Array(ids)) }
        bookmarks.onChange = { [weak self] in
            guard let self else { return }
            if store.value.bindings.contains(where: { $0.target.source != nil }) {
                let live = Set(bookmarks.items.map(\.id))
                let verified = bookmarks.verifiedSources
                let removed = store.value.bindings.compactMap { binding -> String? in
                    guard let source = binding.target.source, verified.contains(source), !live.contains(binding.target.id) else { return nil }
                    return binding.target.id
                }
                if !removed.isEmpty {
                    store.update { $0.bindings.removeAll { removed.contains($0.target.id) } }
                    learning.removeObjects(removed)
                }
            }
            session.bookmarks = bookmarks.items
            reconcileKeys()
            if !session.isQuick && !session.scope.inProjects && !session.calculating { launcher.refreshResults(sourceUpdated: true) }
            if settings.isOpen && settings.page == .browsers { settings.render(keepScroll: true) }
        }
        settings.needsBookmarkAccess = { [weak self] browser in
            self?.bookmarks.restricted.contains(browser) == true
        }
        settings.browserSummary = { [weak self] browser in
            guard let self else { return "" }
            let marks = bookmarkSummary(browser), tabs = automation.summary(browser)
            return [marks, tabs == marks ? "" : tabs].filter { !$0.isEmpty }.joined(separator: "　")
        }
        bookmarks.update(store.value)
    }

    private func scanApps() {
        scan?.cancel()
        let token = UUID()
        requested = token
        let policy = store.value.applicationPolicy
        let bundleID = Bundle.main.bundleIdentifier
        let job = Task.detached(priority: .userInitiated) {
            AppCatalog.load(policy: policy.verified(), excluding: bundleID)
        }
        scan = job
        Task { [weak self] in
            let apps = await job.value
            guard let self, requested == token, !job.isCancelled else { return }
            scan = nil
            session.applications = apps
            session.indexing = false
            settings.backup.schedule()
            session.browserApps = WebBrowsers.installed()
            reconcileKeys()
            if launcher.hasSession && !launcher.suspended {
                if session.results.rows.isEmpty && firstScan { session.search() }
                else if !session.calculating { launcher.refreshResults(sourceUpdated: true) }
            }
            firstScan = false
        }
    }

    private func observeApplications() {
        watchers.forEach { $0.cancel() }
        watchers = []
        for root in store.value.applicationPolicy.verified().roots {
            let fd = open(root.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
            guard fd >= 0 else { continue }
            let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            watcher.setCancelHandler { close(fd) }
            watcher.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scanTimer?.cancel()
                    self?.scanTimer = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(480))
                        if !Task.isCancelled { self?.scanApps() }
                    }
                }
            }
            watchers.append(watcher)
            watcher.resume()
        }
    }
}

extension PimTapDelegate {
    private func connectLearning() {
        launcher.onEnd = { [weak self] in self?.learning.privateSession = false }
        session.ranking = { [weak self] query in
            guard let self, !session.fromPath else { return nil }
            return learning.ranking(query)
        }
        launcher.onOpen = { [weak self] item, query in
            self?.learning.recordOpen(item, query: query)
        }
        settings.onClearLearning = { [weak self] in self?.learning.clear() }
        settings.onUndo = { [weak self] in self?.learning.undo() }
        settings.learningCount = { [weak self] in self?.learning.count ?? 0 }
        launcher.showRanking = { [weak self] in self?.showRanking() }
    }

    private func showRanking() {
        let menu = NSMenu()
        if let index = session.results.selectedIndex {
            let hit = session.results.rows[index]
            let labels = ["精确别名", "完整名称", "名称、拼音或首字母开头", "标题词首", "名称或拼音包含", "路径、网址或其他信息"]
            let reason = if session.scope.isSingleLevel { "本层按名称排列" }
                else if session.address != nil { hit.item.kind == .address ? "可用浏览器" : "网址完全匹配" }
                else if session.query.isPath { "指定路径" }
                else if session.query.fullText { "Spotlight 全文匹配" }
                else { labels[safe: hit.rank] ?? "来源顺序" }
            menu.addItem(withTitle: reason + " · " + session.mode.rawValue, action: nil, keyEquivalent: "")
            let query = session.query
            if query.groupsBySource && session.address == nil {
                menu.addItem(withTitle: "次数相同 · 已开标签 → 书签 → 应用 → 目录 → 文件", action: nil, keyEquivalent: "")
            }
            if let count = session.ranking?(query)?.counts(in: [hit])[hit.id] {
                let verb = hit.item.kind == .tab ? "切换" : "打开"
                menu.addItem(withTitle: "累计\(verb) \(count) 次", action: nil, keyEquivalent: "")
                menu.addItem(MenuItem("清除此项的累计次数") { [weak self] in
                    self?.learning.removeObjects([hit.id])
                    self?.session.refresh()
                })
            }
        }
        menu.addItem(.separator())
        menu.addItem(MenuItem("本次暂停学习", checked: learning.privateSession) { [weak self] in
            self?.learning.privateSession.toggle()
            self?.session.refresh()
        })
        if learning.canUndo {
            menu.addItem(MenuItem("撤销上次学习") { [weak self] in self?.learning.undo(); self?.session.refresh() })
        }
        menu.addItem(MenuItem("排序与隐私…") { [weak self] in self?.launcher.showSettings(.privacy) })
        let button = launcher.view.status
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }
}
