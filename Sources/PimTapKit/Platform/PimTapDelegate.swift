import AppKit
import Darwin

@MainActor
public final class PimTapDelegate: NSObject, NSApplicationDelegate {
    private var returnToLanguageSettings = false
    private var languagePanel: LanguagePanel?
    private var captureResults = Set<LanguagePanel>()
    private var selectionRead: Task<Void, Never>?
    private var languageCleanup: Task<Void, Never>?
    private var languageDraft: LanguageDraft?
    private let capture = CaptureController()
    private let utilities = PowerController()
    private var status: NSStatusItem?
    private var installReminder: Dialog?
    private var menuRabbit: MenuRabbit?
    private let version = AppUpdates.displayVersion(Bundle.main.infoDictionary ?? [:])
    private let store: PreferenceStore
    private let keys: HotKeys
    let launcher: PimTapController
    private var clipMonitor: ClipMonitor?
    private var clips: ClipController?
    private var managingClips = false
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
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let diagnostics = DiagnosticLog(directory: library.appendingPathComponent("Logs/" + AppLocations.current.name, isDirectory: true))
        diagnostics.record(.started)
        let prefs = PreferenceStore(diagnostics: diagnostics)
        let hotKeys = HotKeys()
        hotKeys.diagnostics = diagnostics
        store = prefs
        keys = hotKeys
        launcher = PimTapController(store: prefs)
        settings = Settings(store: prefs, keys: hotKeys)
        super.init()
        automation.diagnostics = diagnostics
        capture.languageActions = { [weak self] in
            guard let self else { return [] }
            return CaptureAction.textActions(in: store.value)
        }
        capture.recognize = { [weak self] image, translate in
            self?.presentLanguage(translate ? .translate : .scan, image: image)
        }
        settings.launchLanguage = { [weak self] in self?.openLanguage($0) }
        settings.manageServices = { [weak self] section, profile in self?.presentLanguage(nil, section: section, profile: profile) }
        capture.directory = { [weak self] in self?.store.value.captureDirectory }
        capture.screenshotCopied = { [weak self] png in self?.clipMonitor?.recordScreenshot(png) }
        capture.sourceReleased = { [weak self] panel in
            guard let self, panel === launcher.panel, !panel.isKeyWindow else { return }
            launcher.dismissOnBlur()
        }
        launcher.takingScreenshot = { [weak self] in
            guard let self else { return false }
            return capture.sourcePanel === launcher.panel
        }
        settings.takingScreenshot = { [weak self] in
            guard let self else { return false }
            return capture.sourcePanel === settings.panel
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        makeMenu()
        let background = CommandLine.arguments.contains("--background") || LoginItem.isLoginEvent(event)
        let presentSetup = !background && settings.loginItem.shouldPresentSetup(configured: store.value.configured, event: event)
        let bundle = Bundle.main
        guard InstallLocation.needsReminder(bundle: bundle.bundleURL, identifier: bundle.bundleIdentifier,
                                            background: background) else {
            start(presentSetup: presentSetup)
            return
        }
        // Resolve the user's choice before starting the updater, hotkeys or first-run setup.
        let translocated = InstallLocation.isTranslocated(bundle.bundleURL)
        let dialog = InstallLocation.reminder(translocated: translocated)
        installReminder = dialog
        let menu = NSMenu()
        menu.addItem(MenuItem(dialog.title, icon: "folder") { [weak self] in self?.focusReminder() })
        menu.addItem(MenuItem(L.text("pimTapDelegate.quitPimtap"), key: "q", icon: "power") { NSApp.terminate(nil) })
        status?.menu = menu
        dialog.completion = { [weak self] reveal in
            guard let self else { return }
            installReminder = nil
            if reveal {
                if translocated {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([bundle.bundleURL])
                }
                NSApp.terminate(nil)
            } else {
                start(presentSetup: presentSetup)
            }
        }
        dialog.center()
        focusReminder()
        dialog.makeFirstResponder(dialog.cancel)
    }

    private func focusReminder() {
        NSApp.activate(ignoringOtherApps: true)
        installReminder?.makeKeyAndOrderFront(nil)
    }

