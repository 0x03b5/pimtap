import AppKit

@MainActor
final class Settings: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 738, height: 650)
    let panel = KeyPanel(title: L.text("settings.pimtapSettings"), size: Settings.defaultSize, floating: true)
    let store: PreferenceStore
    let backup: BackupController
    var includeBackupLocations = true
    var includeBackupExclusions = true
    let backupStatus = Style.label(size: 13, color: .secondaryLabelColor)
    let keys: HotKeys
    let loginItem: LoginItem
    var languagePreference = L.Preference()
    var finderExtension = FinderExtension.system
    weak var finderStatus: NSTextField?
    weak var finderManagement: SettingsAction?
    let updates = AppUpdates()
    weak var checkUpdateButton: Button?
    let loginSwitch = PreferenceSwitch()
    private let loginStatus = Style.label(size: 11.5, color: .secondaryLabelColor)
    private var loginSettings: Button?
    private var lastLoginState: LoginItem.State?
    let surface = Canvas()
    let scroll = NSScrollView()
    let form = SettingsForm()
    let tabs = SettingsChoices(SettingsPage.tabs.map(\.tabTitle), layout: .tabs, name: L.text("settings.settingsNavigation"))
    private let heading = Style.label(size: 19, weight: .semibold)
    private let back = SettingsAction(icon: "chevron.backward", hint: L.text("settings.backToFeatures"), size: 14)
    private let closeButton = SettingsAction(icon: "xmark", hint: L.text("settings.closeSettings"), size: 13)
    private let topRule = Line()
    private let bottomRule = Line()
    let note = Style.paragraph(size: 11.5, color: Style.muted)
    let done = SettingsAction(L.text("settings.done"))
    var websiteEditor: WebsiteEditor?
    let cancelWebsite = SettingsAction(L.text("dialogs.cancel"))
    var tryWebsite: ((WebsiteShortcut) -> Void)?
    var onClose: ((Bool) -> Void)?
    var onRefresh: (() -> Void)?
    var didChangeSource: (() -> Void)?
    var didChangeFeature: ((Builtin) -> Void)?
    var languageTarget: LanguageCommand?
    var launchLanguage: ((LanguageCommand) -> Void)?
    var manageServices: ((ServiceSection, ModelProfile?) -> Void)?
    var openClips: ((Builtin) -> Void)?
    var openWebPage: (URL, URL?) async throws -> Void = PimTapController.openURL
    var showInstalledPlugins = false
    var pluginStatus: PluginStatus?
    var marketTask: Task<Void, Never>?
    var marketQuery = ""
    var didChangeShortcuts: (() -> Void)?
    var browserSummary: ((Browser) -> String)?
    var bookmarkSummary: ((Browser) -> String)?
    let browserDirectory = BrowserDirectory()
    var installedBrowsers: @MainActor () -> [DiskObject] = WebBrowsers.installed
    var selectedBrowser: Browser?
    var showBrowserHelp = false
    var needsBookmarkAccess: (Browser) -> Bool = { _ in false }
    var checkTabAccess: ((Browser) -> Void)?
    var openDiskAccess: () -> Bool = {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return false }
        return NSWorkspace.shared.open(url)
    }
    private var refreshAfterDiskAccess = false
    var helpDialog: Dialog?
    weak var appEditor: AppBindingEditor?
    var onClearLearning: (() -> Void)?
    var onUndo: (() -> Void)?
    var learningCount: (() -> Int)?
    var resolve: ((SavedTarget) -> Item?)?
    var applicationIndex: () -> [Item]? = { nil }
    var lastImport: PreferenceImport.Receipt?
    weak var preferencePicker: NSPanel?
    var page: SettingsPage = .general
    var firstRun = false
    var object: Item?
    var recording = false
    var candidate: Shortcut?
    var hasCandidate = false
    var recorder: Button?
    var saveButton: Button?
    var defaults: Preferences { store.value }
    var target: HotTarget? {
        switch page {
        case .recognition, .translation, .conversation: languageTarget.flatMap { $0.allowed(defaults) ? .language($0) : nil }
        case .launcherShortcut: .launcher
        case .capture where defaults.enabled(.capture): .capture
        case .clips where defaults.hasClips: .clipboard
        case .itemShortcut: object.map { .item($0.id) }
        default: nil
        }
    }
    var isOpen: Bool { panel.isVisible }
    var takingScreenshot: () -> Bool = { false }
    var allowsScreenshot: Bool {
        !recording && appEditor?.recording != true && (presentedDialog == nil || presentedDialog is Dialog) &&
            (panel.firstResponder as? NSTextView)?.hasMarkedText() != true
    }

    func handlesShortcut(_ target: HotTarget) -> Bool {
        isOpen && (!target.takesScreenshot || !allowsScreenshot)
    }
    // AppKit attaches the system sheet asynchronously. Its parent must not
    // switch pages or close during the gap before the picker becomes visible.
    var presentedDialog: NSWindow? {
        if let sheet = panel.attachedSheet { return sheet }
        if let preferencePicker { return preferencePicker }
        return helpDialog
    }

    init(store: PreferenceStore, keys: HotKeys, loginItem: LoginItem = .system) {
        self.loginItem = loginItem
        self.store = store
        backup = BackupController(store: store)
        self.keys = keys
        super.init()
        store.plugins.onImport = { [weak self] message in
            guard let self else { return }
            pluginStatus = .notice(message)
            if isOpen && page == .plugins && presentedDialog == nil { refreshPluginList() }
        }
        backup.applicationIndex = { [weak self] in self?.applicationIndex() }
        backup.onStatus = { [weak self] in self?.updateBackupStatus() }
        panel.delegate = self
        loginSwitch.target = self
        loginSwitch.action = #selector(changeLoginItem)
        loginSwitch.setAccessibilityLabel(L.text("settings.startPimtapAtLogin"))
        panel.isMovableByWindowBackground = true
        panel.setAccessibilityLabel(panel.title)
        surface.fill = .textBackgroundColor
        surface.radius = Style.panelRadius
        panel.contentView = surface
        closeButton.handler = { [weak self] in self?.close() }
        back.handler = { [weak self] in
            guard let self else { return }
            if websiteEditor != nil { show(.websites) }
            else if page == .browsers { returnToBrowsers() } else { returnToParent() }
        }
        back.soft = true
        surface.install(tabs, back, heading, closeButton, topRule, scroll, bottomRule, note, done)
        tabs.change = { [weak self] index in
            guard let self, presentedDialog == nil else { return false }
            tabs.selectedSegment = index
            switchTab()
            return true
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = form
        done.primary = true
        done.handler = { [weak self] in
            guard let self else { return }
            if websiteEditor != nil { saveWebsite() } else { close() }
        }
        cancelWebsite.soft = true
        cancelWebsite.handler = { [weak self] in self?.show(.websites) }
        surface.addSubview(cancelWebsite)
        panel.intercept = { [weak self] in self?.key($0) ?? false }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard recording || hasCandidate else { return }
        // The selection overlay briefly takes key status. Keep an unsaved shortcut intact.
        if !recording && takingScreenshot() { return }
        resetCandidate()
        if page.languageFeature != nil { render(keepScroll: true) }
        message(L.text("settings.recordingStoppedWhenFocusChanged"))
    }

    func show(_ requestedPage: SettingsPage, object: Item? = nil, firstRun: Bool = false, browser: Browser? = nil) {
        guard presentedDialog == nil else { focus(); return }
        websiteEditor = nil
        selectedBrowser = browser
        browserDirectory.search.stringValue = ""
        browserDirectory.savedOffset = .zero
        showBrowserHelp = false
        switch requestedPage {
        case .capture where !defaults.enabled(.capture): page = .features
        case .itemShortcut where object == nil: page = .bindings
        default: page = requestedPage
        }
        self.object = page == .itemShortcut || page == .websites ? object : nil
        self.firstRun = firstRun && page == .launcherShortcut
        resetCandidate()
        if !panel.isVisible {
            var size = Self.defaultSize
            if let screen = NSScreen.main {
                size.height = min(size.height, screen.visibleFrame.height - 24)
                if screen.visibleFrame.width < size.width + 24 || size.height < 472 { size.width = form.width + 48 }
            }
            panel.setContentSize(size)
            panel.center()
        }
        render()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(tabs.options[tabs.selectedSegment])
        if page == .websites, case .website(let site, _) = object?.object { editWebsite(site) }
        if self.firstRun { select(.suggested) }
    }

    private func returnToParent() {
        guard let parent = page.parent else { return }
        let source: String? = switch page {
        case .itemShortcut: object.map { "binding.shortcut/" + $0.id }
        case .terminal: Builtin.terminal.rawValue
        case .websites: "web.sites"
        default: page.rawValue
        }
        show(parent)
        if let source, let button = form.subviews.first(where: { $0.identifier?.rawValue == source && $0.acceptsFirstResponder }) {
            panel.makeFirstResponder(button)
            button.scrollToVisible(button.bounds)
        }
    }

    private func layoutPage() {
        let bounds = surface.bounds
        let sidebar = bounds.width >= Self.defaultSize.width && bounds.height >= 472
        let x = bounds.width - form.width - 24
        let top: CGFloat = sidebar ? 60 : 94
        tabs.sidebar = sidebar
        if sidebar { tabs.place(10, 10, x - 32, bounds.height - 20) }
        else { tabs.place(24, 49, form.width, 36) }
        let detail = page == .browsers ? selectedBrowser : nil
        back.isHidden = firstRun || (page == page.tab && detail == nil)
        back.toolTip = L.text("settings.backToPage", (page.parent ?? page).heading)
        if websiteEditor != nil { back.toolTip = L.text("website.title") }
        back.setAccessibilityLabel(back.toolTip)
        back.place(x, 13, 32, 32)
        heading.stringValue = websiteEditor?.title ?? detail?.rawValue ?? (sidebar ? page.heading : L.text("settings.pimtapSettingsLabel", page.heading))
        heading.place(x + (back.isHidden ? 0 : 42), 15, 400, 28)
        closeButton.place(bounds.width - 51, 13, 32, 32)
        topRule.isHidden = !sidebar
        topRule.place(x, top - 1, form.width, 1)
        let bottom = bounds.height - 58
        scroll.place(x, top, form.width + 16, max(1, bottom - top))
        bottomRule.place(x, bottom, form.width, 1)
        done.place(bounds.width - 118, bottom + 12, 94, 34)
        cancelWebsite.isHidden = websiteEditor == nil
        cancelWebsite.place(done.frame.minX - 90, bottom + 12, 80, 34)
    }

    func render(keepScroll: Bool = false) {
        let browserApps = page == .browsers ? installedBrowsers() : []
        if let selectedBrowser, !browserApps.contains(where: { $0.bundleID == selectedBrowser.bundleID }) {
            self.selectedBrowser = nil
            showBrowserHelp = false
        }
        if keepScroll, page == .browsers, selectedBrowser == nil, browserDirectory.search.currentEditor() != nil {
            updateBrowserDirectory(browserApps)
            return
        }
        let offset = keepScroll ? scroll.contentView.bounds.origin : .zero
        let switchID = keepScroll ? (panel.firstResponder as? PreferenceSwitch)?.identifier : nil
        let browserFocus = keepScroll && page == .browsers ? focusedBrowserControl : nil
        layoutPage()
        done.title = firstRun ? L.text("settings.setUpLater") : L.text("settings.done")
        if websiteEditor != nil { done.title = L.text("clipDialogs.save") }
        done.currentlySelected = !firstRun && page != .files && target == nil
        done.soft = !done.currentlySelected
        done.plainColor = .labelColor
        done.setAccessibilityLabel(done.title)
        tabs.selectedSegment = SettingsPage.tabs.firstIndex(of: page.tab) ?? 0
        form.reset()
        recorder = nil
        saveButton = nil
        let status = defaults.cloudBackup == nil ? L.text("settings.savedOnThisMacOnly") : L.text("settings.icloudDriveBackupEnabledEsc")
        message(store.readOnly ? L.text("settings.settingsUnreadableOriginalFileProtected") : status, error: store.readOnly)
        switch page {
        case .general: general()
        case .launcherShortcut:
            keyboard()
            form.rule()
            commonActions()
        case .capture:
            keyboard()
            form.rule()
            captureSettings()
        case .models: modelSettings()
        case .recognition, .translation, .conversation: languageSettings()
        case .clips: clipSettings()
        case .bindings:
            applicationBindings()
            otherBindings()
        case .itemShortcut:
            if object != nil { keyboard() }
        case .files: files()
        case .websites: websiteDirectory()
        case .browsers: browsers(browserApps)
        case .features: features()
        case .plugins: plugins()
        case .terminal: terminal()
        case .privacy: privacy()
        case .backup: backupControls()
        case .about: about()
        }
        let contentBottom = websiteEditor?.preview.frame.maxY ?? form.y
        form.place(0, 0, form.width, max(contentBottom + 8, scroll.contentSize.height))
        scroll.contentView.scroll(to: offset)
        scroll.reflectScrolledClipView(scroll.contentView)
        panel.recalculateKeyViewLoop()
        if let switchID, presentedDialog == nil,
           let target = form.subviews.first(where: { $0 is PreferenceSwitch && $0.identifier == switchID && $0.acceptsFirstResponder }) {
            panel.makeFirstResponder(target)
        }
        if let browserFocus { restoreBrowserFocus(browserFocus) }
    }

    @objc func switchTab() {
        guard presentedDialog == nil else {
            tabs.selectedSegment = SettingsPage.tabs.firstIndex(of: page.tab) ?? 0
            focus()
            return
        }
        guard let next = SettingsPage.tabs[safe: tabs.selectedSegment] else { return }
        websiteEditor = nil
        firstRun = false
        selectedBrowser = nil
        browserDirectory.search.stringValue = ""
        page = next
        object = nil
        resetCandidate()
        render()
    }

    func message(_ text: String, error: Bool = false) {
        note.stringValue = text
        let width: CGFloat = websiteEditor == nil ? 392 : cancelWebsite.frame.minX - scroll.frame.minX - 8
        let contentHeight = note.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? 16
        let height = min(44, ceil(contentHeight) + 2)
        note.place(scroll.frame.minX, done.frame.midY - height / 2, width, height)
        note.toolTip = text
        note.textColor = error ? .systemRed : Style.muted
    }
    func focus() {
        if let dialog = presentedDialog {
            if dialog.isVisible { dialog.makeKeyAndOrderFront(nil) }
        } else { panel.makeKeyAndOrderFront(nil) }
    }

    func close(trial: Bool = false) {
        cancelMarketTask()
        let picker = preferencePicker
        preferencePicker = nil
        (picker as? NSSavePanel)?.cancel(nil)
        helpDialog?.completion = nil
        helpDialog?.end(false)
        helpDialog = nil
        resetCandidate()
        panel.orderOut(nil)
        onClose?(trial)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if presentedDialog != nil { focus() } else { close() }
        return false
    }

    func handleRegisteredShortcut(_ key: Shortcut?) {
        if let key, let editor = appEditor, editor.recording, editor.dialog.isKeyWindow,
           editor.dialog.firstResponder === editor.recorder {
            editor.select(key)
        } else if let key, recording { select(key) }
        else { focus() }
    }

    func key(_ event: NSEvent) -> Bool {
        guard presentedDialog == nil else { return false }
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let code = event.keyCode
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if page == .browsers, selectedBrowser == nil, browserDirectory.handle(code, flags: flags) { return true }
        if code == 53 && flags.isEmpty {
            if recording || (page.languageFeature != nil && hasCandidate) {
                resetCandidate()
                if page.languageFeature != nil { render(keepScroll: true) }
                message(L.text("settings.recordingCanceled"))
            }
            else if websiteEditor != nil { show(.websites) }
            else if page == .browsers && selectedBrowser != nil { returnToBrowsers() }
            else if !firstRun && page != page.tab { returnToParent() }
            else { close() }
            return true
        }
        if !recording && flags == .command && code == 13 { close(); return true }
        if recording {
            if !event.isARepeat { select(Shortcut(event: event)) }
            return true
        }
        if flags == .command && (panel.firstResponder as? NSTextView) != nil { return false }
        if flags.isEmpty && [36, 76].contains(code) {
            if let control = panel.firstResponder as? PreferenceSwitch {
                if !event.isARepeat { control.performClick(nil) }
                return true
            }
            if let button = panel.firstResponder as? NSButton { button.performClick(nil); return true }
            if websiteEditor != nil { if !event.isARepeat { saveWebsite() }; return true }
            if target != nil && hasCandidate { saveKey(); return true }
        }
        if flags.isEmpty && tabs.sidebar && [125, 126].contains(code),
           (panel.firstResponder as? NSView)?.superview === tabs {
            tabs.move(code == 126 ? -1 : 1)
            return true
        }
        if flags.isEmpty && [123, 124].contains(code) && !(panel.firstResponder is NSTextView) {
            if panel.firstResponder is NSSwitch { return true }
            if panel.firstResponder is NSSlider || panel.firstResponder is Picker { return false }
            let group = (panel.firstResponder as? NSView)?.superview as? SettingsChoices
            (group ?? tabs).move(code == 123 ? -1 : 1)
            return true
        }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if page == .features { refreshFinderStatus() }
        if refreshAfterDiskAccess {
            refreshAfterDiskAccess = false
            didChangeSource?()
        }
        guard page == .general else { return }
        let state = loginItem.status()
        if let lastLoginState, lastLoginState != state {
            message(state == .off ? L.text("settings.startAtLoginDisabled") : state.statusText)
        }
        syncLoginItem(state)
    }

    private func syncLoginItem(_ state: LoginItem.State) {
        lastLoginState = state
        loginSwitch.state = state.registered ? .on : .off
        loginSwitch.isEnabled = state != .unavailable
        loginStatus.stringValue = state.statusText
        loginStatus.textColor = state == .requiresApproval ? .systemOrange : .secondaryLabelColor
        loginSwitch.setAccessibilityHelp(state.statusText)
        loginSettings?.isEnabled = state != .unavailable
    }

    @objc private func changeLoginItem() {
        let requested = loginSwitch.state == .on
        let result = loginItem.setRegistered(requested)
        syncLoginItem(result)
        if result.registered != requested || result == .unavailable || result == .notFound {
            store.diagnostics.record(.loginItemFailed)
            let help: String
            if requested && result == .notFound {
                help = L.text("settings.thisCopyIsnTRegistered")
            } else {
                help = requested ? L.text("settings.notRegisteredAddPimtapApp") : L.text("settings.removalFailedCheckPimtapUnder")
            }
            loginSwitch.setAccessibilityHelp(help)
            message(help, error: true)
        } else if result == .requiresApproval {
            message(L.text("settings.allowPimtapInSystemSettings"))
        } else {
            message(requested ? L.text("settings.startsAtLoginWithOnly") : L.text("settings.startAtLoginOffPimtap"))
        }
    }

    func general() {
        let languages = ["zh-Hans", "en"]
        let selection = languagePreference.selection ?? L.language
        let language = Picker([L.text("settings.languageChinese"), L.text("settings.languageEnglish")],
                              selected: languages.firstIndex(of: selection) ?? 0) { [weak self] index in
            guard let self, let value = languages[safe: index] else { return }
            languagePreference.select(value)
            message(L.text(value == L.language ? "settings.languageCurrent" : "settings.languageRestart"))
        }
        language.setAccessibilityLabel(L.text("settings.language"))
        language.setAccessibilityHelp(L.text("settings.languageRestart"))
        language.toolTip = L.text("settings.languageRestart")
        form.label(L.text("settings.language"), width: 84)
        form.add(language, x: 88, width: 124, height: 30, advance: 0)
        form.label(L.text("appBindingEditor.globalShortcut"), x: 232, width: 111)
        let status = shortcutStatus(for: .launcher)
        let launcher = form.button(status, icon: "keyboard", x: 346, width: 150, advance: 36) { [weak self] in
            self?.show(.launcherShortcut)
        }
        launcher.soft = true
        launcher.identifier = .init(SettingsPage.launcherShortcut.rawValue)
        launcher.toolTip = L.text("settings.launcherHint", status)
        launcher.setAccessibilityLabel(launcher.toolTip)
        if selection != L.language { message(L.text("settings.languageRestart")) }

        form.title(L.text("settings.onLaunch"), small: true)
        let size = SettingsChoices([L.text("settings.compact"), L.text("settings.expanded")], layout: .previews, name: L.text("settings.onLaunch"))
        size.selectedSegment = defaults.expanded ? 1 : 0
        size.change = { [weak self] index in self?.store.update { $0.expanded = index == 1 } ?? false }
        form.add(size, height: 60, advance: 74)
        GlassSlider(store: store, previews: size).add(to: form)

        form.title(L.text("preferenceImport.defaultSearchMode"), small: true)
        let modes = SettingsChoices(Mode.allCases.map(\.displayName), layout: .modes, name: L.text("preferenceImport.defaultSearchMode"))
        let hint = Style.label(size: 11.5, color: Style.muted)
        func explanation(_ mode: Mode) -> String {
            switch mode {
            case .mixed: L.text("settings.appsMatchingNamesOrPinyin")
            case .apps: L.text("settings.appsWinTiesPressSpace")
            case .files: L.text("settings.foldersAndFilesWinTies")
            }
        }
        modes.selectedSegment = Mode.allCases.firstIndex(of: defaults.mode) ?? 0
        hint.stringValue = explanation(defaults.mode)
        modes.change = { [weak self] index in
            let mode = Mode.allCases[index]
            guard self?.store.update({ $0.mode = mode }) == true else { return false }
            hint.stringValue = explanation(mode)
            return true
        }
        form.add(modes, height: 33, advance: 38)
        form.add(hint, height: 18, advance: 25)
        loginSettings = form.button(L.text("settings.loginItems"), icon: "arrow.up.forward.square", x: 320, width: 118, advance: 0) { [weak self] in
            self?.loginItem.showSystemSettings()
        }
        form.switchRow(L.text("settings.startAtLogin"), detail: loginStatus, control: loginSwitch, link: loginSettings)
        syncLoginItem(loginItem.status())
        form.toggle(L.text("settings.followThePointer"), detail: L.text("settings.onMultipleDisplaysOpenOn"), value: defaults.mouseScreen) { [weak self] value in
            self?.store.update { $0.mouseScreen = value } ?? false
        }
        form.toggle(L.text("preferenceImport.useTabForKeyboardNavigation"), detail: L.text("settings.useTabToEnterA"), value: defaults.keyboardNavigation) { [weak self] value in
            self?.store.update { $0.keyboardNavigation = value } ?? false
        }
        form.toggle(L.text("pimTapController.recentlyOpened"), detail: L.text("settings.showsUpTo5Local"), value: defaults.recentEnabled) { [weak self] value in
            self?.store.update { $0.recentEnabled = value } ?? false
        }
        form.add(Line(), height: 1, advance: 5)
        form.button(L.text("settings.addFolder"), icon: "folder.badge.plus", x: 0, width: 220, advance: 0) { [weak self] in self?.show(.files) }
        form.button(L.text("settings.rankingLearning"), icon: "slider.horizontal.3", x: 240, width: 256) { [weak self] in self?.show(.privacy) }
    }

    func shortcutStatus(for target: HotTarget) -> String {
        if let effective = keys.active(target) { return effective.display }
        let saved: Shortcut?
        switch target {
        case .launcher: saved = defaults.shortcut
        case .clipboard: saved = defaults.clips.shortcut
        case .language(let command): saved = command.shortcut(in: defaults)
        case .capture: saved = defaults.captureKey
        case .item(let id): saved = defaults.bindings.first { $0.target.id == id }?.shortcut
        }
        if let saved { return L.text("settings.inactiveKey", saved.display) }
        return L.text(target == .launcher ? "pimTapDelegate.menuBarOnly" : "featureSettings.unassigned")
    }

    func keyboard() {
        guard let target else { return }
        let editingCapture = target == .capture
        let editingClips = target == .clipboard
        let effective = keys.active(target)
        if let object {
            form.title(object.title)
            form.paragraph(object.object.local?.url.path ?? object.object.webAddress?.original ?? "")
        } else {
            let title = firstRun ? L.text("settings.chooseALauncherShortcut") : page == .launcherShortcut
                ? L.text("preferenceImport.launcherShortcut") : L.text("appBindingEditor.globalShortcut")
            form.title(title)
            form.paragraph(L.text(editingClips ? "settings.sharedClipKey" : "settings.pickAPresetOrRecord"))
        }
        if editingCapture, effective == nil {
            form.label(defaults.captureKey.map { L.text("capture.shortcutInactive", $0.display) } ?? L.text("capture.unassigned"), width: 292)
        } else {
            form.label(effective.map { L.text("settings.active", $0.display) } ?? shortcutStatus(for: target), width: 292)
        }
        let compactCapture = editingCapture && !tabs.sidebar
        recorder = form.button(L.text("appBindingEditor.recordShortcut"), icon: "keyboard", x: 301, width: 195, advance: compactCapture ? 37 : 44) { [weak self] in
            guard let self else { return }
            recording = true
            hasCandidate = false
            candidate = nil
            updateRecorder()
            panel.makeFirstResponder(nil)
            message(L.text("settings.pressAShortcutWithOr"))
        }
        let choices: [Shortcut] = editingCapture ? [Shortcut.capture] : editingClips ? [Shortcut.clipboard] : object == nil ? [Shortcut.suggested, .alternate, .space, .commandGrave] : []
        let step = 378 / CGFloat(max(3, choices.count))
        for (i, choice) in choices.enumerated() {
            let label = choice == .commandGrave ? choice.display + L.text("settings.backtick") : choice.display
            form.button(label, x: CGFloat(i) * step, width: step - 8, advance: 0) { [weak self] in self?.select(choice) }
        }
        form.button(clearShortcutTitle, x: object != nil ? 0 : page == .launcherShortcut ? 378 : 350,
                    width: page == .launcherShortcut ? 118 : 146, advance: compactCapture ? 37 : 49) { [weak self] in self?.select(nil) }
            .isEnabled = editingCapture ? defaults.captureKey != nil : !editingClips || defaults.clips.shortcut != nil
        form.button(L.text("settings.recordAgain"), icon: "pencil", advance: 0) { [weak self] in self?.recorder?.performClick(nil) }
        saveButton = form.button(firstRun ? L.text("settings.saveTry") : L.text("settings.saveShortcut"), icon: "checkmark.circle", x: 350, width: 146,
                                 emphasis: true) { [weak self] in self?.saveKey() }
        updateRecorder()
    }

    private func otherBindings() {
        let others = defaults.bindings.filter { $0.target.disk?.kind != .app }
        if !others.isEmpty {
            form.rule()
            form.title(L.text("settings.filesFoldersBookmarks"), small: true)
        }
        for binding in others {
            let item = resolve?(binding.target)
            let status = keys.active(.item(binding.target.id)) == nil && binding.shortcut != nil ? L.text("appBindings.inactive") : ""
            let summary = [binding.alias, binding.shortcut?.display].compactMap { $0 }.joined(separator: "  ·  ") + status
            let name = item?.title ?? binding.target.title
            form.label(name, width: 132)
            let alias = form.button(binding.alias ?? L.text("appBindings.setAlias"), icon: "tag", x: 136, width: 116, advance: 0) { [weak self] in
                if let item { self?.editBindingAlias(item) }
            }
            alias.toolTip = L.text("settings.editAlias", name, binding.alias ?? L.text("preferenceTransfer.unset"))
            alias.setAccessibilityLabel(alias.toolTip)
            alias.isEnabled = item != nil && !store.readOnly
            let key = form.button((binding.shortcut?.display ?? L.text("settings.change")) + status, icon: "keyboard", x: 257, width: 158, advance: 0) { [weak self] in
                if let item { self?.show(.itemShortcut, object: item) }
            }
            key.identifier = .init("binding.shortcut/" + binding.target.id)
            key.isEnabled = item != nil && !store.readOnly
            key.toolTip = L.text("settings.changeShortcut", name, summary)
            key.setAccessibilityLabel(key.toolTip)
            let remove = form.button(L.text("appBindings.remove"), x: 420, width: 76, destructive: true) { [weak self] in self?.confirmRemoval(binding) }
            remove.isEnabled = !store.readOnly
            remove.setAccessibilityLabel(L.text("appBindings.removeBinding", name))
        }
    }

    private func commonActions() {
        form.title(L.text("settings.commonActions"), small: true)
        let shortcuts = [("↑ ↓", L.text("settings.selectItem")), ("← →", L.text("settings.switchAction")), ("↩", L.text("settings.runAction")), (L.text("settings.number"), L.text("settings.openVisibleItem")),
                         (L.text("settings.numberLabel"), L.text("settings.selectAction")), (defaults.keyboardNavigation ? "⌃Tab" : "Tab", L.text("actions.enterScope")),
                         (defaults.keyboardNavigation ? "Esc" : "⇧Tab", L.text("settings.goBack")), ("⌃↩", L.text("settings.searchDepth")),
                         ("⌘D", L.text("settings.pinItem")), ("⌘/", L.text("settings.quickStart")), ("⌘C", L.text("settings.copyPathOrUrl")), ("⌘↩", L.text("settings.showInFinder")),
                         ("⌘O", L.text("settings.openWithOrPickFolder")), ("⇧⌘O", L.text("settings.changeEditor")), ("⌘R", L.text("browserSettings.refresh")), ("⌘,", L.text("quickGuide.settings"))]
        for (index, pair) in shortcuts.enumerated() {
            let x = CGFloat(index % 2) * 249
            form.label(pair.0, x: x, width: 69)
            form.label(pair.1, x: x + 70, width: 177, detail: true)
            if index % 2 == 1 || index == shortcuts.count - 1 { form.y += 26 }
        }
    }
}