    private func start(presentSetup: Bool) {
        L.publishFinderLanguage()
        utilities.launcher = launcher
        utilities.changed = { [weak self] in self?.updateMenu() }
        launcher.runUtility = { [weak self] command in
            if case .language(let action) = command { self?.openLanguage(action) }
            else if command == .capture { self?.beginCapture(fromLauncher: true) }
            else { self?.utilities.run(command) }
        }
        utilities.observe()
        connectSettings()
        settings.updates.onChange = { [weak self] in
            guard let self else { return }
            settings.refreshUpdateButton()
            updateMenu()
        }
        // Sparkle uses ordinary windows. Keep the floating preferences panel behind them.
        settings.updates.onCheckStarted = { [weak self] in self?.settings.panel.level = .normal }
        settings.updates.onCheckFinished = { [weak self] in self?.settings.panel.level = .floating }
        settings.updates.start()
        connectLearning()
        launcher.openClips = { [weak self] in
            guard let self else { return }
            toggleClips(initial: session.query.clipFeature == .snippets ? .snippets : .all)
        }
        if store.value.pluginAutoImport == true {
            do { try store.plugins.watchInbox(true) }
            catch { settings.pluginStatus = .failure(id: nil, reason: L.text("pimTapDelegate.canTEnableAutoImport")) }
        }
        settings.openClips = { [weak self] feature in
            guard let self, store.value.enabled(feature) else { return }
            settings.panel.orderOut(nil)
            managingClips = true
            let controller = clipController()
            controller.show(allowPaste: false, initial: feature == .clipboard ? .history : .snippets)
            if feature == .clipboard { controller.configure() }
        }
        settings.didChangeFeature = { [weak self] feature in
            guard let self else { return }
            registerLanguageKeys()
            if [.recognition, .translation, .conversation].contains(feature) { updateMenu() }
            if feature == .capture {
                if !store.value.enabled(.capture) { capture.clear() }
                keys.applyCaptureShortcut(store.value)
                updateMenu()
                return
            }
            guard feature == .clipboard || feature == .snippets else { return }
            clipMonitor?.stop()
            clips = nil
            clipMonitor = nil
            startRecording()
            registerClipKey()
            updateMenu()
        }
        startRecording()
        connectBookmarks()
        connectTabs()
        keys.onPress = { [weak self] target in self?.trigger(target) }
        _ = keys.replace(.launcher, with: store.value.shortcut)
        registerClipKey()
        keys.applyCaptureShortcut(store.value)
        registerLanguageKeys()
        if AppLocations.current.development && CommandLine.arguments.contains("--selection-status") {
            let active = keys.active(.language(.selection)) != nil
            let status = "Selection shortcut=\(active) accessibility=\(AXIsProcessTrusted()) postEvents=\(CGPreflightPostEventAccess())\n"
            FileHandle.standardOutput.write(Data(status.utf8))
        }
        languageCleanup = Task { [weak self] in
            while !Task.isCancelled {
                if let self, !self.store.readOnly, self.store.services.retention > 0,
                   let archive = await self.store.dialogues.forMaintenance(), !Task.isCancelled,
                   !self.store.readOnly, self.store.services.retention > 0 {
                    _ = try? archive.load(days: self.store.services.retention)
                }
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            }
        }
        updateMenu()
        scanApps()
        observeApplications()
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(sleep), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(cancelSelection),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        // A cold start stays in the menu bar. Only the first interactive launch offers setup.
        if presentSetup { settings.show(.launcherShortcut, firstRun: true) }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if installReminder != nil { focusReminder() }
        else if let languagePanel { languagePanel.focus() }
        else if capture.active { capture.focusDialog() }
        else if let panel = launcher.openDialog { panel.makeKeyAndOrderFront(nil) }
        else if let clips, clips.panel.isVisible { (clips.dialog ?? clips.panel).makeKeyAndOrderFront(nil) }
        else if settings.isOpen { settings.focus() }
        else { launcher.show() }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        clips?.cancelPendingPaste()
        clipMonitor?.stop()
        try? store.plugins.watchInbox(false)
        if let clips, clips.panel.isVisible { clips.close(resume: false) }
        capture.clear()
        selectionRead?.cancel()
        languageCleanup?.cancel()
        closeCaptureResults()
        languagePanel?.finished = nil
        languagePanel?.terminate()
        utilities.shutdown()
        keys.stop()
        bookmarks.stop()
        automation.stop()
        scan?.cancel()
        scanTimer?.cancel()
        watchers.forEach { $0.cancel() }
        launcher.dismiss(restore: false)
        menuRabbit?.detach()
        if let status { NSStatusBar.system.removeStatusItem(status) }
        store.diagnostics.record(.terminated)
        store.diagnostics.flush()
    }

    @objc private func displayChanged() {
        capture.clear()
        menuRabbit?.reset()
        if launcher.hasSession {
            launcher.panel.position(mouseScreen: store.value.mouseScreen, expanded: session.visible)
        }
        if let clips, clips.panel.isVisible { clips.position() }
        if settings.isOpen { settings.panel.center() }
    }