extension Settings {
    private var clearShortcutTitle: String {
        page == .launcherShortcut ? L.text("pimTapDelegate.menuBarOnly") : L.text("settings.clearShortcut")
    }

    func updateRecorder() {
        recorder?.title = recording ? L.text("appBindingEditor.pressShortcut") : hasCandidate ? (candidate?.display ?? clearShortcutTitle) : L.text("appBindingEditor.recordShortcut")
        recorder?.setAccessibilityLabel(recorder?.title)
        recorder?.soft = true
        recorder?.currentlySelected = hasCandidate || recording
        saveButton?.isEnabled = hasCandidate
    }

    func resetCandidate() {
        languageTarget = nil
        candidate = nil
        hasCandidate = false
        recording = false
        updateRecorder()
    }

    func select(_ value: Shortcut?) {
        if let reason = value?.problem {
            message(reason, error: true)
            return
        }
        candidate = value
        recording = false
        hasCandidate = true
        updateRecorder()
        panel.makeFirstResponder(nil)
        message(L.text("settings.savingChecksAvailabilityConflictsKeep"))
    }

    func saveKey() {
        guard let target, hasCandidate, !recording else { return }
        if let object, candidate != nil {
            guard let current = resolve?(SavedTarget(object)), current.object == object.object,
                  current.object.local?.refreshed() != nil || current.kind == .bookmark else {
                message(L.text("settings.targetChangedOrAccessDenied"), error: true)
                return
            }
            if case .bookmark(let mark) = current.object,
               defaults.bookmarks[mark.browser] != .direct || mark.address.needsConfirmation {
                message(L.text("settings.onlyHttpsBookmarksEnabledFor"), error: true)
                return
            }
        }
        let candidate = candidate
        let error = keys.replace(target, with: candidate) {
            store.update { prefs in
                switch target {
                case .launcher: prefs.configured = true; prefs.shortcut = candidate
                case .language(let command):
                    var keys = prefs.languageKeys ?? [:]
                    if command == .scan { keys["ocr"] = nil }
                    keys[command.rawValue] = candidate
                    prefs.languageKeys = keys
                case .capture: prefs.captureKey = candidate
                case .clipboard: prefs.clips.shortcut = candidate
                case .item:
                    if let object { prefs.editBinding(for: object) { $0.shortcut = candidate } }
                }
            }
        }
        if let error { message(error, error: true); return }
        didChangeShortcuts?()
        if firstRun { close(trial: true); return }
        resetCandidate()
        render(keepScroll: page.languageFeature != nil)
        message(L.text("settings.savedAndApplied"))
    }

    func files() {
        form.paragraph(L.text("settings.spotlightSearchesNamesStartWith"))
        form.toggle(L.text("settings.searchHomeFolder"), detail: L.text("settings.onlyLocationsRequiringNoExtra"), value: defaults.searchHome) { [weak self] value in
            guard let self, store.update({ $0.searchHome = value }) else { return false }
            didChangeSource?()
            return true
        }
        form.toggle(L.text("preferenceImport.showThumbnails"), detail: L.text("settings.onlyDownloadedImagesAndPdfs"), value: defaults.showThumbnails) { [weak self] value in
            self?.store.update { $0.showThumbnails = value } ?? false
        }
        form.y += 6
        form.paragraph(L.text("settings.desktopDocumentsDownloadsPicturesMusic"))
        folderList(L.text("backupLocations.searchFolder"), path: \.fileRoots)
        folderList(L.text("backupExclusions.excludedFolder"), path: \.excludedPaths)
        form.rule()
        form.title(L.text("settings.exclusions"), small: true)
        func field(_ title: String, _ value: String) -> NSTextField {
            form.label(title, width: 115)
            let input = NSTextField(string: value)
            input.placeholderString = L.text("settings.separateWithCommas")
            input.setAccessibilityLabel(title)
            input.bezelStyle = .roundedBezel
            form.add(input, x: 116, width: 378, height: 27, advance: 34)
            return input
        }
        let suffixes = field(L.text("settings.extensions"), defaults.excludedSuffixes)
        let folders = field(L.text("settings.folderNames"), defaults.excludedFolders)
        form.button(L.text("settings.saveExclusions"), x: 360, emphasis: true) { [weak self] in
            guard let self else { return }
            if store.update({ $0.excludedFolders = folders.stringValue; $0.excludedSuffixes = suffixes.stringValue }) {
                didChangeSource?()
                message(L.text("settings.exclusionsUpdated"))
            }
        }
        form.rule()
        form.button(L.text("settings.rescanApps"), icon: "arrow.clockwise", x: 245, width: 144, advance: 0) { [weak self] in
            self?.onRefresh?()
            self?.message(L.text("settings.rescanRequested"))
        }
        folderList(L.text("settings.additionalAppFolders"), path: \.appRoots)
    }