    @objc private func appsChanged() {
        automation.applicationsChanged()
        session.runningAppsChanged()
    }
    @objc private func wake() { startRecording() }

    @objc private func cancelSelection() { selectionRead?.cancel() }

    @objc private func sleep() {
        selectionRead?.cancel()
        returnToLanguageSettings = false
        languageDraft = nil
        closeCaptureResults()
        languagePanel?.finished = nil
        languagePanel?.terminate()
        languagePanel = nil
        capture.clear()
        clips?.cancelPendingPaste()
        clipMonitor?.stop()
        if let clips, clips.panel.isVisible { clips.close(resume: false) }
        menuRabbit?.reset()
        launcher.dismiss(restore: false)
        automation.request([])
        if settings.isOpen { settings.close() }
    }

    private func makeMenu() {
        let main = NSMenu()
        let app = NSMenuItem()
        let applicationMenu = NSMenu(title: "PimTap")
        applicationMenu.addItem(MenuItem(L.text("pimTapDelegate.quitPimtap"), key: "q") { NSApp.terminate(nil) })
        app.submenu = applicationMenu
        main.addItem(app)
        let edit = NSMenuItem()
        let submenu = NSMenu(title: L.text("pimTapDelegate.edit"))
        for (name, action, key) in [(L.text("pimTapDelegate.cut"), #selector(NSText.cut(_:)), "x"), (L.text("pimTapDelegate.copy"), #selector(NSText.copy(_:)), "c"),
                                    (L.text("pimTapDelegate.paste"), #selector(NSText.paste(_:)), "v"), (L.text("pimTapDelegate.selectAll"), #selector(NSText.selectAll(_:)), "a")] {
            submenu.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        edit.submenu = submenu
        main.addItem(edit)
        NSApp.mainMenu = main
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let status { menuRabbit = MenuRabbit(item: status, image: Style.menuIcon()) }
        let trackScreenshotMenu: (Bool) -> Void = { [weak self] open in
            self?.keys.trackStatusMenu(open)
            if !open { self?.capture.menuDidClose() }
        }
        menuRabbit?.onTracking = trackScreenshotMenu
        launcher.onAppMenuTracking = trackScreenshotMenu
        status?.button?.setAccessibilityLabel(AppLocations.current.name)
    }

    func updateMenu() {
        let missingShortcut = store.value.shortcut != nil && keys.active(.launcher) == nil
        let key = keys.active(.launcher)?.display ?? (missingShortcut ? L.text("pimTapDelegate.launcherShortcutUnavailable") : L.text("pimTapDelegate.menuBarOnly"))
        let name = AppLocations.current.name
        let title = version.map { name + " " + $0 } ?? name
        menuRabbit?.hint = title + " · " + key
        let clipKey = keys.active(.clipboard)?.display ?? (store.value.clips.shortcut == nil ? "" : L.text("pimTapDelegate.shortcutInactive"))
        let recording = L.text(store.value.clips.filtersCopies ? "pimTapDelegate.recording" : "pimTapDelegate.unfiltered")
        let clipState = store.value.clips.recording ? (clipMonitor?.needsPermission == true ? L.text("pimTapDelegate.needsAccess") : recording) : ""
        status?.menu = Self.buildStatusMenu(
            title: title, launcherHint: key, missingShortcut: missingShortcut,
            preferences: store.value, clipHint: clipKey, clipState: clipState,
            utilities: utilities, updateTitle: settings.updates.menuCheckTitle,
            captureHint: keys.active(.capture)?.display ?? "shot", capture: { [weak self] in self?.beginCapture() },
            languageHint: { [weak self] in self?.keys.active(.language($0))?.display },
            language: { [weak self] command in self?.openLanguage(command) },
            showLauncher: { [weak self] in
                guard let self else { return }
                if settings.isOpen { settings.focus() }
                else if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil) }
                else if releaseClips() { launcher.show() }
            },
            toggleClips: { [weak self] in self?.toggleClips() },
            quickStart: { [weak self] in
                guard let self else { return }
                if settings.isOpen { settings.focus(); return }
                if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
                guard releaseClips() else { return }
                launcher.show()
                launcher.showGuide()
            },
            runUtility: { [weak self] command in
                guard let self else { return }
                if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
                if settings.isOpen { settings.focus(); return }
                guard releaseClips(), launcher.pluginProcess == nil else { return }
                utilities.run(command)
            },
            openSettings: { [weak self] page in self?.openSettings(page) },
            refresh: { [weak self] in self?.refresh() },
            checkUpdates: { [weak self] in
                guard let self, releaseClips() else { return }
                if let dialog = settings.presentedDialog ?? launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
                settings.updates.check()
            },
            restart: { AppRestart.run() }, quit: { NSApp.terminate(nil) }
        )
    }

    static func buildStatusMenu(
        title: String, launcherHint: String, missingShortcut: Bool,
        preferences: Preferences, clipHint: String, clipState: String,
        utilities: PowerController, updateTitle: String,
        captureHint: String = "shot", capture: @escaping () -> Void = {},
        languageHint: (LanguageCommand) -> String? = { _ in nil }, language: @escaping (LanguageCommand) -> Void = { _ in },
        showLauncher: @escaping () -> Void = {}, toggleClips: @escaping () -> Void = {},
        quickStart: @escaping () -> Void = {}, runUtility: @escaping (PowerCommand) -> Void = { _ in },
        openSettings: @escaping (SettingsPage) -> Void = { _ in }, refresh: @escaping () -> Void = {},
        checkUpdates: @escaping () -> Void = {}, restart: @escaping () -> Void = {}, quit: @escaping () -> Void = {}
    ) -> NSMenu {
        let menu = NSMenu(title: "PimTap")
        menu.addItem(.sectionHeader(title: title))
        utilities.addActiveItems(to: menu)
        menu.addItem(MenuItem(L.text("pimTapDelegate.showLauncher"), icon: "magnifyingglass", hint: launcherHint, action: showLauncher))
        if missingShortcut {
            menu.addItem(MenuItem(L.text("pimTapDelegate.launcherShortcutUnavailableSetAnother"), icon: "exclamationmark.triangle") {
                openSettings(.launcherShortcut)
            })
        }
        if preferences.enabled(.capture) {
            menu.addItem(MenuItem(L.text("capture.title"), icon: "camera.viewfinder", hint: captureHint, action: capture))
        }
        if preferences.hasClips {
            menu.addItem(MenuItem(preferences.clipTitle + clipState, icon: "doc.on.clipboard", hint: clipHint, action: toggleClips))
        }
        utilities.addCommands(to: menu, perform: runUtility)

        let commands = LanguageCommand.allCases.filter { $0.allowed(preferences) }
        if !commands.isEmpty {
            menu.addItem(.separator())
            for command in commands {
                menu.addItem(MenuItem(command.actionTitle, icon: command.symbol, hint: languageHint(command) ?? command.keyword) {
                    language(command)
                })
            }
        }

        menu.addItem(.separator())
        menu.addItem(MenuItem(L.text("pimTapDelegate.settings"), key: ",", icon: SettingsPage.general.symbol) { openSettings(.general) })
        menu.addItem(MenuItem(L.text("pimTapDelegate.quickStart"), icon: "questionmark.circle", hint: "⌘/", action: quickStart))
        menu.addItem(MenuItem(L.text("pimTapDelegate.refreshAppsAndBookmarks"), icon: "arrow.clockwise", action: refresh))
        menu.addItem(MenuItem(updateTitle, icon: "arrow.down.circle", action: checkUpdates))
        menu.addItem(.separator())
        menu.addItem(MenuItem(L.text("pimTapDelegate.restart"), icon: "arrow.clockwise.circle", action: restart))
        menu.addItem(MenuItem(L.text("pimTapDelegate.quitPimtap"), key: "q", icon: "power", action: quit))
        return menu
    }

    private func clipController() -> ClipController {
        if let clips { return clips }
        let monitor = clipMonitor ?? ClipMonitor(store: store, board: .general)
        if clipMonitor == nil { monitor.start(); clipMonitor = monitor }
        let controller = ClipController(store: store, monitor: monitor)
        controller.onChange = { [weak self] in self?.updateMenu() }
        controller.onClose = { [weak self, weak controller] resume in
            guard let self else { return }
            let fromSettings = managingClips
            managingClips = false
            // Keep the controller alive through the final focus and pasteboard checks.
            Task { @MainActor [weak self, weak controller] in
                await controller?.pendingPaste?.value
                guard let self, let clips, clips === controller, !clips.panel.isVisible, clips.pendingPaste == nil else { return }
                clips.library.unloadSnippets()
                self.clips = nil
                if !store.value.clips.recording && clips.library.history.isEmpty {
                    clipMonitor?.stop()
                    clipMonitor = nil
                }
            }
            if let languagePanel {
                if resume { languagePanel.focus() }
                return
            }
            if let plugin = launcher.pluginProcess {
                if resume { plugin.focus() }
                return
            }
            if fromSettings && resume { settings.show(.clips) }
            else if launcher.suspended {
                if resume { launcher.resume() } else { launcher.dismiss(restore: false) }
            }
        }
        clips = controller
        return controller
    }

    private func startRecording() {
        guard store.value.enabled(.clipboard) else { return }
        if clipMonitor == nil && (store.value.clips.recording || ClipLibrary.hasHistory(in: store.directory)) {
            clipMonitor = ClipMonitor(store: store, board: .general)
        }
        clipMonitor?.start()
    }

    private func registerClipKey() {
        guard store.value.hasClips else { _ = keys.replace(.clipboard, with: nil); return }
        // Never take over a pre-existing object binding on upgrade.
        guard let key = store.value.clips.shortcut, !store.value.bindings.contains(where: { $0.shortcut == key }) else { return }
        _ = keys.replace(.clipboard, with: key)
    }

    private func releaseClips() -> Bool {
        if let languagePanel { languagePanel.focus(); return false }
        if capture.active { capture.focusDialog(); return false }
        // A different command can arrive after the panel closes but before ⌘V.
        clips?.cancelPendingPaste()
        guard let clips, clips.panel.isVisible else { return true }
        if let dialog = clips.dialog ?? clips.panel.attachedSheet { dialog.makeKeyAndOrderFront(nil); return false }
        guard !clips.view.input.isComposing else { return false }
        clips.close(resume: false)
        return true
    }

    private func toggleClips(initial: ClipScope = .all) {
        if capture.active { capture.focusDialog(); return }
        guard store.value.hasClips else { return }
        if let clips, clips.panel.isVisible {
            if let dialog = clips.dialog ?? clips.panel.attachedSheet { dialog.makeKeyAndOrderFront(nil); return }
            if !clips.view.input.isComposing { clips.close(resume: true) }
            return
        }
        if let languagePanel {
            guard let destination = languagePanel.chatDestination() else { languagePanel.focus(); return }
            clipController().show(destination: destination, initial: initial)
            return
        }
        if let plugin = launcher.pluginProcess {
            guard plugin.command.id == "org.pimtap.chat" else { plugin.focus(); return }
            let destination: ClipController.Destination = plugin.command.version >= 3 ? .chat { [weak plugin] clip in
                plugin?.pasteFromHistory(clip) == true
            } : .copyOnly
            clipController().show(destination: destination, initial: initial)
            return
        }
        if settings.isOpen { settings.focus(); return }
        if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
        guard !launcher.executing, !launcher.field.isComposing else { return }
        let clips = clipController()
        guard !clips.view.input.isComposing else { return }
        if launcher.hasSession { launcher.suspendPanel() }
        clips.show(allowPaste: true, initial: initial)
    }

    private func openSettings(_ page: SettingsPage) {
        if let plugin = launcher.pluginProcess { plugin.focus(); return }
        guard releaseClips() else { return }
        if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
        if launcher.hasSession && !settings.isOpen { launcher.showSettings(page) }
        else { settings.show(page) }
    }

    private func connectSettings() {
        launcher.settings = { [weak self] page, object in
            guard let self else { return }
            if page == .browsers, case .browser(let browser) = session.scope {
                settings.show(page, object: object, browser: browser)
            } else { settings.show(page, object: object) }
        }
        launcher.refreshSources = { [weak self] in self?.refresh() }
        launcher.refreshApplicationIndex = { [weak self] in self?.scanApps() }
        settings.onClose = { [weak self] trial in
            guard let self else { return }
            session.browserApps = WebBrowsers.installed()
            if trial { launcher.show() }
            else { launcher.resume() }
            updateMenu()
        }
        settings.tryWebsite = { [weak self] site in
            guard let self else { return }
            settings.close()
            launcher.tryWebsite(site)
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

    private func registerLanguageKeys() {
        for command in LanguageCommand.allCases {
            let key = command.allowed(store.value) ? command.shortcut(in: store.value) : nil
            let taken = key != nil && store.value.bindings.contains { $0.shortcut == key }
            _ = keys.replace(.language(command), with: taken ? nil : key)
        }
    }

    private func openLanguage(_ command: LanguageCommand) {
        guard command.allowed(store.value), !utilities.blockingKeys, !capture.active else { return }
        if (command == .jtfy || command == .scan), languagePanel != nil {
            beginCapture(primary: command == .jtfy ? .translate : .recognize)
            return
        }
        if command == .selection, let window = languagePanel, window.session.acceptsSelection {
            readSelection(reusing: window)
            return
        }
        if command == .translate, let languagePanel {
            languagePanel.focus(translationInput: true)
            return
        }
        guard releaseClips() else { return }
        if let dialog = launcher.openDialog { dialog.makeKeyAndOrderFront(nil); return }
        if let plugin = launcher.pluginProcess { plugin.focus(); return }
        guard !launcher.field.isComposing else { return }
        if settings.isOpen {
            guard settings.allowsScreenshot, settings.presentedDialog == nil, settings.appEditor == nil, !settings.hasCandidate else { settings.focus(); return }
            returnToLanguageSettings = true
            settings.panel.orderOut(nil)
        }
        if command == .selection {
            if launcher.hasSession && !launcher.suspended { launcher.suspendPanel() }
            readSelection(reusing: nil)
        } else if command == .jtfy || command == .scan {
            beginCapture(primary: command == .scan ? .recognize : .translate)
            if returnToLanguageSettings && !capture.active { restoreLanguageSettings() }
        } else { presentLanguage(command) }
    }

    private func readSelection(reusing existing: LanguagePanel?) {
        guard selectionRead == nil else { return }
        let front = NSWorkspace.shared.frontmostApplication
        selectionRead = Task { [weak self] in
            guard let self else { return }
            defer { selectionRead = nil }
            let result = await SelectionReader.read(from: front, monitor: clipMonitor)
            guard !Task.isCancelled, existing === languagePanel else { return }
            guard !capture.active, LanguageCommand.selection.allowed(store.value) else {
                if existing == nil {
                    if returnToLanguageSettings { restoreLanguageSettings() }
                    else if launcher.suspended { launcher.resume() }
                }
                return
            }
            if let existing {
                guard existing.session.acceptsSelection else { existing.focus(); return }
                existing.session.applySelection(result)
                existing.focus()
            } else {
                presentLanguage(.selection, selection: result)
            }
        }
    }

    private func restoreLanguageSettings() {
        guard returnToLanguageSettings else { return }
        returnToLanguageSettings = false
        settings.render(keepScroll: true)
        settings.focus()
    }

    private func closeCaptureResults() {
        for result in captureResults { result.finished = nil; result.terminate() }
        captureResults.removeAll()
    }

    private func presentLanguage(_ command: LanguageCommand?, selection: SelectionResult? = nil, image: CGImage? = nil, section: ServiceSection = .models, profile: ModelProfile? = nil) {
        // A normal screenshot can originate over an existing draft or settings.
        // Keep that session intact and avoid a second writer to chat history.
        let separate = image != nil && (languagePanel != nil || settings.isOpen || clips?.panel.isVisible == true ||
            launcher.openDialog != nil || launcher.pluginProcess != nil)
        if let languagePanel, !separate { languagePanel.focus(); return }
        let fromSettings = command == nil
        if fromSettings { settings.panel.orderOut(nil) }
        else if !separate && launcher.hasSession && !launcher.suspended { launcher.suspendPanel() }
        let window = LanguagePanel(store: store, command: command, image: image, draft: languageDraft, section: section, profile: profile, captureOnly: separate)
        if let selection { window.session.applySelection(selection) }
        window.session.servicesChanged = { [weak self] in self?.registerLanguageKeys(); self?.updateMenu() }
        if separate { captureResults.insert(window) } else { languagePanel = window }
        window.session.recapture = { [weak self, weak window] in
            guard let self, let window, !capture.active, LanguageCommand.scan.allowed(store.value) else { return }
            let retryTranslation = window.session.translateOnRetry && window.session.lines.isEmpty && LanguageCommand.jtfy.allowed(store.value)
            let primary: CaptureAction = retryTranslation ? .translate : .recognize
            guard CGPreflightScreenCaptureAccess() else {
                window.session.note = L.text("language.screenPermission")
                self.capture.start(primary: primary)
                return
            }
            window.panel.orderOut(nil)
            capture.selectionEnded = { [weak window] in
                guard let window, !window.session.closed else { return }
                window.focus()
            }
            capture.start(autoSnap: store.value.autoSnapEnabled, primary: primary) { [weak window] image, translate in
                guard let window, !window.session.closed else { return }
                window.session.recognize(image, translate: translate)
            }
        }
        if separate {
            window.finished = { [weak self, weak window] _ in
                if let window { self?.captureResults.remove(window) }
            }
            window.focus()
            return
        }
        if command == .chat { languageDraft = nil }
        window.finished = { [weak self] draft in
            guard let self else { return }
            self.languagePanel = nil
            if let draft {
                self.languageDraft = draft
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(30))
                    if self?.languageDraft?.id == draft.id { self?.languageDraft = nil }
                }
            }
            if fromSettings { self.settings.show(self.settings.page) }
            else if self.returnToLanguageSettings { self.restoreLanguageSettings() }
            else if self.launcher.suspended { self.launcher.resume() }
        }
        window.focus(translationInput: command == .translate && image == nil)
    }

    private func beginCapture(shortcut: Bool = false, fromLauncher: Bool = false, primary: CaptureAction = .copy) {
        guard store.value.enabled(.capture) else { return }
        if capture.active { capture.focusDialog(resumeCapture: true); return }
        guard !utilities.blockingKeys, !settings.handlesShortcut(.capture) else { return }
        if shortcut || primary == .copy || languagePanel != nil {
            clips?.cancelPendingPaste()
            // Capture shortcuts must leave the source panel and its draft intact.
            let source = fromLauncher ? launcher.prepareForScreenshot() : (settings.updates.screenshotWindow ?? CaptureWindows.foregroundPanel())
            let menu = menuRabbit?.trackingMenu ?? (source as? FileOpenDialog)?.trackingMenu
            capture.start(autoSnap: store.value.autoSnapEnabled, including: source, menu: shortcut ? menu : nil, primary: primary)
            return
        }
        guard launcher.openDialog == nil, !launcher.field.isComposing, launcher.pluginProcess == nil, releaseClips() else { return }
        if (launcher.hasSession || returnToLanguageSettings), CGPreflightScreenCaptureAccess() {
            if launcher.hasSession && !launcher.suspended { launcher.suspendPanel() }
            capture.selectionEnded = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.languagePanel == nil else { return }
                    if self.returnToLanguageSettings { self.restoreLanguageSettings() }
                    else if self.launcher.suspended { self.launcher.resume() }
                }
            }
        }
        capture.start(autoSnap: store.value.autoSnapEnabled, primary: primary)
    }

    private func trigger(_ target: HotTarget) {
        if capture.active { capture.focusDialog(resumeCapture: target == .capture); return }
        guard !utilities.blockingKeys else { return }
        if settings.handlesShortcut(target) {
            settings.handleRegisteredShortcut(keys.active(target))
            return
        }
        if !target.takesScreenshot && target != .clipboard {
            if let plugin = launcher.pluginProcess { plugin.focus(); return }
            guard launcher.openDialog == nil, !launcher.field.isComposing else { return }
        }
        switch target {
        case .language(let command) where target.takesScreenshot:
            guard command.allowed(store.value) else { return }
            beginCapture(shortcut: true, primary: command == .jtfy ? .translate : .recognize)
        case .language(let command): openLanguage(command)
        case .clipboard: toggleClips()
        case .capture: beginCapture(shortcut: true)
        case .launcher: if releaseClips() { launcher.toggle() }
        case .item(let id):
            guard releaseClips() else { return }
            guard let binding = store.value.bindings.first(where: { $0.target.id == id }),
                  let item = resolve(binding.target), canDirect(item) else {
                _ = keys.replace(target, with: nil)
                store.diagnostics.record(.shortcutTargetUnavailable)
                openSettings(.bindings)
                settings.message(L.text("pimTapDelegate.targetUnavailableShortcutPaused"), error: true)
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
        var wanted = Set<HotTarget>([.launcher, .clipboard, .capture])
        for command in LanguageCommand.allCases { wanted.insert(.language(command)) }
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
        if bookmarks.loading { return L.text("pimTapDelegate.readingBookmarkFiles") }
        let sources = bookmarks.sources.filter { $0.browser == browser }
        let automatic = store.value.discoversBookmarks(browser)
        if sources.isEmpty && !automatic { return L.text("pimTapDelegate.noBookmarkFilesSelected") }
        let count = bookmarks.items.reduce(0) { sum, item in
            if case .bookmark(let mark) = item.object, mark.browser == browser { return sum + 1 }
            return sum
        }
        let unavailable = sources.filter { bookmarks.failures.contains($0.id) }.count
        if bookmarks.restricted.contains(browser) {
            if automatic { return L.text("pimTapDelegate.localBookmarks", count, automation.bookmarkSummary(browser)) }
            return L.text("pimTapDelegate.localBookmarksAccessRestrictedReselect", count)
        }
        if bookmarks.needsAutomation(browser) {
            let status = automation.bookmarkSummary(browser)
            return count > 0 ? L.text("pimTapDelegate.localBookmarksSomeFilesAre", count, status) : status
        }
        let accounts = sources.contains { $0.location.lastPathComponent == "AccountBookmarks" && !bookmarks.failures.contains($0.id) }
        let summary = automatic ? L.text("pimTapDelegate.automaticallyLoaded", count) : L.text("pimTapDelegate.loaded", count)
        let detail = accounts ? L.text("pimTapDelegate.includingAccountFiles", summary) : summary
        return unavailable > 0 ? L.text("pimTapDelegate.unavailableFilesCheckFormatOr", detail, unavailable) : detail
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
            if !session.isQuick && !session.scope.inProjects && !session.scope.inQuitApps && !session.calculating { launcher.refreshResults(sourceUpdated: true) }
            if settings.isOpen && settings.page == .browsers { settings.render(keepScroll: true) }
        }
        settings.needsBookmarkAccess = { [weak self] browser in
            self?.bookmarks.restricted.contains(browser) == true
        }
        settings.bookmarkSummary = { [weak self] in self?.bookmarkSummary($0) ?? "" }
        settings.browserSummary = { [weak self] in self?.automation.summary($0) ?? "" }
        bookmarks.update(store.value)
    }

    private func scanApps() {
        scan?.cancel()
        let token = UUID()
        requested = token
        let policy = store.value.applicationPolicy
        let job = Task.detached(priority: .userInitiated) {
            AppCatalog.load(policy: policy.verified())
        }
        scan = job
        Task { [weak self] in
            let apps = await job.value
            guard let self, requested == token, !job.isCancelled else { return }
            scan = nil
            if apps.isEmpty { store.diagnostics.record(.appIndexEmpty) }
            if firstScan { store.diagnostics.record(.ready) }
            session.applications = apps
            session.indexing = false
            settings.backup.schedule()
            session.browserApps = WebBrowsers.installed()
            reconcileKeys()
            if launcher.hasSession && !launcher.suspended && !session.scope.inQuitApps {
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
            guard fd >= 0 else { store.diagnostics.record(.appWatchFailed, code: Int(errno)); continue }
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
        launcher.isPrivateSession = { [weak self] in self?.learning.privateSession == true }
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
            let labels = [L.text("pimTapDelegate.exactAlias"), L.text("pimTapDelegate.fullName"),
                          L.text("pimTapDelegate.namePinyinOrInitialsPrefix"), L.text("pimTapDelegate.titleWordPrefix"),
                          L.text("pimTapDelegate.nameOrPinyinContainsQuery"), L.text("pimTapDelegate.pathUrlOrOtherInfo"),
                          L.text("pimTapDelegate.fuzzyPinyin")]
            let reason = if session.scope.isSingleLevel { L.text("pimTapDelegate.sortedByNameInThis") }
                else if session.address != nil { hit.item.kind == .address ? L.text("pimTapDelegate.availableBrowsers") : L.text("pimTapDelegate.exactUrlMatch") }
                else if session.query.isPath { L.text("pimTapDelegate.specifiedPath") }
                else if session.query.fullText { L.text("pimTapDelegate.spotlightFullTextMatch") }
                else { labels[safe: hit.rank] ?? L.text("pimTapDelegate.sourceOrder") }
            menu.addItem(.sectionHeader(title: reason + " · " + session.mode.displayName))
            let query = session.query
            if query.groupsBySource && session.address == nil {
                let rule = query.scope.category == .all
                    ? L.text("pimTapDelegate.appNameMatchesFirstRanked")
                    : L.text("pimTapDelegate.equalCountsOpenTabsBefore")
                menu.addItem(withTitle: rule, action: nil, keyEquivalent: "")
            }
            if let count = session.ranking?(query)?.counts(in: [hit])[hit.id] {
                let verb = hit.item.kind == .tab ? L.text("pimTapDelegate.switch") : L.text("actions.open")
                menu.addItem(withTitle: L.text("pimTapDelegate.actionCount", verb, count), action: nil, keyEquivalent: "")
                menu.addItem(MenuItem(L.text("pimTapDelegate.resetCountForThisItem"), icon: "minus.circle") { [weak self] in
                    self?.learning.removeObjects([hit.id])
                    self?.session.refresh()
                })
            }
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(MenuItem(L.text("pimTapDelegate.pauseLearningThisSession"), icon: "pause.circle", checked: learning.privateSession) { [weak self] in
            self?.learning.privateSession.toggle()
            self?.session.refresh()
        })
        if learning.canUndo {
            menu.addItem(MenuItem(L.text("pimTapDelegate.undoLastLearnedChoice"), icon: "arrow.uturn.backward") { [weak self] in self?.learning.undo(); self?.session.refresh() })
        }
        menu.addItem(MenuItem(L.text("pimTapDelegate.rankingPrivacy"), icon: SettingsPage.privacy.symbol) { [weak self] in self?.launcher.showSettings(.privacy) })
        let button = launcher.view.status
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }
}