    func folderList(_ title: String, path: WritableKeyPath<Preferences, [URL]>) {
        form.label(title, width: 170)
        let add = form.button(L.text("settings.add"), icon: "plus", x: 400, width: 96) { [weak self] in
            guard let self else { return }
            chooseLocation { [weak self] url in
                guard let self, let disk = DiskObject.read(url) else { return }
                guard store.update({ $0.addRoot(disk, to: path) }) else { return }
                didChangeSource?()
                if path == \.appRoots { onRefresh?() }
                render(keepScroll: true)
            }
        }
        add.setAccessibilityLabel(L.text("settings.addLabel", title))
        for url in defaults[keyPath: path] {
            form.label(url.path, x: 12, width: 380, detail: true)
            form.button(L.text("browserSettings.remove"), x: 400, width: 96) { [weak self] in
                guard let self else { return }
                if store.update({ $0[keyPath: path].removeAll { $0 == url } }) {
                    didChangeSource?()
                    if path == \.appRoots { onRefresh?() }
                    render(keepScroll: true)
                }
            }
        }
    }

    func chooseLocation(bookmarks browser: Browser? = nil, authorizeRoot: Bool = false, completion: @escaping (URL) -> Void) {
        guard presentedDialog == nil else { focus(); return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = browser != nil && !authorizeRoot
        picker.canChooseDirectories = browser != .safari
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.prompt = authorizeRoot ? L.text("settings.allowAccess") : L.text("settings.addLabelHint")
        if let browser {
            if let root = BookmarkSource.profileRoot(browser, support: AppLocations.current.support) {
                picker.directoryURL = root
                if authorizeRoot {
                    picker.title = L.text("settings.readBookmarks", browser.rawValue)
                    picker.message = L.text("settings.keepTheFolderSelectedAnd", root.lastPathComponent)
                } else {
                    picker.message = L.text("settings.chooseAProfileEG")
                }
            } else { picker.message = L.text("settings.chooseSafariBookmarksPlistOr") }
        } else { picker.message = L.text("settings.chooseALocalFolder") }
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url else { return }
            guard let disk = DiskObject.read(url), disk.kind == .folder ? picker.canChooseDirectories : picker.canChooseFiles, !disk.isPlaceholder,
                  url.resolvingSymlinksInPath().localPath == url.localPath else {
                message(L.text("settings.chooseADownloadedLocalItem"), error: true)
                return
            }
            completion(url)
        }
    }

    func privacy() {
        form.title(L.text("settings.rankingLearning"))
        form.paragraph(L.text("settings.mixedSearchPrioritizesAppsMatching"))
        form.toggle(L.text("settings.learnFromSelections"), detail: L.text("settings.localOnlyPausingStopsReads"), value: defaults.learning) { [weak self] value in
            self?.store.update { $0.learning = value } ?? false
        }
        form.paragraph(L.text("settings.openCountsFollowItemsAcross"))
        form.label(L.text("settings.localEntries", learningCount?() ?? 0), width: 206)
        form.button(L.text("pimTapDelegate.undoLastLearnedChoice"), x: 219, width: 133, advance: 0) { [weak self] in self?.onUndo?(); self?.render() }
        form.button(L.text("settings.clearHistory"), x: 362, width: 134, destructive: true) { [weak self] in self?.onClearLearning?(); self?.render() }
        form.rule()
        transferControls()
        form.rule()
        form.title(L.text("settings.dataOnThisMac"), small: true)
        form.paragraph(L.text("settings.underBackupDiagnosticsChooseWhether"))
        form.paragraph(L.text("settings.byDefaultPimtapDoesnT", SelectionPermission.name))
        form.button(L.text("settings.showSettingsFiles"), icon: "folder", width: 155) { [weak self] in
            guard let self else { return }
            if !NSWorkspace.shared.selectFile(store.file.path, inFileViewerRootedAtPath: "") { message(L.text("settings.noSettingsFileYet")) }
        }
    }
}

extension Settings {
    func terminal() {
        let settings = defaults.terminal
        form.paragraph(L.text("settings.typePwdAndPressReturn", settings.trigger.rawValue))

        @discardableResult
        func choice<T: CaseIterable & RawRepresentable & Equatable>(_ label: String, _ key: WritableKeyPath<TerminalSettings, T>) -> Picker where T.RawValue == String {
            let options = Array(T.allCases)
            let picker = Picker(options.map { ($0 as? TerminalApp)?.displayName ?? $0.rawValue }, selected: options.firstIndex(of: settings[keyPath: key]) ?? 0) { [weak self] index in
                guard let self, let option = options[safe: index] else { return }
                store.update { $0.terminal[keyPath: key] = option }
                render(keepScroll: true)
            }
            picker.setAccessibilityLabel(label)
            form.label(label, width: 192)
            form.add(picker, x: 278, width: 218, height: 29, advance: 42)
            return picker
        }
        choice(L.text("settings.trigger"), \.trigger)
        let picker = choice(L.text("preview.terminal"), \.application)
        picker.autoenablesItems = false
        for (index, app) in TerminalApp.allCases.enumerated() {
            guard let url = app.installedURL else {
                picker.item(at: index)?.title += L.text("settings.notInstalled")
                picker.item(at: index)?.isEnabled = false
                continue
            }
            let icon = Icons.shared.fileIcon(at: url)
            icon.size = NSSize(width: 16, height: 16)
            picker.item(at: index)?.image = icon
        }
        form.toggle(L.text("settings.searchHistory"), detail: L.text("settings.readOnlyInCommandMode"), value: settings.searchHistory, id: "terminal.history") { [weak self] enabled in
            guard let self, store.update({ $0.terminal.searchHistory = enabled }) else { return false }
            render(keepScroll: true)
            return true
        }
        form.y += 10
        choice(L.text("settings.searchSources"), \.source).isEnabled = settings.searchHistory
        form.paragraph(L.text("settings.readsBashHistoryOrZsh", defaults.keyboardNavigation ? "⌃Tab" : "Tab"))
        form.rule()
        form.title(L.text("settings.permissionsPrivacy"), small: true)
        form.paragraph(L.text("settings.macosAsksToLetPimtap"))
    }

    func showDiskAccess() {
        refreshAfterDiskAccess = openDiskAccess()
        if !refreshAfterDiskAccess { message(L.text("settings.openSystemSettingsPrivacySecurity"), error: true) }
    }
}
