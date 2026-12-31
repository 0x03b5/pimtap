#if DEBUG
import AppKit
import Carbon.HIToolbox
import SQLite3
@testable import PimTapKit

struct SmokeFailure: Error, CustomStringConvertible {
    let description: String
    init(_ name: String) { description = name }
}

@MainActor
final class NativeChecks {
    private let manager = FileManager.default
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("PimTapSmoke-" + UUID().uuidString, isDirectory: true)
    private let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private let board = NSPasteboard.withUniqueName()
    private lazy var store = PreferenceStore(directory: scratch.appendingPathComponent("Prefs", isDirectory: true))
    private lazy var launcher = PimTapController(store: store, pasteboard: board, projects: ProjectCatalog(home: scratch), faviconSupport: scratch)
    private var panel: SearchPanel { launcher.panel }
    private var field: QueryField { launcher.field }
    private var session: SearchSession { launcher.session }
    private var checks = 0
    var output: URL { project.appendingPathComponent(".build/Smoke", isDirectory: true) }
    private let hot = HotKeys()
    private var sendingFixture = false

    func check(_ condition: Bool, _ name: String) throws {
        if !condition { throw SmokeFailure(name) }
        checks += 1
        print("PASS · " + name)
        fflush(nil)
    }

    func capture(_ view: NSView, _ tag: String) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw SmokeFailure("view bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(tag + ".png"))
    }

    func eventually(_ name: String, ms: Int = 3000, _ condition: () -> Bool) async throws {
        let until = ContinuousClock.now.advanced(by: .milliseconds(ms))
        while !condition() && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(18)) }
        try check(condition(), name)
    }

    func event(_ code: UInt16, flags: NSEvent.ModifierFlags = [], chars: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                         isARepeat: false, keyCode: code)!
    }

    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ chars: String = "") {
        sendingFixture = true
        defer { sendingFixture = false }
        panel.sendEvent(event(code, flags: flags, chars: chars))
        launcher.flagsChanged([])
    }

    // Include NSApplication's key-equivalent and key-view handling. A direct
    // call to controller.handle would not detect a Tab stolen upstream.
    func tab(_ flags: NSEvent.ModifierFlags = []) {
        sendingFixture = true
        defer { sendingFixture = false }
        NSApp.sendEvent(event(48, flags: flags, chars: flags == .shift ? "\u{19}" : "\t"))
        launcher.flagsChanged([])
    }

    func type(_ value: String) throws {
        guard let editor = field.editor else { throw SmokeFailure("missing editor") }
        editor.insertText(value, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        try check(session.text == value, "committed text reaches session")
    }

    func exerciseSettings() async throws {
        let prefs = PreferenceStore(directory: scratch.appendingPathComponent("PreferencesTests", isDirectory: true))
        let manager = HotKeys()
        try check(manager.targets.isEmpty && manager.active(.launcher) == nil, "no phantom hot key on launch")
        var loginStatus = LoginItem.State.off
        let login = LoginItem(status: { loginStatus }, register: { loginStatus = .requiresApproval },
                              unregister: { loginStatus = .off }, showSystemSettings: {})
        let settings = Settings(store: prefs, keys: manager, loginItem: login)
        defer { settings.close(); manager.stop() }
        settings.panel.intercept = { _ in true }
        settings.show(.launcherShortcut, firstRun: true)
        try check(settings.candidate == .suggested, "initial candidate set before event loop")
        try await eventually("first-run settings accepts focus") { settings.panel.isKeyWindow }
        try check(settings.candidate == .suggested && manager.active(.launcher) == nil, "preview does not claim hotkey")
        try capture(settings.surface, "first-run")
        settings.select(nil)
        settings.saveKey()
        try check(!settings.isOpen && prefs.value.configured && prefs.value.shortcut == nil, "menu only saved")
        settings.show(.launcherShortcut)
        settings.recorder?.handler?()
        try check(settings.recording && !settings.hasCandidate, "recording waits for all modifiers")
        _ = settings.key(event(38, flags: [.control, .option, .shift], chars: "j"))
        try check(settings.candidate?.display == "⌃⌥⇧J" && !settings.recording, "physical key recording")
        settings.panel.resignKey()
        try check(!settings.hasCandidate && settings.candidate == nil, "resigning invalidates candidate")
        settings.show(.launcherShortcut)
        let candidate = Shortcut(code: 38, modifiers: UInt32(controlKey | optionKey | shiftKey))
        settings.select(candidate)
        settings.saveKey()
        try check(manager.active(.launcher) == candidate && prefs.value.shortcut == candidate, "settings registers and saves hot key")
        var deliveries = 0
        manager.onPress = { if $0 == .launcher { deliveries += 1 } }
        try carbonEvent(true, id: 1, signature: 0x4b41524f)
        try check(deliveries == 0, "prior application signature is ignored")
        try carbonEvent(true, id: 1)
        try carbonEvent(true, id: 1)
        try carbonEvent(false, id: 1)
        try carbonEvent(true, id: 1)
        try carbonEvent(false, id: 1)
        try check(deliveries == 2, "Carbon hot key routing suppresses repeats")
        settings.select(Shortcut(code: 8, modifiers: UInt32(cmdKey)))
        try check(!settings.hasCandidate && manager.active(.launcher) == candidate, "editing shortcut protected")
        settings.select(nil)
        settings.saveKey()
        try check(manager.active(.launcher) == nil && prefs.value.shortcut == nil, "can explicitly release hotkey")
        try carbonEvent(true, id: 1)
        try check(deliveries == 2, "old hot key events discarded after removal")
        prefs.update { $0.tabs[.chrome] = .direct; $0.bookmarks[.chrome] = .direct }
        settings.bookmarkSummary = { $0 == .chrome ? L.text("pimTapDelegate.automaticallyLoaded", 12) : "" }
        settings.browserSummary = { $0 == .chrome ? L.text("browserAutomation.allowPimtapToControlWhen", "Chrome") : "" }
        for (tag, page) in [("general", SettingsPage.general), ("files-settings", .files), ("web-settings", .browsers), ("privacy", .privacy)] {
            settings.show(page)
            try capture(settings.surface, tag)
            if page == .browsers {
                func browserPicker() throws -> NSPopUpButton {
                    guard let picker = settings.form.subviews.compactMap({ $0 as? NSPopUpButton }).first(where: {
                        $0.accessibilityLabel() == L.text("browserSettings.openWebpagesWith")
                    }) else { throw SmokeFailure("missing web browser preference") }
                    return picker
                }
                let browsers = WebBrowsers.installed()
                let picker = try browserPicker()
                try check(!browsers.isEmpty && picker.indexOfSelectedItem == 0 && picker.itemTitles == [L.text("browserSettings.useSystemDefaultBrowser")] + browsers.map(\.title)
                          && browsers.allSatisfy { $0.kind == .app && $0.refreshed() != nil }, "browser picker defaults to system and lists only installed apps")
                picker.selectItem(at: browsers.count)
                _ = picker.sendAction(picker.action, to: picker.target)
                let saved = try browserPicker()
                try check(saved.indexOfSelectedItem == browsers.count && PreferenceStore(directory: prefs.directory).value.webBrowserID == browsers.last?.bundleID,
                          "browser choice saved locally and restored by bundle identifier")
                saved.selectItem(at: 0)
                _ = saved.sendAction(saved.action, to: saved.target)
                try check(prefs.value.webBrowserID == nil, "can return to following macOS without changing its associations")
                let supported = try browserFixtures(in: scratch)
                settings.installedBrowsers = { supported }
                settings.openBrowser(.chrome)
                let buttons = settings.form.subviews.compactMap { $0 as? Button }
                try check(buttons.filter { $0.title == L.text("browserSettings.automationAccess") }.count == 1 && !buttons.contains { $0.title == "连接标签…" },
                          "the active browser shows its own automation control without extension setup")
                var opened = 0, refreshed = 0
                settings.openDiskAccess = { opened += 1; return true }
                settings.didChangeSource = { refreshed += 1 }
                buttons.first { $0.title == L.text("browserSettings.filesPermissions") }?.performClick(nil)
                settings.form.subviews.compactMap { $0 as? Button }.first { $0.title == L.text("browserSettings.fullDiskAccess") }?.handler?()
                try check(opened == 1 && refreshed == 0, "disk permission shortcut only opens the system pane on request")
                for _ in 0..<2 { settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification)) }
                try check(refreshed == 1, "returning from disk permissions refreshes sources once")
                settings.needsBookmarkAccess = { $0 == .chrome }
                settings.bookmarkSummary = { $0 == .chrome ? L.text("pimTapDelegate.localBookmarks", 0, L.text("browserAutomation.automationReturnedNoWebBookmarks")) : "" }
                settings.browserSummary = { $0 == .chrome ? L.text("browserAutomation.accessGrantedToTabsIn") : "" }
                settings.render()
                let restricted = settings.form.subviews.compactMap { $0 as? Button }
                guard let grant = restricted.first(where: { $0.title == L.text("browserSettings.allowFolder") }) else { throw SmokeFailure("missing folder permission control") }
                try check(grant.currentlySelected && grant.frame.maxY < settings.scroll.contentSize.height &&
                          restricted.filter { $0.title == L.text("browserSettings.fullDiskAccess") }.count == 1,
                          "blocked bookmark folder has a visible, separate action below Chrome")
                try capture(settings.surface, "web-folder-access")
                let root = scratch.appendingPathComponent("Google/Chrome", isDirectory: true)
                try self.manager.createDirectory(at: root, withIntermediateDirectories: true)
                settings.saveFolderAccess(scratch, browser: .chrome, support: scratch)
                try check(refreshed == 1 && prefs.value.browserFolderGrants == nil, "broader folder selection rejected")
                settings.saveFolderAccess(root, browser: .chrome, support: scratch)
                try check(refreshed == 2 && prefs.value.browserFolderGrants?[.chrome] != nil && prefs.value.bookmarkSources.isEmpty,
                          "granting the browser folder rechecks all profiles without manual sources")
            }
            if page == .general {
                try check(settings.loginSwitch.state == .off && loginStatus == .off, "login switch reads without registering")
                settings.loginSwitch.performClick(nil)
                try check(loginStatus == .requiresApproval && settings.loginSwitch.state == .on && settings.note.stringValue.contains(L.text("settings.allowPimtapInSystemSettings")),
                          "pending login approval visible with injected service")
                loginStatus = .enabled
                settings.focus()
                settings.loginSwitch.performClick(nil)
                try check(loginStatus == .off && settings.loginSwitch.state == .off, "login switch removes only this registration")
            }
            try check(settings.form.subviews.allSatisfy { $0.frame.maxX <= settings.form.bounds.maxX + 1 }, tag + " fits settings width")
        }
    }

    // Send only local Carbon events to the installed handler. No global key injection.
    func carbonEvent(_ down: Bool, id: UInt32, signature: OSType = HotKeys.signature) throws {
        var hotKey = EventHotKeyID(signature: signature, id: id)
        var event: EventRef?
        let type = UInt32(down ? kEventHotKeyPressed : kEventHotKeyReleased)
        guard CreateEvent(nil, UInt32(kEventClassKeyboard), type, GetCurrentEventTime(), 0, &event) == noErr,
              let event else { throw SmokeFailure("Carbon event creation") }
        defer { ReleaseEvent(event) }
        guard SetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID),
                                MemoryLayout<EventHotKeyID>.size, &hotKey) == noErr else { throw SmokeFailure("Carbon hotkey parameter") }
        _ = SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    func exerciseModalsAndRestore() async throws {
        launcher.run(.alias)
        guard let dialog = launcher.openDialog as? Dialog,
              let input = dialog.surface.subviews.compactMap({ $0 as? NSTextField }).first(where: \.isEditable) else {
            throw SmokeFailure("alias editor unavailable")
        }
        input.stringValue = "sumtest"
        dialog.end(true)
        try check(store.value.aliases["sumtest"] == launcher.selected?.id && panel.isKeyWindow, "alias saved and parent regained focus")
        try type("sumtest")
        try check(launcher.selected?.object.local?.bundleID == "com.apple.calculator", "alias resolves immediately")
        launcher.field.editor?.selectAll(nil)
        key(8, .command, "c")
        try check(board.string(forType: .string) == "sumtest" && panel.isKeyWindow, "text selection wins over copy path")
        launcher.endEditing()
        var confirmed = false
        launcher.confirm("操作核对", detail: "安全测试，取消为默认项。", button: "确认") { confirmed = true }
        launcher.openDialog?.sendEvent(event(48, flags: .control))
        launcher.openDialog?.sendEvent(event(124, flags: .command))
        launcher.openDialog?.sendEvent(event(36))
        try check(!confirmed && launcher.openDialog == nil && panel.isKeyWindow && session.text == "sumtest", "return cancels confirmation and restores panel")
        launcher.confirm("操作核对", detail: "合成的本机确认测试", button: "确认") { confirmed = true }
        launcher.openDialog?.sendEvent(event(48))
        launcher.openDialog?.sendEvent(event(36))
        try check(confirmed && launcher.openDialog == nil, "explicit Tab and return accept confirmation")
        guard let first = store.value.pins.first else { throw SmokeFailure("missing pin") }
        let extra = session.applications.compactMap(\.object.local).filter { $0.id != first.id }.prefix(2)
        store.update { $0.pins = [first] + Array(extra) }
        session.quick(true, last: true)
        field.stringValue = ""
        key(124)
        let id = session.results.selectedID
        let prefs = Settings(store: store, keys: hot)
        prefs.panel.intercept = { _ in true }
        launcher.settings = { page, object in prefs.show(page, object: object) }
        prefs.onClose = { [weak launcher] _ in launcher?.resume() }
        defer { launcher.settings = nil }
        key(43, .command, ",")
        try check(prefs.isOpen && launcher.suspended && !panel.isVisible && session.results.rows.isEmpty && launcher.view.preview.isHidden,
                  "settings suspends previews, search and result rows")
        prefs.close()
        try check(session.results.selectedID == id && session.results.selectedIndex == 2 && session.results.action == 1, "settings returns to same pin and action")
        launcher.showSettings(.general)
        store.update { $0.pins.removeLast() }
        prefs.close()
        try check(launcher.selected == nil && session.results.action == 0, "removed pin leaves empty selection")
        key(36)
        try check(!launcher.executing && panel.isVisible, "empty selection cannot execute")
        store.update { $0.pins = [first] }
        if CommandLine.arguments.contains("--require-spotlight") {
            try type("md")
            try await eventually("multi-result indexed fixture") { !self.session.pending && self.session.results.rows.count >= 3 }
            key(125); key(125); key(124)
            let saved = session.results.selectedID
            launcher.showSettings(.general)
            prefs.close()
            try await eventually("delayed result restores original action") {
                self.session.results.selectedID == saved && self.session.results.action == 1
            }
        }
        guard let url = WebAddress("https://fixture.invalid/report#review") else { throw SmokeFailure("fixture address") }
        func page(_ name: String) -> Item {
            let tab = Tab(browser: .chrome, session: UUID(), profile: name, window: 7, number: 42, address: url)
            return Item(.tab(tab), title: "合成网页", subtitle: name)
        }
        let work = page("工作"), personal = page("个人")
        store.update { $0.tabs = [.chrome: .direct] }
        session.demandTabs = { $0 != nil }
        try type(url.original)
        session.updateTabs([personal, work], pending: false, refresh: true)
        try check(launcher.selected == nil && session.results.numberSelectsOnly, "ambiguous address starts unselected")
        key(19, .command, "2")
        key(124)
        try check(launcher.selected?.id == work.id && session.results.action == 1, "address number selects without activation")
        key(43, .command, ",")
        try check(session.tabs.isEmpty && !panel.isVisible, "settings discards live tab snapshot")
        prefs.close()
        session.updateTabs([personal], pending: true, refresh: true)
        try check(launcher.selected == nil && !launcher.executing, "incomplete profile reply cannot substitute a page")
        session.updateTabs([work, personal], pending: false, refresh: true)
        try check(launcher.selected?.id == work.id && session.results.action == 1 && panel.isKeyWindow && field.editor != nil,
                  "tab identity, secondary action and keyboard restored together")
        key(43, .command, ",")
        prefs.close()
        session.updateTabs([personal, page("工作")], pending: false, refresh: true)
        key(36)
        try check(launcher.selected == nil && !launcher.executing && session.text == url.original,
                  "replacement profile with identical name and address cannot receive return")
        session.demandTabs = nil
        session.updateTabs([], pending: false, refresh: false)
        store.update { $0.tabs = [:] }
        try type("jsq")
        try check(session.results.selectedID == first.id, "ordinary app search after settings")
        let range = NSRange(location: 1, length: 2)
        launcher.field.editor?.setSelectedRange(range)
        launcher.showSettings(.general)
        prefs.close()
        try check(field.selection == range && session.text == "jsq", "settings restores editor selection")
        launcher.endEditing()
    }

    func exerciseAppearance() async throws {
        let original = panel.appearance
        defer {
            panel.appearance = original
            launcher.view.showDetails = false
            panel.position(mouseScreen: true, expanded: true)
            launcher.render()
        }
        panel.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(60))
        try capture(launcher.view, "dark")
        try check(launcher.view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                  "dark appearance follows AppKit")
        var compact = panel.frame
        compact.size.width = 520
        panel.setFrame(compact, display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
        try check(launcher.view.slim && launcher.view.preview.isHidden && !launcher.view.list.isHidden, "narrow layout prioritizes list")
        try capture(launcher.view, "slim")
        launcher.view.showDetails = true
        panel.contentView?.layoutSubtreeIfNeeded()
        try check(!launcher.view.preview.isHidden && launcher.view.list.isHidden, "narrow layout reveals preview")
        let before = board.changeCount
        key(18, .command, "1")
        try check(!launcher.executing && board.changeCount == before, "number cannot execute a hidden row")
        try capture(launcher.view, "slim-details")
    }

    func exerciseWarmStarts() throws {
        var samples = [Double]()
        var firstCharacters = 0
        for i in 0..<100 {
            let start = ProcessInfo.processInfo.systemUptime
            launcher.toggle()
            guard panel.isKeyWindow, let editor = field.editor, session.text.isEmpty,
                  editor.string.isEmpty, session.scope == .root else { throw SmokeFailure("clean warm start") }
            let text = i.isMultiple(of: 2) ? "计" : "j"
            editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
            if session.text == text, editor.string == text { firstCharacters += 1 }
            samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            launcher.dismiss(restore: true)
        }
        try check(firstCharacters == 100, "100 clean warm starts retain the first committed character")
        print(String(format: "Warm show to first committed character · n=100 · p95=%.2f ms", samples.sorted()[94]))
    }

    func exerciseProjects(offscreen: Bool = false) async throws {
        let originalApps = session.applications
        let originalOpen = launcher.openProject
        let originalAppearance = panel.appearance
        let apps = scratch.appendingPathComponent("Apps", isDirectory: true)
        let base = scratch.appendingPathComponent("workspace", isDirectory: true)
        func fixtureApp(_ title: String, _ id: String) throws -> Item {
            let app = apps.appendingPathComponent(title + ".app", isDirectory: true)
            let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "2026.3.2"]
            let contents = app.appendingPathComponent("Contents", isDirectory: true)
            try manager.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            guard let result = AppCatalog.application(at: app) else { throw SmokeFailure("missing project app fixture") }
            return result
        }
        let toolbox = try fixtureApp("JetBrains Toolbox", JetBrainsHistory.toolbox)
        let idea = try fixtureApp("IntelliJ IDEA", "com.jetbrains.intellij")
        let web = try fixtureApp("WebStorm", "com.jetbrains.WebStorm")
        let zed = try fixtureApp("Zed", "dev.zed.Zed")
        let code = try fixtureApp("Visual Studio Code", "com.microsoft.VSCode")
        let cursor = try fixtureApp("Cursor", "com.todesktop.230313mzl4w4u92")
        let paths = ["harbor-core", "atlas-console", "archive/atlas-console", "重庆出行", "mobile/payments-service",
                     "city-guide", "app/route-planner", "松林/图片工具", "client/skyline-workbench", "design-system"]
        func recent(_ selector: String, _ names: [String]) throws {
            let dir = scratch.appendingPathComponent("Library/Application Support/JetBrains/" + selector + "/options", isDirectory: true)
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            var xml = #"<application><component name="RecentProjectsManager"><option name="additionalInfo"><map>"#
            for (index, name) in names.enumerated() {
                try manager.createDirectory(at: base.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
                let time = Int64((Date().timeIntervalSince1970 - Double(5 + 14 * index + (selector.hasPrefix("Web") ? 6 : 0)) * 3600) * 1000)
                xml += """
                <entry key="$USER_HOME$/workspace/\(name)"><value><RecentProjectMetaInfo>
                <option name="activationTimestamp" value="\(time)"/></RecentProjectMetaInfo></value></entry>
                """
            }
            xml += "</map></option></component></application>"
            try Data(xml.utf8).write(to: dir.appendingPathComponent("recentProjects.xml"), options: .atomic)
        }
        try recent("IntelliJIdea2026.3", paths)
        try recent("WebStorm2026.3", ["atlas-console", "studio-web"])
        let codeFolder = base.appendingPathComponent("workbench/PimTap", isDirectory: true)
        try manager.createDirectory(at: codeFolder, withIntermediateDirectories: true)
        for product in ["Code", "Cursor"] {
            let directory = scratch.appendingPathComponent("Library/Application Support/" + product + "/User/globalStorage", isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            let json = try JSONSerialization.data(withJSONObject: ["entries": [["folderUri":codeFolder.absoluteString],
                ["folderUri": base.absoluteString, "remoteAuthority":"ssh-remote+fixture"]]])
            let value = String(decoding: json, as: UTF8.self).replacingOccurrences(of: "'", with: "''")
            let sql = "CREATE TABLE ItemTable(key TEXT PRIMARY KEY, value BLOB); INSERT INTO ItemTable VALUES ('history.recentlyOpenedPathsList','" + value + "')"
            guard sqlite3_open(directory.appendingPathComponent("state.vscdb").path, &database) == SQLITE_OK,
                  sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw SmokeFailure("seed Code fixture") }
        }
        session.applications += [toolbox, idea, web, zed, code, cursor]
        let oldSettings = store.value
        guard let root = DiskObject.read(apps) else { throw SmokeFailure("missing project app folder") }
        store.update { $0.addRoot(root, to: \.appRoots) }
        var opens = [(URL, URL)]()
        launcher.openProject = { project, editor in opens.append((project, editor)) }
        defer {
            launcher.dismiss(restore: true)
            session.applications = originalApps
            launcher.openProject = originalOpen
            panel.appearance = originalAppearance
            store.update { $0 = oldSettings }
        }
        panel.appearance = NSAppearance(named: .darkAqua)
        if offscreen {
            // Exercise real layout and dispatch without asking for a key window.
            // The regular smoke run below separately tests the field editor and keys.
            launcher.hasSession = true
            panel.position(mouseScreen: false, expanded: true)
            session.indexing = false
            session.start()
            guard let guideHost = toolbox.object.local else { throw SmokeFailure("no Toolbox fixture") }
            let guide = GuideRow.choices(session.applications, navigation: true)
            try check(guide.map(\.target).contains(.scope(.projects(guideHost))) && guide[1].keys == "tool  ⌃Tab" && guide[2].keys == "zed  ⌃Tab",
                      "quick guide reflects installed editors and the configured scope key")
            var guideTarget: GuideRow.Target?
            let dialog = launcher.guideDialog(guide) { guideTarget = $0 }
            guard let first = dialog.surface.subviews.compactMap({ $0 as? GuideButton }).first else { throw SmokeFailure("empty guide") }
            dialog.makeFirstResponder(first)
            _ = dialog.handleKey?(event(125))
            if CommandLine.arguments.contains("--offscreen") { try capture(dialog.surface, "guide") }
            _ = dialog.handleKey?(event(36))
            try check(guideTarget == guide[1].target && session.projects.source == nil, "guide arrow and Return select a destination, no histories preloaded")
            session.type("prj")
            try check(launcher.selected?.object.destination == .category(.recentProjects) && session.projects.source == nil,
                      "aggregate entry offers an explicit scope without reading histories")
            let captureViews = CommandLine.arguments.contains("--offscreen")
            if captureViews { field.stringValue = session.text; try capture(launcher.view, "project-entry") }
            session.enter(.category(.recentProjects))
            try await eventually("combined list loaded in memory") { !self.session.pending && self.session.results.rows.count == 14 }
            if captureViews {
                field.stringValue = session.text
                try capture(launcher.view, "all-projects")
                let list = launcher.view.list, original = list.textScale
                list.textScale = 1.35
                launcher.view.needsLayout = true
                try capture(launcher.view, "large-projects")
                try check(list.visibleTagsFit, "scaled project timestamps fit their rows")
                list.textScale = original
                launcher.view.needsLayout = true
            }
            session.type("pt")
            try await eventually("aggregate includes Code and Cursor separately") { !self.session.pending && self.session.results.rows.count == 2 }
            try check(launcher.selected == nil && session.results.numberSelectsOnly && launcher.view.list.inlineEditor && launcher.view.list.sectionCount == 0,
                      "same path across editors waits for a choice, with inline editor names")
            if captureViews { field.stringValue = session.text; try capture(launcher.view, "project-conflict") }
            _ = launcher.handle(event(36))
            try check(!launcher.executing && opens.isEmpty, "Return does not guess the editor")
            _ = launcher.handle(event(18, flags: .command, chars: "1"))
            launcher.flagsChanged([])
            try check(launcher.selected?.kind == .project && !launcher.executing, "numbering only selects ambiguous projects")
            session.type("cursor pt")
            try check(launcher.selected?.object.project?.editor.app.id == cursor.id && !session.results.numberSelectsOnly,
                      "adding an editor and initials narrows to one exact destination")
            if let selected = launcher.selected, let project = selected.object.project,
               let first = launcher.alternateEditors(for: project.target, excluding: project.editor.app).first {
                try check(first.id == code.id, "another editor that used the directory is offered first")
                let options = launcher.alternateEditors(for: project.target, excluding: project.editor.app)
                var chosen: DiskObject?
                let cancel = launcher.editorDialog(for: project.target, editors: options, switching: true) { chosen = $0 }
                cancel.makeFirstResponder(cancel.cancel)
                _ = cancel.handleKey?(event(36))
                try check(chosen == nil && opens.isEmpty, "editor chooser cannot dispatch a default target on Return")
                let picker = launcher.editorDialog(for: project.target, editors: options, switching: true) { chosen = $0 }
                picker.makeFirstResponder(picker.cancel)
                _ = picker.handleKey?(event(125))
                try check((picker.firstResponder as? GuideButton)?.toolTip?.contains(L.text("dialogs.recentlyUsed")) == true,
                          "Down selects the editor that already had this folder open")
                _ = picker.handleKey?(event(48))
                _ = picker.handleKey?(event(48, flags: .shift))
                if captureViews { try capture(picker.surface, "editor-picker") }
                _ = picker.handleKey?(event(36))
                try check(chosen == first, "Tab and Shift-Tab restore an explicit editor choice")
                launcher.execute(selected, action: .open, chosen: chosen)
                try await eventually("explicit alternate dispatch") { !self.launcher.executing }
                try check(opens.count == 1 && opens.first?.0.localPath == codeFolder.localPath && opens.first?.1.localPath == first.url.localPath,
                          "macOS receives only the chosen editor and original folder")
                opens.removeAll()
            } else { throw SmokeFailure("missing alternate editors") }
            guard let folder = DiskObject.read(codeFolder), let editor = zed.object.local,
                  let unsupported = toolbox.object.local else { throw SmokeFailure("missing live directory fixture") }
            try check(session.projects.snapshot.items.isEmpty && launcher.alternateEditors(for: folder, excluding: nil).count == 5,
                      "local folders offer compatible editors without loading an editor history")
            let refused = await launcher.open(Item(folder), with: unsupported)
            try check(!refused && opens.isEmpty, "Toolbox itself cannot receive a folder")
            let delivered = await launcher.open(Item(folder), with: editor)
            try check(delivered && opens.count == 1 && opens[0].0.localPath == codeFolder.localPath && opens[0].1 == editor.url,
                      "ordinary folder can be opened in the chosen editor without a recent record")
            opens.removeAll()
            try manager.moveItem(at: codeFolder, to: base.appendingPathComponent("previous"))
            try manager.createDirectory(at: codeFolder, withIntermediateDirectories: true)
            let replaced = await launcher.open(Item(folder), with: editor)
            try check(!replaced && opens.isEmpty, "folder replacement aborts editor handoff")
            launcher.hasSession = true
            session.start()
            session.type("tool")
            try await eventually("offscreen Toolbox preview loaded") {
                self.launcher.view.projectPreview.list.sectionCount == 2 && self.session.projects.snapshot.items.count == 12
            }
            if captureViews { field.stringValue = session.text; try capture(launcher.view, "toolbox-preview") }
            guard let scope = launcher.selected?.object.destination else { throw SmokeFailure("missing Toolbox destination") }
            session.enter(scope)
            try check(!panel.isVisible && launcher.view.back.image != nil && launcher.view.list.sectionCount == 2,
                      "project scope shows the host icon and both IDE headings without moving focus")
            if captureViews { field.stringValue = session.text; try capture(launcher.view, "toolbox-list") }
            session.type("atlas")
            try check(launcher.selected == nil && session.results.numberSelectsOnly, "Toolbox detects the same project across IDE groups")
            _ = launcher.handle(event(36))
            try check(!launcher.executing && opens.isEmpty, "Return cannot open a same-named Toolbox match")
            session.results.move(1)
            session.results.move(1)
            let beforeID = launcher.selected?.id
            session.results.chooseAction(1)
            launcher.refreshResults()
            launcher.refreshResults()
            try await eventually("two index updates retain the target and action") {
                !self.session.pending && self.launcher.selected?.id == beforeID && self.session.results.action == 1
            }
            var appScan = 0
            launcher.refreshApplicationIndex = { appScan += 1 }
            _ = launcher.handle(event(15, flags: .command, chars: "r"))
            launcher.refreshApplicationIndex = nil
            try check(appScan == 1, "refresh in a project scope requests a new application index")
            session.results.chooseAction(0)
            launcher.render()
            for width in [CGFloat(620), Style.fullSize.width] {
                launcher.view.setFrameSize(NSSize(width: width, height: Style.fullSize.height))
                launcher.view.layoutSubtreeIfNeeded()
                if captureViews { field.stringValue = session.text; try capture(launcher.view, "toolbox-filter-" + String(Int(width))) }
                try check(launcher.view.list.bounds.width > width * 0.95 && launcher.view.list.visibleTagsFit &&
                          launcher.view.list.visibleCount == 3 && launcher.view.projectPreview.isHidden,
                          "matching project paths and dates fit at width " + String(Int(width)))
            }
            launcher.runDefault()
            try await eventually("offscreen project action completed") { !self.launcher.executing }
            try check(opens.count == 1 && opens[0].0.path == base.appendingPathComponent("archive/atlas-console").path &&
                      opens[0].1.path == idea.object.local?.url.path && !launcher.hasSession,
                      "same-named project dispatched to the exact editor and directory")
            return
        }
        launcher.show()
        try type("vscode")
        tab()
        try type("pt")
        try await eventually("VS Code accepts camel case initials while loading") { self.launcher.selected?.title == "PimTap" }
        try check(session.scope.projectEditor?.id == code.id && session.results.rows.count == 1, "Code excludes remote and Cursor entries")
        try capture(launcher.view, "code-projects")
        key(31, [.command,.shift], "o")
        guard let choice = launcher.openDialog as? Dialog else { throw SmokeFailure("editor chooser missing") }
        try capture(choice.surface, "editor-picker")
        _ = choice.handleKey?(event(36))
        try check(session.text == "pt" && field.editor != nil && opens.isEmpty, "cancel editor switch returns to the same query")
        tab(.shift)
        try type("prj")
        try check(session.projects.source == nil && launcher.selected?.object.destination == .category(.recentProjects), "project command stays lazy")
        try capture(launcher.view, "project-entry")
        tab()
        try await eventually("all editor list is available") { self.session.results.rows.count == 14 }
        try capture(launcher.view, "all-projects")
        try type("pt")
        key(36)
        try check(launcher.selected == nil && !launcher.executing && session.results.rows.count == 2, "ambiguous project rejects blind Return")
        try capture(launcher.view, "project-conflict")
        key(18,.command,"1")
        try check(launcher.selected?.kind == .project && !launcher.executing, "ambiguous project number only selects")
        try type("cursor pt")
        key(31,.command,"o")
        guard let alternate = launcher.openDialog as? Dialog else { throw SmokeFailure("aggregate editor chooser missing") }
        _ = alternate.handleKey?(event(125))
        _ = alternate.handleKey?(event(36))
        try await eventually("selected alternative handled") { !self.launcher.executing && !self.panel.isVisible }
        try check(opens.count == 1 && opens[0].0.localPath == codeFolder.localPath && opens[0].1.localPath == code.object.local?.url.localPath,
                  "dialog opens the original project only in the editor chosen for this time")
        opens.removeAll()
        launcher.show()
        try type("tool")
        try await eventually("Toolbox preview loads without leaving application results") {
            self.launcher.selected?.id == toolbox.id && !self.session.projects.loading && self.session.projects.snapshot.items.count == 12
        }
        try check(session.scope == .root && launcher.view.projectPreview.active && launcher.view.preview.isHidden,
                  "recent projects replace application art only for supported tools")
        try check(launcher.view.projectPreview.list.sectionCount == 2, "preview groups by IDE")
        try capture(launcher.view, "toolbox-preview")
        tab()
        try await eventually("Tab enters aggregated project scope") { self.session.results.rows.count == 12 && self.session.scope.projectHost?.id == toolbox.id }
        try check(launcher.view.chooseProject.isHidden, "Toolbox never guesses an editor for an arbitrary folder")
        try check(launcher.view.list.sectionCount == 2 && launcher.view.list.bounds.width > launcher.view.bounds.width * 0.95 &&
                  launcher.view.projectPreview.isHidden && launcher.view.preview.isHidden, "project list uses both columns")
        try capture(launcher.view, "toolbox-list")
        launcher.flagsChanged(.command)
        try check(launcher.view.list.numberedIDs.count == 9, "only full project rows receive shortcuts")
        launcher.view.list.scrollTo(46)
        try check(launcher.view.list.numberedIDs.isEmpty, "project numbering cleared after scroll")
        launcher.flagsChanged([])
        launcher.flagsChanged(.command)
        try check(launcher.view.list.numberedIDs.first == session.results.rows[1].id, "section headers and partial rows skipped")
        launcher.flagsChanged([])
        try type("atlas")
        try check(session.results.rows.count == 3 && session.results.rows.first?.item.object.project?.editor.app.id == idea.id,
                  "same project name retains exact editor and location")
        try check(launcher.selected == nil, "Toolbox waits for explicit selection of same-name matches")
        key(125)
        key(125)
        try check(launcher.selected?.object.project?.target.url.lastPathComponent == "atlas-console", "keyboard selects archived project")
        try capture(launcher.view, "toolbox-filter")
        key(36)
        try await eventually("enter dispatches project and dismisses") { !self.panel.isVisible && opens.count == 1 }
        try check(opens[0].0.path == base.appendingPathComponent("archive/atlas-console").path && opens[0].1.path == idea.object.local?.url.path,
                  "project dispatched only to the selected IDE")
        try check(session.projects.snapshot.items.isEmpty && !launcher.view.projectPreview.active, "dismiss releases recent-project data")
        panel.appearance = NSAppearance(named: .aqua)
        launcher.show()
        try type("idea")
        key(48)
        try type("cqcx")
        try await eventually("IDE-specific scope accepts pinyin during loading") { self.launcher.selected?.title == "重庆出行" }
        try check(session.projects.snapshot.items.count == paths.count && session.results.rows.count == 1, "individual IDE excludes other histories")
        try capture(launcher.view, "idea-filter")
        key(48, .shift)
        try check(session.text == "idea" && launcher.selected?.id == idea.id && field.editor != nil, "project scope returns to same application")
        try type("tool")
        try await eventually("Toolbox preview available after changing scope") { self.session.projects.snapshot.items.count == 12 }
        guard let overview = session.projects.snapshot.items.last else { throw SmokeFailure("no preview project") }
        launcher.view.projectPreview.list.onSelect?(overview.id, false)
        try await eventually("preview click dispatches the correct project") { !self.panel.isVisible && opens.count == 2 }
        try check(opens[1].1.path == web.object.local?.url.path && opens[1].0.lastPathComponent == "studio-web", "preview uses matching IDE")
        launcher.show()
        try type("tool")
        key(48)
        try await eventually("project scope reloads") { self.session.results.rows.count == 12 }
        try type("archive")
        key(8, .command, "c")
        try await eventually("project path copies to test pasteboard") { !self.panel.isVisible }
        try check(board.string(forType: .string) == opens[0].0.path, "project copy preserves full location")
        launcher.show()
        try type("tool")
        key(48)
        try type("harbor")
        try await eventually("project before removal") { self.launcher.selected?.title == paths[0] }
        try recent("IntelliJIdea2026.3", Array(paths.dropFirst()))
        key(36)
        try await eventually("deleted history rejected") { !self.launcher.executing }
        try check(panel.isKeyWindow && session.text == "harbor" && opens.count == 2, "failure preserves query without opening a substitute")
        key(15, .command, "r")
        try await eventually("refresh drops old project") { !self.session.pending && self.session.results.rows.isEmpty }
        key(53)
        try check(session.scope == .root && launcher.selected?.id == toolbox.id, "Escape restores Toolbox search")

        try type("zed")
        guard let editor = zed.object.local, let other = idea.object.local else { throw SmokeFailure("missing editor fixtures") }
        try check(launcher.selected?.id == zed.id && launcher.view.projectPreview.expand.title == "Tab", "Zed has a visible Tab entry")
        try await eventually("Zed preview offers folder selection when history is missing") { !self.launcher.view.projectPreview.pick.isHidden }
        tab()
        try await eventually("Tab enters Zed even with no history database") {
            self.session.scope.projectEditor == editor && !self.session.pending && self.session.results.rows.isEmpty
        }
        try check(!launcher.view.chooseProject.isHidden && launcher.view.emptyButton.title == L.text("navigation.chooseFolder") &&
                  panel.firstResponder === field.editor, "empty Zed scope can open a folder without changing focus")
        try capture(launcher.view, "zed-empty")
        let manual = base.appendingPathComponent("manual folder", isDirectory: true)
        try manager.createDirectory(at: manual, withIntermediateDirectories: true)
        try type("manual")
        let picker = NSOpenPanel()
        picker.directoryURL = base
        launcher.chooseProjectFolder(using: picker)
        try await eventually("Zed opens a single-directory selection sheet") {
            self.launcher.openDialog === picker && self.launcher.suspended && picker.isVisible &&
                picker.canChooseDirectories && !picker.canChooseFiles && !picker.allowsMultipleSelection
        }
        picker.cancel(nil)
        try await eventually("cancelling the folder sheet restores the query, editor and key focus") {
            self.launcher.openDialog == nil && !self.launcher.suspended && self.panel.isKeyWindow &&
                self.field.editor != nil && self.session.text == "manual" && self.session.scope.projectEditor == editor
        }
        launcher.openChosenProject(manual, in: other)
        try check(!launcher.executing && opens.count == 2, "stale folder picker cannot switch editor")
        launcher.openChosenProject(manual, in: editor)
        try await eventually("manual project opens and dismisses") { opens.count == 3 && !self.panel.isVisible }
        try check(opens[2].0.path == manual.path && opens[2].1.path == editor.url.path && store.value.fileRoots == oldSettings.fileRoots,
                  "folder goes only to Zed without adding a search root")

        let dbURL = scratch.appendingPathComponent("Library/Application Support/Zed/db/0-stable/db.sqlite")
        try manager.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { throw SmokeFailure("create Zed fixture") }
        defer { sqlite3_close(db) }
        let setup = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE workspaces(workspace_id INTEGER PRIMARY KEY, paths TEXT, remote_connection_id INTEGER, timestamp TEXT DEFAULT CURRENT_TIMESTAMP);
            """
        let values = """
            INSERT INTO workspaces(paths, remote_connection_id) VALUES
                (?1 || '/harbor-core', 5), (?1 || '/atlas-console', NULL), (?1 || '/archive/atlas-console', NULL), (?1 || '/重庆出行', NULL);
            """
        let insert = values.replacingOccurrences(of: "?1", with: "'" + base.path.replacingOccurrences(of: "'", with: "''") + "'")
        guard sqlite3_exec(db, setup + insert, nil, nil, nil) == SQLITE_OK else { throw SmokeFailure("seed Zed fixture") }
        launcher.show()
        try type("zed")
        try await eventually("Zed preview excludes remote and JetBrains entries") {
            self.session.projects.snapshot.items.count == 3 && self.launcher.view.projectPreview.list.sectionCount == 1
        }
        try capture(launcher.view, "zed-preview")
        tab()
        try check(session.scope.projectHost == editor && launcher.view.list.sectionCount == 1, "Zed Tab keeps the Zed group")
        try type("cqcx")
        try check(session.results.rows.count == 1 && launcher.selected?.title == "重庆出行", "Zed matches pinyin initials")
        tab(.shift)
        try check(session.scope == .root && session.text == "zed" && launcher.selected?.id == zed.id, "Shift-Tab restores Zed")
        store.update { $0.keyboardNavigation = true }
        launcher.render()
        try check(!launcher.handle(event(48, chars: "\t")) && launcher.view.projectPreview.expand.title == "⌃Tab",
                  "keyboard navigation reserves plain Tab and indicates the alternate shortcut")
        tab(.control)
        try check(session.scope.projectHost == editor && field.editor != nil, "Control-Tab enters Zed in keyboard navigation mode")
        try type("archive")
        try check(session.results.rows.count == 1 && launcher.selected?.subtitle.contains("archive") == true, "folder distinguishes same-named Zed projects")
        try capture(launcher.view, "zed-list")
        key(36)
        try await eventually("Return sends the selected directory to Zed") { !self.panel.isVisible && opens.count == 4 }
        try check(opens[3].0.path == opens[0].0.path && opens[3].1.path == editor.url.path, "same directory opens with the selected editor")
        store.update { $0.keyboardNavigation = false }
        launcher.show()
        try type("zed")
        tab()
        try type("cqcx")
        try await eventually("Zed reads filter entered while loading") { self.session.results.rows.count == 1 }
        guard sqlite3_exec(db, "DELETE FROM workspaces", nil, nil, nil) == SQLITE_OK else { throw SmokeFailure("clear Zed fixture") }
        key(36)
        try await eventually("removed Zed entry stops before dispatch") { !self.launcher.executing }
        try check(panel.isKeyWindow && session.text == "cqcx" && opens.count == 4, "Zed failure retains text and focus")
        key(15, .command, "r")
        try await eventually("Zed refresh drops cleared rows") { !self.session.pending && self.session.results.rows.isEmpty }
        guard sqlite3_exec(db, insert, nil, nil, nil) == SQLITE_OK else {
            throw SmokeFailure("restore Zed fixture")
        }
        key(15, .command, "r")
        try await eventually("refresh selects first match when an empty Zed history becomes available") {
            !self.session.pending && self.launcher.selected?.title == "重庆出行"
        }
    }

    private func routeSyntheticKeys() {
        panel.intercept = { [weak self] event in
            guard let self, sendingFixture else { return true }
            return launcher.handle(event)
        }
    }

    // Use the real installed app index and window event routing, but keep
    // history pointed at the temporary home. No screenshots or external opens.
    func installedEditorKeys() async throws {
        let original = session.applications
        let settings = store.value
        defer {
            launcher.dismiss(restore: true)
            session.applications = original
            store.update { $0 = settings }
        }
        store.update { $0.searchHome = false; $0.fileRoots = [] }
        session.applications = await Task.detached { AppCatalog.load() }.value
        launcher.show()
        var installed = [("tool", JetBrainsHistory.toolbox), ("zed", "dev.zed.Zed")]
        for (word, bundle) in [("vscode", "com.microsoft.VSCode"), ("cursor", "com.todesktop.230313mzl4w4u92")] {
            if session.applications.contains(where: { $0.object.local?.bundleID == bundle }) { installed.append((word, bundle)) }
        }
        for (query, id) in installed {
            try type(query)
            try check(launcher.selected?.object.local?.bundleID == id && launcher.view.projectPreview.active &&
                      launcher.actions.contains(.projects), "installed " + query + " selected with recent projects")
            tab()
            try check(session.scope.projectHost?.bundleID == id && field.editor != nil && session.text.isEmpty,
                      "AppKit Tab enters the installed " + query + " app while history is loading")
            try type("synthetic-filter")
            try await eventually("filter remains editable for installed " + query) { !self.session.pending && self.session.text == "synthetic-filter" }
            tab(.shift)
            try check(session.scope == .root && session.text == query && launcher.selected?.object.local?.bundleID == id,
                      "AppKit Shift-Tab returns to installed " + query)
            launcher.view.projectPreview.expand.performClick(nil)
            try check(session.scope.projectHost?.bundleID == id, "preview button enters installed " + query)
            key(53)
        }
    }

    // Explicitly opt in to a counts-only read of the local JetBrains installation.
    // Never render a real project, list a path, or invoke an IDE in this check.
    func installedProjects() async throws {
        let apps = await Task.detached { AppCatalog.load() }.value
        let tools = apps.compactMap(\.object.local).filter { ProjectProvider.provider(for: $0) == .jetBrains }
        let editors = tools.filter { $0.bundleID?.lowercased() != JetBrainsHistory.toolbox }
        let q = Query("tool")
        let hits = q.ordered(apps.compactMap { q.match($0) })
        try check(hits.first?.item.object.local?.bundleID == JetBrainsHistory.toolbox, "tool selects installed Toolbox first among applications")
        let source = ProjectHistory()
        let result = await Task.detached { source.load(editors: editors, preferences: Preferences()) }.value
        print("JetBrains counts · \(result.editorCount) IDEs · \(result.items.count) projects · \(result.skipped) unavailable or outside search roots")
        try check(result.items.count > 0 && result.items.allSatisfy { $0.kind == .project }, "installed recent-projects XML parsed")
        if let first = result.items.first?.object.project {
            let current = await Task.detached { source.validate(first, preferences: Preferences()) }.value
            try check(current, "installed IDE and project identities rechecked without opening")
        }
        board.releaseGlobally()
        hot.stop()
    }

    // Real AppKit views, selection logic and dispatch with no visible window. This is
    // also runnable on a locked console. Never substitute it for the focus checks.
    func exerciseCalculation() throws {
        let previous = store.value
        defer {
            launcher.dismiss(restore: false)
            store.update { $0 = previous }
        }
        launcher.hasSession = true
        panel.position(mouseScreen: false, expanded: true)
        session.start()
        session.type("calc")
        try check(launcher.selected?.object.destination == .category(.calculator), "calculator is available without enabling direct expressions")
        session.enter(.category(.calculator))
        field.stringValue = session.text
        try capture(launcher.view, "calculation-start")
        let change = board.changeCount
        session.type("5/0")
        _ = launcher.handle(event(36))
        try check(launcher.actions.isEmpty && board.changeCount == change && launcher.hasSession,
                  "invalid expression neither copies nor closes")
        session.type("０.１＋０.２")
        field.stringValue = session.text
        try check(launcher.view.calculation.value.stringValue == "0.3" && launcher.view.list.isHidden && panel.frame.height == 346,
                  "full-width input produces a decimal answer in the compact calculation panel")
        try capture(launcher.view, "calculation")
        session.fillCalculation()
        try check(session.text == "0.3" && launcher.view.calculation.hint.stringValue.contains("⌘Z"), "fill displays the undo shortcut")
        session.undoCalculation()
        _ = launcher.handle(event(8, flags: .command, chars: "c"))
        try check(board.string(forType: .string) == "0.3" && !launcher.hasSession && launcher.view.calculation.value.stringValue.isEmpty,
                  "copy uses only the isolated pasteboard and clears the answer on close")
        launcher.hasSession = true
        store.update { $0.directCalculation = true }
        session.start()
        for value in ["2026-", "2026-12-", "12-22", "1.2.3-1", "12+"] {
            session.type(value)
            try check(launcher.view.calculation.isHidden && panel.frame.height != 346, "identifier stays in regular search")
        }
        session.type("2*(3+4)")
        _ = launcher.handle(event(24, chars: "="))
        try check(!panel.isVisible && session.text == "14" && field.stringValue == "14",
                  "answer reuse updates the field without bringing a hidden panel forward")
        _ = launcher.handle(event(6, flags: .command, chars: "z"))
        try check(!panel.isVisible && field.stringValue == "2*(3+4)", "undo keeps a hidden panel offscreen")
        try check(session.scope == .root && session.history.isEmpty && session.text == "2*(3+4)" && session.expressionBeforeFill == nil,
                  "undo of direct calculation restores the root without an extra Escape")
        _ = launcher.handle(event(36))
        try check(board.string(forType: .string) == "14" && !launcher.hasSession && !session.calculating && !panel.isVisible,
                  "Return copies a direct calculation without opening or learning a target")
    }

    func exerciseSettingsLayout() async throws {
        let local = PreferenceStore(directory: scratch.appendingPathComponent("SettingsLayout"))
        let service = LoginItem(status: { .off }, register: {}, unregister: {}, showSystemSettings: {})
        let settings = Settings(store: local, keys: hot, loginItem: service)
        let domain = "org.pimtap.LanguageTest." + UUID().uuidString
        guard let preferences = UserDefaults(suiteName: domain) else { throw SmokeFailure("language test suite") }
        defer { preferences.removePersistentDomain(forName: domain) }
        settings.languagePreference = L.Preference(defaults: preferences, domain: domain)
        settings.updates.start()
        let form = settings.form
        settings.bookmarkSummary = { _ in L.text("pimTapDelegate.automaticallyLoaded", 12) }
        settings.browserSummary = { _ in L.text("browserAutomation.accessGrantedToTabsIn") }
        settings.panel.appearance = NSAppearance(named: .aqua)
        try check(settings.tabs.options.allSatisfy { $0.focusRingType == .none },
                  "settings tabs use their own selection highlight without a system focus ring")
        for page in SettingsPage.allCases where page != .itemShortcut {
            settings.page = page
            settings.render()
            let groups = form.subviews.compactMap { $0 as? SettingsChoices }
            let buttons = form.subviews.compactMap { $0 as? Button } + groups.flatMap { $0.options }
            try check(buttons.allSatisfy { $0.focusRingType == .none } &&
                      form.subviews.compactMap { $0 as? PimTapKit.Picker }.allSatisfy { $0.focusRingType == .none } &&
                      groups.allSatisfy { $0.options.filter { $0.currentlySelected }.count == 1 },
                      page.rawValue + " custom buttons have one selection without a rectangular cell ring")
            try capture(settings.surface, "settings-" + String(describing: page))
            if page == .about || page == .privacy {
                let labels = form.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
                let available = page == .about && settings.updates.unavailable == nil
                let daily = form.subviews.compactMap { $0 as? PreferenceSwitch }.first {
                    $0.accessibilityLabel() == L.text("settings.checkDailyForUpdates")
                }
                let manual = buttons.first { $0.title == settings.updates.checkTitle }
                try check(labels.contains(L.text("settings.softwareUpdate")) == (page == .about) &&
                          (daily != nil) == available && (manual != nil) == available,
                          "Software Update belongs only to About and respects build availability")
                if let reason = settings.updates.unavailable {
                    try check(labels.contains(reason) == (page == .about), "only About explains unavailable updates")
                }
            }
            if page == .browsers { try exerciseBrowserSettings(settings) }
            try check(form.subviews.allSatisfy { $0.frame.minX >= 0 && $0.frame.maxX <= form.width && $0.frame.maxY <= form.frame.height },
                      page.rawValue + " fits the settings document")
            for control in form.subviews.compactMap({ $0 as? PreferenceSwitch }) {
                let size = control.intrinsicContentSize
                try check(control.focusRingType == .exterior && control.frame.width >= size.width && control.frame.height >= size.height &&
                          !form.subviews.contains { $0 is NSControl && $0 !== control && $0.frame.intersects(control.frame) },
                          page.rawValue + " fits the native switch without overlapping adjacent controls")
            }
        }
        try exercisePluginSettings(settings)
        settings.page = .launcherShortcut
        settings.render()
        guard let grave = form.subviews.compactMap({ $0 as? Button }).first(where: { $0.title.contains(L.text("settings.backtick")) }) else {
            throw SmokeFailure("missing Command-Grave launcher preset")
        }
        grave.performClick(nil)
        try check(settings.candidate == .commandGrave && settings.saveButton?.isEnabled == true,
                  "Command-Grave can be selected without sending a system shortcut")
        settings.recorder?.performClick(nil)
        let chord = event(UInt16(kVK_ANSI_Grave), flags: .command, chars: "`")
        try check(settings.panel.performKeyEquivalent(with: chord) && settings.candidate == .commandGrave &&
                  settings.recorder?.title == "⌘`" && !settings.recording && hot.active(.launcher) == nil,
                  "recording Command-Grave previews the same physical key without registering it")
        settings.resetCandidate()
        settings.page = .terminal
        settings.render()
        func terminalPicker(_ name: String) throws -> NSPopUpButton {
            guard let picker = form.subviews.compactMap({ $0 as? NSPopUpButton }).first(where: { $0.accessibilityLabel() == name }) else {
                throw SmokeFailure("missing terminal picker " + name)
            }
            return picker
        }
        let trigger = try terminalPicker(L.text("settings.trigger"))
        let app = try terminalPicker(L.text("preview.terminal"))
        try check(trigger.title == ">" && app.indexOfSelectedItem == TerminalApp.allCases.firstIndex(of: .ghostty), "terminal defaults to Ghostty")
        trigger.selectItem(withTitle: "$")
        trigger.sendAction(trigger.action, to: trigger.target)
        let source = try terminalPicker(L.text("settings.searchSources"))
        try check(source.isEnabled && source.title == "Bash & Zsh", "terminal searches both histories by default")
        source.selectItem(withTitle: "Zsh")
        source.sendAction(source.action, to: source.target)
        guard let toggle = form.subviews.compactMap({ $0 as? PreferenceSwitch }).first else { throw SmokeFailure("missing terminal history toggle") }
        toggle.performClick(nil)
        let disabledSource = try terminalPicker(L.text("settings.searchSources"))
        try check(!disabledSource.isEnabled, "disabling history disables source selection")
        let terminal = PreferenceStore(directory: local.directory).value.terminal
        try check(terminal.trigger == .dollar && !terminal.searchHistory && terminal.source == .zsh, "terminal settings persist immediately")
        local.update { $0.terminalSettings = nil }
        settings.tabs.options[0].performClick(nil)
        guard let language = form.subviews.compactMap({ $0 as? NSPopUpButton }).first,
              language.accessibilityLabel() == L.text("settings.language") else { throw SmokeFailure("language picker") }
        try check(language.itemTitles == ["简体中文", "English"] && language.indexOfSelectedItem == (L.language == "en" ? 1 : 0),
                  "language picker shows the active language and both native names")
        let other = L.language == "en" ? 0 : 1
        language.selectItem(at: other)
        language.sendAction(language.action, to: language.target)
        try check(L.Preference(defaults: preferences, domain: domain).selection == (other == 0 ? "zh-Hans" : "en") &&
                  settings.note.stringValue == L.text("settings.languageRestart"), "language survives reopening with a restart hint")
        language.selectItem(at: 1 - other)
        language.sendAction(language.action, to: language.target)
        try check(settings.languagePreference.selection == L.language && settings.note.stringValue == L.text("settings.languageCurrent"),
                  "restoring the active language clears the restart hint")
        let groups = form.subviews.compactMap { $0 as? SettingsChoices }
        guard let sizes = groups.first(where: { $0.layoutStyle == .previews }),
              let modes = groups.first(where: { $0.layoutStyle == .modes }),
              let navigation = form.subviews.compactMap({ $0 as? PreferenceSwitch }).first(where: { $0.accessibilityLabel() == L.text("preferenceImport.useTabForKeyboardNavigation") })
        else { throw SmokeFailure("missing general settings controls") }
        try check(form.y <= settings.scroll.contentSize.height && sizes.selectedSegment == 0 && modes.selectedSegment == 0,
                  "all general settings visible at default size")
        guard let slider = form.subviews.compactMap({ $0 as? GlassSlider }).first,
              let reset = form.subviews.compactMap({ $0 as? SettingsAction }).first(where: { $0.title == L.text("glassAppearance.reset") })
        else { throw SmokeFailure("missing glass controls") }
        slider.integerValue = 88
        slider.sendAction(slider.action, to: slider.target)
        try check(PreferenceStore(directory: local.directory).value.glassTransparency == 88 && sizes.previewGlass == .current(88),
                  "glass slider previews and saves the local preference")
        settings.panel.makeFirstResponder(slider)
        try check(!settings.key(event(124)) && settings.page == .general, "slider arrows do not change tabs")
        reset.performClick(nil)
        try check(slider.integerValue == GlassAppearance.standard && sizes.previewGlass == .current(nil) &&
                  local.value.glassTransparency == GlassAppearance.standard, "restore the default glass level")
        sizes.options[1].performClick(nil)
        modes.options[1].performClick(nil)
        try check(settings.panel.makeFirstResponder(navigation) && settings.key(event(123)) && settings.key(event(124)) &&
                  settings.panel.firstResponder === navigation && settings.page == .general,
                  "switch keeps keyboard focus without changing tabs")
        try check(settings.key(event(36)) && navigation.state == .on, "Return toggles the focused system switch")
        let saved = PreferenceStore(directory: local.directory).value
        try check(saved.expanded && saved.mode == .apps && saved.keyboardNavigation, "cards, modes and switch persist immediately")
        settings.panel.makeFirstResponder(modes.options[1])
        _ = settings.key(event(124))
        try check(settings.page == .general && local.value.mode == .files, "arrows in mode picker stay on the current tab")
        settings.panel.appearance = NSAppearance(named: .darkAqua)
        settings.render()
        try capture(settings.surface, "settings-dark")
        settings.panel.makeFirstResponder(settings.tabs.options[0])
        _ = settings.key(event(123))
        try check(settings.page == .about && settings.panel.firstResponder === settings.tabs.options.last &&
                  settings.tabs.options.filter { $0.acceptsFirstResponder }.count == 1,
                  "settings tabs wrap with arrow keys and keep focus on the selected tab")
        try capture(settings.surface, "settings-about-dark")
        settings.panel.setContentSize(NSSize(width: form.width + 48, height: 472))
        settings.render()
        try capture(settings.surface, "settings-about-narrow")
        settings.form.scrollToVisible(NSRect(x: 0, y: form.bounds.maxY - 1, width: 1, height: 1))
        try capture(settings.surface, "settings-about-updates-narrow")
        settings.form.scroll(.zero)
        try check(!settings.tabs.sidebar && settings.tabs.options.last?.currentlySelected == true &&
                  settings.panel.firstResponder === settings.tabs.options.last &&
                  settings.tabs.options.allSatisfy { settings.tabs.bounds.contains($0.frame) },
                  "About stays selected and focused in horizontal navigation")
        guard let link = form.subviews.compactMap({ $0 as? SettingsAction }).first else {
            throw SmokeFailure("missing project homepage")
        }
        var destinations: [URL] = []
        settings.openWebPage = { url, _ in
            destinations.append(url)
            throw CocoaError(.fileNoSuchFile)
        }
        try check(link.title.hasPrefix("https://") && link.accessibilityLabel() == L.text("about.openHomepage", link.title) &&
                  link.frame.maxY <= settings.scroll.contentSize.height && settings.panel.makeFirstResponder(link) &&
                  settings.key(event(36)), "Return activates the visible, labeled project homepage")
        try await eventually("a failed open keeps About visible and explains how to retry") {
            destinations.map(\.absoluteString) == [link.title] && settings.page == .about &&
            settings.note.stringValue == L.text("about.openFailed")
        }
        settings.openWebPage = { url, _ in destinations.append(url) }
        link.performClick(nil)
        try await eventually("clicking the homepage retries and clears the error") {
            destinations.map(\.absoluteString) == [link.title, link.title] && settings.note.stringValue == L.text("about.back")
        }
        settings.panel.setContentSize(Settings.defaultSize)
        settings.render()
        guard let filesTab = settings.tabs.options.first(where: { $0.title == SettingsPage.files.displayName }) else {
            throw SmokeFailure("missing Files tab")
        }
        filesTab.performClick(nil)
        try check(settings.page == .files && filesTab.currentlySelected &&
                  settings.tabs.options.filter { $0.currentlySelected }.count == 1,
                  "clicking Files selects only that tab")
        try capture(settings.surface, "settings-files-dark")
        settings.panel.selectNextKeyView(nil)
        try check(settings.panel.firstResponder !== filesTab, "Tab leaves the selected settings tab")
        settings.panel.selectPreviousKeyView(nil)
        try check((settings.panel.firstResponder === filesTab) == filesTab.canBecomeKeyView,
                  "Shift-Tab follows the system keyboard navigation preference for settings tabs")
        if settings.panel.firstResponder === filesTab { try capture(settings.surface, "settings-files-keyboard") }
        settings.panel.setContentSize(NSSize(width: Settings.defaultSize.width, height: 510))
        settings.page = .general
        settings.render()
        try check(settings.done.frame.maxY < settings.surface.bounds.height &&
                  settings.scroll.frame.maxY < settings.done.frame.minY && form.frame.height > settings.scroll.contentSize.height,
                  "short displays keep navigation and footer outside the scrolling body")

        let protected = Settings(store: PreferenceStore(directory: local.directory, readOnly: true), keys: hot, loginItem: service)
        protected.render()
        guard let choice = protected.form.subviews.compactMap({ $0 as? SettingsChoices }).first,
              let toggle = protected.form.subviews.compactMap({ $0 as? PreferenceSwitch }).last
        else { throw SmokeFailure("missing protected settings") }
        choice.options[1].performClick(nil)
        toggle.performClick(nil)
        try check(choice.selectedSegment == 0 && toggle.state == .off && protected.note.stringValue.contains(L.text("settings.settingsUnreadableOriginalFileProtected")),
                  "failed preference writes preserve the selected card and switch state")
        protected.panel.appearance = NSAppearance(named: .darkAqua)
        protected.page = .backup
        protected.render()
        let actions = protected.form.subviews.compactMap { $0 as? Button }
        try check(actions.contains { $0.title == L.text("diagnosticSettings.exportLog") && $0.isEnabled && $0.acceptsFirstResponder } &&
                  actions.contains { $0.title == L.text("diagnosticSettings.clearLog") && $0.isEnabled && $0.acceptsFirstResponder } &&
                  actions.contains { $0.title == L.text("backupSettings.exportSettings") && !$0.isEnabled },
                  "diagnostics remain accessible when preferences are protected")
        try capture(protected.surface, "diagnostics-dark")
    }

    func exercisePreferenceReview() throws {
        let local = PreferenceStore(directory: scratch.appendingPathComponent("ImportTests", isDirectory: true))
        guard let finder = AppCatalog.application(at: AppCatalog.finder) else { throw SmokeFailure("Finder not found") }
        local.update { settings in
            settings.mode = .files
            settings.editBinding(for: finder) { $0.alias = "fd" }
        }
        let settings = Settings(store: local, keys: hot)
        settings.applicationIndex = { [finder] }
        settings.page = .backup
        settings.render()
        try capture(settings.surface, "backup")
        let controls = settings.form.subviews.compactMap { $0 as? Button }
        try check(controls.contains { $0.title == L.text("backupSettings.exportSettings") && $0.isEnabled } &&
                  controls.contains { $0.title == L.text("backupSettings.restoreFromIcloud") && $0.isEnabled } &&
                  controls.contains { $0.title == L.text("backupSettings.undoImport") && !$0.isEnabled }, "backup and restore work independently of automatic backup")
        let folder = scratch.appendingPathComponent("BackupTests", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let destination = try CloudBackup(directory: folder, excluding: local.directory) { _ in true }
        local.update { $0.cloudBackup = destination }
        settings.render()
        try capture(settings.surface, "backup-enabled")
        try check(settings.form.subviews.compactMap { $0 as? Button }.contains { $0.title == L.text("backupSettings.backUpNow") && $0.isEnabled },
                  "enabled backup offers a manual snapshot")
        guard let locationToggle = settings.form.subviews.compactMap({ $0 as? PreferenceSwitch }).first else {
            throw SmokeFailure("missing backup location controls")
        }
        locationToggle.performClick(nil)
        try check(PreferenceStore(directory: local.directory).value.cloudBackup?.includeLocations == false,
                  "backup location toggle persists separately from the backup destination")
        guard let exclusionToggle = settings.form.subviews.compactMap({ $0 as? PreferenceSwitch }).last else {
            throw SmokeFailure("missing exclusion backup toggle")
        }
        try check(exclusionToggle !== locationToggle && exclusionToggle.state == .on, "new backups offer a separate exclusion switch")
        exclusionToggle.performClick(nil)
        try check(PreferenceStore(directory: local.directory).value.cloudBackup?.includeExclusions == false,
                  "exclusion toggle persists independently of search directories")
        local.update { $0.cloudBackup = nil }
        guard let disk = DiskObject.read(folder) else { throw SmokeFailure("missing folder fixture") }
        var withLocations = local.value
        withLocations.addRoot(disk, to: \.fileRoots)
        withLocations.pins = [disk]
        let backupPlan = SharedPreferences.Export(withLocations, applications: [finder], includeConfiguration: true)
        var selectedFile: SharedPreferences?
        let exporting = settings.exportReview(backupPlan) { selectedFile = $0 }
        func checks(in dialog: Dialog) -> [Check] {
            dialog.surface.subviews.compactMap { $0 as? NSScrollView }.first?.documentView?.subviews.compactMap { $0 as? Check } ?? []
        }
        let exportChoices = checks(in: exporting)
        try check(exportChoices.count == 5 && exportChoices[0].title.contains(L.text("backupLocations.searchFolder")) && exportChoices[1].title.contains(L.text("backupLocations.pinnedFolder")),
                  "manual export lists search directories and pins separately")
        exportChoices[1].performClick(nil)
        exportChoices[2].performClick(nil)
        exporting.end(true)
        try check(selectedFile?.exclusions?.map(\.kind) == [.folders], "manual export can omit only the suffix rule")
        try check(selectedFile?.locations?.map(\.kind) == [.search], "unchecked pin is omitted from the exported file")
        let mapping = settings.folderReview([backupPlan.locations[0]]) { _ in }
        try capture(mapping.surface, "backup-folders")
        try check(checks(in: mapping).first?.state == .off, "new search folders require an explicit local selection")
        mapping.end(false)
        let mapped = PreferenceImport(try backupPlan.file(including: []), local: local.value, applications: [finder],
                                      mappings: [BackupLocation.path(folder): disk])
        let importing = settings.preferenceReview(mapped)
        try capture(importing.surface, "backup-locations")
        let imports = checks(in: importing)
        try check(imports.count == 2 && imports[0].state == .on && imports[1].state == .off,
                  "confirmed directory is checked while the pin requires review")
        imports[1].performClick(nil)
        importing.end(true)
        try check(local.value.fileRoots == [folder] && local.value.pins.map(\.id) == [disk.id], "review submits directory and pin together")
        settings.undoImport()
        try check(local.value.fileRoots.isEmpty && local.value.pins.isEmpty, "undo removes the imported directory and pin together")
        let fileKey = Shortcut(code: 37, modifiers: UInt32(controlKey | optionKey | shiftKey))
        let fileTarget = HotTarget.item(disk.id)
        let error = hot.replace(fileTarget, with: fileKey) {
            local.update { prefs in
                prefs.addRoot(disk, to: \.fileRoots)
                prefs.pins = [disk]
                prefs.editBinding(for: Item(disk)) { $0.shortcut = fileKey }
            }
        }
        try check(error == nil && hot.active(fileTarget) == fileKey, "folder shortcut initially active")
        var excluded = Preferences()
        excluded.excludedPaths = [folder]
        excluded.excludedSuffixes = "tmp,log"
        excluded.excludedFolders = "build"
        let exclusionFile = try SharedPreferences.Export(excluded, applications: [], includeConfiguration: true).file(including: [])
        let exclusionPlan = PreferenceImport(exclusionFile, local: local.value, applications: [finder])
        let excluding = settings.preferenceReview(exclusionPlan)
        let choicesForExclusions = checks(in: excluding)
        try check(choicesForExclusions.count == 4 && choicesForExclusions.allSatisfy { $0.state == .off },
                  "exclude directories and both rule fields are opt-in")
        choicesForExclusions[0].performClick(nil)
        excluding.end(true)
        try capture(excluding.surface, "backup-exclusions")
        try check(excluding.ok.title == L.text("preferenceTransfer.confirm") && local.value.pins == [disk], "excluding a pin requires another confirmation")
        excluding.end(true)
        try check(local.value.pins.isEmpty && local.value.excludedPaths.map(\.localPath) == [folder.localPath] && !local.value.filePolicy.allowed(folder, folder: true), "explicit confirmation applies exclusion and cleans up the pin")
        try check(hot.active(fileTarget) == nil, "confirmed exclusion releases the folder shortcut")
        settings.undoImport()
        try check(local.value.excludedPaths.isEmpty && local.value.pins == [disk], "undo restores a pin removed by exclusion")
        try check(hot.active(fileTarget) == fileKey, "undo re-registers the verified folder shortcut")
        _ = hot.replace(fileTarget, with: nil)
        local.update { $0.fileRoots = [] }
        var source = local.value
        source.shortcut = Shortcut(code: 38, modifiers: UInt32(controlKey | optionKey | shiftKey))
        source.editBinding(for: finder) { $0.shortcut = Shortcut(code: 40, modifiers: UInt32(controlKey | optionKey | shiftKey)) }
        let full = SharedPreferences.Export(source, applications: [finder], includeConfiguration: true)
        let transfer = PreferenceImport(try full.file(including: IndexSet(full.rows.indices)), local: local.value, applications: [finder])
        try check(transfer.changes.count == 2 && transfer.changes.allSatisfy { !$0.selectedByDefault }, "shortcut migration requires explicit opt-in")
        let keys = HotKeys()
        defer { keys.stop() }
        let previous = local.value.configured
        let receipt = try transfer.apply(IndexSet(transfer.changes.indices), in: local, applications: [finder], keys: keys)
        try check(keys.active(.launcher) == source.shortcut && keys.active(.item(finder.id)) == source.bindings.first?.shortcut && local.value.configured,
                  "both imported shortcuts are registered with Carbon")
        let spare = Shortcut(code: 37, modifiers: UInt32(controlKey | optionKey | shiftKey))
        var attempted = false
        let failure = keys.replace([(.launcher, spare), (.item(finder.id), nil)]) { attempted = true; return false }
        try check(attempted && failure != nil && keys.active(.launcher) == source.shortcut && keys.active(.item(finder.id)) == source.bindings.first?.shortcut,
                  "failed multi-key commit keeps previous registrations")
        try receipt.undo(in: local, applications: [finder], keys: keys)
        try check(keys.targets.isEmpty && local.value.shortcut == nil && local.value.configured == previous && local.value.bindings.first?.alias == "fd",
                  "undo releases both registrations and preserves the existing alias")
        settings.page = .privacy
        settings.render()
        try capture(settings.surface, "privacy")
        let package = SharedPreferences(portableSchema: 1, expanded: true, keyboardNavigation: true,
                                       applications: [.init(bundleID: "com.apple.finder", alias: "home"), .init(bundleID: "demo.Missing", alias: "notes")])
        let plan = PreferenceImport(package, local: local.value, applications: [finder])
        let cancel = settings.preferenceReview(plan)
        try check(!cancel.defaultOK && !cancel.ok.isEnabled, "import preserves existing preferences and defaults to cancel")
        cancel.end(false)
        try check(!local.value.expanded && local.value.aliases["fd"] == finder.id, "cancel import leaves this Mac unchanged")
        let review = settings.preferenceReview(plan)
        guard let rows = review.surface.subviews.compactMap({ $0 as? NSScrollView }).first?.documentView as? SettingsForm else {
            throw SmokeFailure("preference review missing")
        }
        let choices = rows.subviews.compactMap { $0 as? Check }
        try check(choices.count == 3 && choices[2].state == .off && plan.skipped.count == 1, "occupied app alias unchecked and missing app skipped")
        try check(choices.allSatisfy { $0.state == .off }, "local keyboard and layout defaults remain unchecked")
        review.makeFirstResponder(review.cancel)
        review.sendEvent(event(125))
        try check(review.firstResponder === choices[0], "arrows focus import checkboxes without system keyboard navigation")
        review.sendEvent(event(36))
        try check(review.ok.isEnabled && settings.lastImport == nil, "Return on checkbox selects without immediately applying")
        try capture(review.surface, "transfer")
        review.sendEvent(event(124))
        review.sendEvent(event(36))
        try check(settings.lastImport?.changes.count == 1 && local.value.expanded && !local.value.keyboardNavigation && local.value.mode == .files,
                  "only the checked preference is applied")
        settings.undoImport()
        try check(!local.value.expanded && settings.lastImport == nil && local.value.aliases["fd"] == finder.id,
                  "single-use undo keeps local aliases")
        let preview = SharedPreferences.Export(local.value, applications: [finder])
        var exported: SharedPreferences?
        let export = settings.exportReview(preview) { exported = $0 }
        guard let table = export.surface.subviews.compactMap({ $0 as? NSScrollView }).first?.documentView,
              let checkbox = table.subviews.compactMap({ $0 as? Check }).first else { throw SmokeFailure("missing export alias") }
        try capture(export.surface, "export")
        checkbox.performClick(nil)
        export.end(true)
        try check(exported?.applications.isEmpty == true && local.value.aliases["fd"] == finder.id,
                  "deselecting an export alias leaves it on this Mac")
        settings.lastImport = try plan.apply(IndexSet(integer: 0), in: local, applications: [finder])
        // A picker exists before its first appearance and during dismissal.
        // Simulate that interval without displaying a system file dialog.
        let privacySegment = settings.tabs.selectedSegment
        // On headless Intel runners the XPC file-panel service can return nil
        // even for AppKit's non-optional initializers, silently ending iteration.
        let useFixtures = ProcessInfo.processInfo.environment["PIMTAP_TEST_FIXTURE_PANELS"] == "1"
        let beforePickers = self.checks
        for opening in [true, false] {
            let picker: NSPanel
            if useFixtures {
                picker = NSPanel(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
                picker.title = opening ? "Open" : "Save"
            } else {
                picker = opening ? NSOpenPanel() : NSSavePanel()
            }
            settings.preferencePicker = picker
            settings.undoImport()
            try check(settings.lastImport != nil && local.value.expanded, "a pending file panel blocks undo")
            settings.show(.launcherShortcut)
            settings.focus()
            try check(settings.page == .privacy && !settings.panel.isVisible && !picker.isVisible,
                      "menu and shortcut keep the pending file panel in control")
            settings.tabs.selectedSegment = 0
            settings.switchTab()
            _ = settings.key(event(53))
            try check(settings.presentedDialog === picker && settings.page == .privacy && settings.tabs.selectedSegment == privacySegment,
                      "parent navigation and Escape cannot dismiss a pending file panel")
            settings.preferencePicker = nil
        }
        guard self.checks == beforePickers + 6 else { throw SmokeFailure("incomplete file panel checks") }
        settings.applicationIndex = { nil }
        settings.undoImport()
        try check(settings.lastImport != nil && local.value.expanded, "scanner busy keeps undo available")
        local.update { $0.expanded = false }
        settings.applicationIndex = { [finder] }
        settings.undoImport()
        try check(settings.lastImport == nil && settings.note.stringValue.contains(L.text("preferenceTransfer.appsOrPreferencesChangedUndo")) && !local.value.expanded,
                  "stale undo expires without overwriting the latest choices")
        settings.resolve = { target in target.id == finder.id ? finder : nil }
        local.update { $0.editBinding(for: finder) { $0.shortcut = .suggested } }
        settings.page = .bindings
        settings.render()
        try capture(settings.surface, "binding-settings")
        let pending = settings.removalDialog(local.value.bindings[0])
        let editor = AliasEditor(finder, store: local) { true }
        try check(editor.input.stringValue == "fd", "binding editor displays the current alias")
        for bad in [" /path", "https://example.invalid", ",example", "abc\u{202e}", "～／目录"] {
            editor.input.stringValue = bad
            editor.dialog.end(true)
            try check(local.value.aliases["fd"] == finder.id, "invalid alias cannot replace an existing binding")
        }
        editor.input.stringValue = "  访达测试 "
        editor.dialog.end(true)
        pending.end(true)
        try check(local.value.aliases["访达测试"] == finder.id && local.value.bindings.first?.shortcut == .suggested,
                  "a pending removal cannot delete a newly edited alias or its shortcut")
        let reset = AliasEditor(finder, store: local) { true }
        reset.input.stringValue = ""
        reset.dialog.end(true)
        try check(local.value.aliases.isEmpty && local.value.bindings.first?.shortcut == .suggested,
                  "clearing the alias leaves its object shortcut intact")
        let cancelDelete = settings.removalDialog(local.value.bindings[0])
        _ = cancelDelete.intercept?(event(36))
        try check(!local.value.bindings.isEmpty, "blind Return cancels removal")
        let confirmDelete = settings.removalDialog(local.value.bindings[0])
        confirmDelete.makeFirstResponder(confirmDelete.cancel)
        confirmDelete.sendEvent(event(48, chars: "\t"))
        confirmDelete.sendEvent(event(36))
        try check(local.value.bindings.isEmpty, "only explicit removal drops the entire binding")
    }

    private func exerciseBrowserRows() async throws {
        let original = store.value
        defer {
            launcher.dismiss(restore: false)
            session.demandTabs = nil
            store.update { $0 = original }
        }
        guard let url = WebAddress("https://gitlab.example.org/"), let docs = WebAddress("https://docs.example.org/gitlab.") else {
            throw SmokeFailure("fixture addresses")
        }
        let profile = scratch.appendingPathComponent("Google/Chrome/Default", isDirectory: true)
        try manager.createDirectory(at: profile, withIntermediateDirectories: true)
        let image = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: rect).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 16, dy: 16)).fill()
            return true
        }
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw SmokeFailure("fixture favicon")
        }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE icon_mapping(page_url TEXT, icon_id INTEGER);
            CREATE TABLE favicon_bitmaps(icon_id INTEGER, width INTEGER, last_updated INTEGER, image_data BLOB);
            INSERT INTO icon_mapping VALUES ('https://gitlab.example.org/', 1);
            INSERT INTO favicon_bitmaps VALUES (1, 64, 1, X'\(png.map { String(format: "%02x", $0) }.joined())');
            """
        guard sqlite3_open(profile.appendingPathComponent("Favicons").path, &db) == SQLITE_OK,
              sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw SmokeFailure("seed browser icon cache") }
        store.update { $0.tabs = [.chrome: .direct]; $0.bookmarks = [.chrome: .direct]; $0.fileRoots = [] }
        launcher.hasSession = true
        panel.position(mouseScreen: false, expanded: true)
        session.start()
        session.demandTabs = { $0 != nil }
        field.stringValue = "gitlab."
        session.type(field.stringValue)
        let tabs = [url, docs].enumerated().map { number, address in
            let tab = Tab(browser: .chrome, session: UUID(), profile: "普通窗口", window: 7, number: number, address: address)
            return Item(.tab(tab), title: number == 0 ? "GitLab · 项目" : "开发文档", subtitle: "Chrome · 窗口 7 · " + address.host,
                        alternatives: [address.host], keywords: [address.original])
        }
        let mark = Bookmark(browser: .chrome, sourceID: UUID(), profile: "工作", key: "1", folder: "开发", address: url)
        let saved = Item(.bookmark(mark), title: "GitLab", subtitle: "Chrome · 工作 · " + url.host)
        session.updateTabs([], liveBookmarks: [saved], pending: true, refresh: true)
        session.updateTabs(tabs, liveBookmarks: [saved], pending: false, refresh: true)
        try check(session.results.rows.map(\.item.kind) == [.tab, .tab, .bookmark] && launcher.selected?.id == tabs[0].id,
                  "later tabs precede a saved copy without hiding the bookmark")
        let fallback = Icons.shared.browserIcon(.chrome)
        try check(fallback.size.width > 0 && fallback.size.height > 0, "browser badge available before favicon delivery")
        try await eventually("visible tab favicon delivered to preview") {
            self.launcher.view.preview.imageView.image !== fallback
        }
        let icon = launcher.view.preview.imageView.image
        let rowIcons = launcher.view.list.documentView?.subviews.flatMap { $0.subviews.compactMap { ($0 as? NSImageView)?.image } } ?? []
        try check(icon?.isTemplate == false && icon?.tiffRepresentation != nil && rowIcons.contains { $0 === icon } &&
                  rowIcons.contains { $0 === fallback }, "native cached favicon shared by preview and list, browser icon on miss")
        try capture(launcher.view, "browser-results")
        launcher.view.list.tabIcons?.clear()
        session.type("gitlab.ex")
        session.results.move(1)
        launcher.render()
        try await Task.sleep(for: .milliseconds(100))
        try check(launcher.selected?.kind == .bookmark && launcher.view.preview.imageView.image?.isTemplate == true,
                  "a late favicon cannot replace the selected bookmark artwork")
    }

    private func exerciseWebOpening() async throws {
        let original = store.value
        let oldOpen = launcher.openWebPage
        let previous = session.browserApps
        defer {
            launcher.dismiss(restore: false)
            launcher.validateBookmark = nil
            launcher.openWebPage = oldOpen
            session.browserApps = previous
            session.bookmarks = []
            store.update { $0 = original }
        }
        let browsers = WebBrowsers.installed()
        guard let first = browsers.first, let other = browsers.last, let id = other.bundleID,
              let url = WebAddress("http://gitlab.example.org/work?view=1#review") else { throw SmokeFailure("browser fixtures") }
        let mark = Bookmark(browser: .chrome, sourceID: UUID(), profile: "工作", key: "sample", folder: "工作", address: url)
        let saved = Item(.bookmark(mark), title: "GitLab", subtitle: "Chrome")
        var opens = [(URL, URL?)]()
        launcher.openWebPage = { opens.append(($0, $1)) }
        launcher.validateBookmark = { $0.id == saved.id }
        store.update { $0.bookmarks = [.chrome: .direct]; $0.webBrowserID = nil; $0.fileRoots = [] }
        session.browserApps = browsers
        session.bookmarks = [saved]
        func selectBookmark() async throws {
            launcher.hasSession = true
            session.start()
            session.type("gitlab")
            try await eventually("HTTP bookmark selected") { self.launcher.selected?.id == saved.id }
        }
        try await selectBookmark()
        launcher.runDefault()
        try check(launcher.openDialog == nil, "Return on HTTP bookmark skips browser confirmation")
        try await eventually("system default receives the unchanged bookmark once") {
            !self.launcher.hasSession && opens.count == 1 && opens[0].0 == url.url && opens[0].1 == nil
        }
        store.update { $0.webBrowserID = id }
        try await selectBookmark()
        launcher.runDefault()
        try await eventually("browser preference overrides bookmark source") { opens.count == 2 && opens.last?.1 == other.url }
        try await selectBookmark()
        launcher.execute(saved, action: .open, chosen: first)
        try await eventually("one-time choice takes precedence without a second dialog") { opens.count == 3 && opens.last?.1 == first.url }
        try check(store.value.webBrowserID == id, "one-time browser choice leaves the preference untouched")
        launcher.hasSession = true
        session.start()
        session.type("https://another.example.org/")
        try check(launcher.selected?.kind == .address && launcher.selected?.title == other.title, "new URL defaults to the preferred browser")
        launcher.runDefault()
        try await eventually("new address opens directly") { opens.count == 4 && opens.last?.1 == other.url }
        store.update { $0.webBrowserID = "invalid.uninstalled.browser" }
        try await selectBookmark()
        launcher.runDefault()
        try await eventually("missing saved browser falls back to the system") { opens.count == 5 && opens.last?.1 == nil }
        try await selectBookmark()
        launcher.validateBookmark = { _ in false }
        launcher.runDefault()
        try await eventually("revoked bookmark stops before dispatch") { !self.launcher.executing }
        try check(opens.count == 5 && launcher.hasSession && launcher.openDialog == nil, "invalid bookmark cannot open a page")
    }

    private func exercisePartialTabs() throws {
        let original = store.value
        defer {
            launcher.dismiss(restore: false)
            session.demandTabs = nil
            store.update { $0 = original }
        }
        guard let url = WebAddress("https://fixture.invalid/partial") else { throw SmokeFailure("fixture address") }
        let tab = Tab(browser: .chrome, session: UUID(), profile: "个人", window: 9, number: 77, address: url)
        let row = Item(.tab(tab), title: "合成网页", subtitle: tab.profile)
        store.update { $0.tabs = [.chrome: .direct] }
        session.demandTabs = { $0 != nil }
        launcher.show()
        try type(url.original)
        session.updateTabs([row], pending: true, refresh: true)
        key(36)
        try check(launcher.hasSession && launcher.selected == nil && !launcher.executing,
                  "Return waits for the other profile's snapshot")
        session.updateTabs([row], pending: false, partial: true, refresh: true)
        key(36)
        try check(launcher.selected == nil && !launcher.executing && launcher.view.help.stringValue.contains(L.text("navigation.someTabsOnlySelectR")),
                  "one visible match from a partial snapshot cannot receive Return")
        key(18, .command, "1")
        key(18, .command, "1")
        try check(launcher.selected?.id == row.id && !launcher.executing && launcher.hasSession,
                  "even repeated Command-1 only selects a partial address match")
        session.updateTabs([], pending: false, refresh: true)
        key(36)
        try check(launcher.selected == nil && !launcher.executing && session.text == url.original,
                  "revocation removes the chosen target without redirecting Return")
    }

    private func exercisePanelMask() throws {
        guard let glass = panel.contentView as? NSVisualEffectView, let mask = glass.maskImage,
              let layer = glass.layer, layer.masksToBounds, layer.cornerRadius == mask.capInsets.left else {
            throw SmokeFailure("material and subviews must share a rounded outline")
        }
        for height in [Style.headingHeight, 346, Style.fullSize.height] {
            let width = Int(Style.fullSize.width), height = Int(height)
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw SmokeFailure("mask bitmap") }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            mask.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
            NSGraphicsContext.restoreGraphicsState()
            func alpha(_ x: Int, _ y: Int) -> CGFloat? { bitmap.colorAt(x: x, y: y)?.alphaComponent }
            try check([0, width - 1].allSatisfy { x in [0, height - 1].allSatisfy { alpha(x, $0) == 0 } } &&
                      alpha(width / 2, height / 2) == 1 && alpha(19, 0) == 1 &&
                      alpha(width / 2, height - Int(Style.headingHeight / 2)) == 1,
                      "full blur coverage behind the query and results at height \(height)")
        }
    }

    private func exerciseFocusLoss() async throws {
        let other = KeyPanel(title: "Focus fixture", size: NSSize(width: 140, height: 60))
        defer { other.orderOut(nil) }
        launcher.show()
        try await eventually("launcher has key focus before transfer") { self.panel.isKeyWindow }
        try type("gitlab.")
        panel.makeFirstResponder(nil)
        try check(launcher.hasSession && panel.isKeyWindow, "leaving only the field keeps the panel open")
        other.makeKeyAndOrderFront(nil)
        try await eventually("another window takes focus and the launcher clears without Escape") {
            other.isKeyWindow && !self.panel.isVisible && !self.launcher.hasSession && self.session.text.isEmpty
        }
    }

    func reopen() async throws {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer {
            launcher.dismiss(restore: false)
            board.releaseGlobally()
            try? manager.removeItem(at: scratch)
        }
        let (url, id) = try ProjectReceiver.make(in: scratch, regular: true)
        guard let root = DiskObject.read(scratch), let item = AppCatalog.application(at: url) else {
            throw SmokeFailure("missing receiver app")
        }
        store.update { $0.searchHome = false; $0.addRoot(root, to: \.appRoots) }
        session.applications = [item]
        session.indexing = false
        routeSyntheticKeys()
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--minimize-window"]
        config.addsToRecentItems = false
        let receiver = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        defer { receiver.terminate() }
        try await eventually("receiver minimized its only window") {
            self.manager.fileExists(atPath: self.scratch.appendingPathComponent("minimized").path)
        }
        func switchToReceiver() throws {
            launcher.show()
            try type("receiver")
            try check(launcher.selected?.id == item.id && launcher.actions.first == .activate, "Return will switch to running receiver")
            key(36)
        }
        try switchToReceiver()
        try await eventually("Return restores the original key window from the Dock") {
            !self.panel.isVisible && NSWorkspace.shared.frontmostApplication == receiver &&
                self.manager.fileExists(atPath: self.scratch.appendingPathComponent("restored").path)
        }
        receiver.hide()
        try await eventually("receiver is hidden in the background") { receiver.isHidden && !receiver.isActive }
        try switchToReceiver()
        try await eventually("Return brings the hidden receiver to the foreground") {
            !self.panel.isVisible && !receiver.isHidden && NSWorkspace.shared.frontmostApplication == receiver
        }
        try check(NSRunningApplication.runningApplications(withBundleIdentifier: id) == [receiver], "only one receiver instance")
    }

    private func exerciseQuitApps() async throws {
        let (url, id) = try ProjectReceiver.make(in: scratch, regular: true)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.createsNewApplicationInstance = true
        config.addsToRecentItems = false
        let first = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        let second = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        let original = session.runningApps
        // LaunchServices can move focus while the temporary apps finish launching.
        let wasPinned = launcher.pinned
        launcher.pinned = true
        defer {
            launcher.dismiss(restore: false)
            launcher.pinned = wasPinned
            session.runningApps = original
        }
        session.runningApps = {
            RunningApp.list().filter { $0.object.runningApp?.bundleID == id && $0.object.runningApp?.url.localPath == url.localPath }
        }
        try await eventually("two disposable instances are available") { self.session.runningApps().count == 2 }
        launcher.show()
        try type("kill")
        try check(launcher.view.projectPreview.active && session.runningPreview.rows.count == 2, "kill previews both instances")
        try capture(launcher.view, "quit-entry")
        guard let target = session.runningPreview.rows.last else { throw SmokeFailure("missing preview instance") }
        launcher.view.projectPreview.list.onSelect?(target.id, false)
        try check(session.scope.inQuitApps && launcher.selected?.id == target.id && launcher.openDialog == nil,
                  "preview click only selects the requested instance")
        key(53)
        tab()
        try check(session.scope.inQuitApps && field.editor?.string == "" && launcher.actions.first == .quit,
                  "Tab enters the running application list")
        try await Task.sleep(for: .milliseconds(1100))
        try capture(launcher.view, "quit-apps")
        for (app, force) in [(first, false), (second, true)] {
            panel.focus()
            try type(String(app.processIdentifier))
            try check(launcher.selected?.object.runningApp?.resolve() == app && app.bundleIdentifier == id,
                      "PID selects only the designated temporary instance")
            if force { key(124) }
            key(36)
            guard let dialog = launcher.openDialog as? Dialog else { throw SmokeFailure("missing quit confirmation") }
            try check(dialog.firstResponder === dialog.cancel && dialog.ok.title == (force ? L.text("execution.forceQuit") : L.text("execution.quitApp")),
                      "quit confirmation defaults to cancel")
            dialog.sendEvent(event(36))
            try check(launcher.openDialog == nil && !app.isTerminated, "Return on cancel leaves the app running")
            key(36)
            launcher.openDialog?.sendEvent(event(48))
            launcher.openDialog?.sendEvent(event(36))
            try await eventually(force ? "force quit reached the remaining instance" : "normal quit reached the selected instance") { app.isTerminated }
            if !force { try check(!second.isTerminated, "other instance of the same bundle stayed open") }
            session.runningAppsChanged()
            try check(launcher.selected == nil && launcher.actions.isEmpty, "termination clears the selected instance")
        }
        key(53)
        try check(session.scope == .root && session.text == "kill", "Escape restores the command")
    }

    private func exerciseTerminal() async throws {
        let original = launcher.runTerminal
        let saved = store.value.terminalSettings
        let home = session.historyHome
        let wasPinned = launcher.pinned
        launcher.pinned = true
        defer {
            launcher.pinned = wasPinned
            launcher.dismiss(restore: false)
            launcher.runTerminal = original
            session.historyHome = home
            store.update { $0.terminalSettings = saved }
        }
        session.historyHome = scratch
        try Data("echo '你好' | cat\npwd\n".utf8).write(to: scratch.appendingPathComponent(".zsh_history"))
        store.update { $0.terminalSettings = nil }
        var calls = [String]()
        launcher.runTerminal = { app, text in
            calls.append(app.rawValue + " " + text)
            if calls.count == 1 { throw TerminalApp.Failure.denied }
        }
        launcher.show()
        try type(">")
        try await eventually("terminal history loads in isolation") { !self.session.pending && self.session.results.rows.count == 2 }
        key(36)
        try check(calls.isEmpty && launcher.selected == nil, "bare trigger does not run a history item")
        try type("> pwd")
        board.clearContents()
        board.setString("echo first\necho second", forType: .string)
        key(9, .command, "v")
        key(36)
        try check(launcher.selected == nil && !launcher.executing && session.text == "> pwd", "rejected multiline paste disarms the old command")
        try type("> echo")
        try await eventually("command precedes matching shell history") { !self.session.pending && self.session.results.rows.count == 2 }
        key(125)
        try await Task.sleep(for: .milliseconds(100))
        try capture(launcher.view, "terminal-command")
        tab()
        try check(field.editor?.string == "> echo '你好' | cat" && calls.isEmpty, "Tab fills a command without running it")
        key(36)
        try await eventually("denied command keeps input") { !self.launcher.executing && self.launcher.hasSession && calls.count == 1 }
        try check(launcher.view.toast.stringValue == TerminalApp.Failure.denied.displayName, "automation rejection is actionable")
        let report = scratch.appendingPathComponent("terminal-diagnostics.txt")
        try await store.diagnostics.export(to: report, excluding: store.directory)
        let log = try String(contentsOf: report, encoding: .utf8)
        try check(log.contains("ERROR terminalDenied") && !log.contains("echo") && !log.contains("你好") && !log.contains(scratch.path),
                  "terminal denial reaches diagnostics without command text or history paths")
        launcher.pinned = false
        key(36)
        key(36)
        try await eventually("explicit retry closes the launcher") { !self.launcher.hasSession }
        try check(calls == Array(repeating: "Ghostty echo '你好' | cat", count: 2), "dispatch preserves shell text and suppresses duplicate Return")
        launcher.show()
        try type("> echo $HOME")
        key(8, .command, "c")
        try check(board.string(forType: .string) == "echo $HOME" && !launcher.hasSession && calls.count == 2,
                  "copy omits the trigger and never dispatches")
    }

    /// Uses the app's own field editor, key routing and temporary pasteboard.
    /// This does not assert that macOS assigned foreground focus to our app.
    private func exerciseDiagnosticRoutes() async throws {
        let directory = scratch.appendingPathComponent("Diagnostics")
        let log = DiagnosticLog(directory: directory)
        let local = PreferenceStore(directory: scratch.appendingPathComponent("Unreadable"), readOnly: true, diagnostics: log)
        let settings = Settings(store: local, keys: hot)
        defer { settings.close() }
        settings.show(.backup)
        let actions = settings.form.subviews.compactMap { $0 as? Button }
        guard let clear = actions.first(where: { $0.title == L.text("diagnosticSettings.clearLog") }),
              let export = actions.first(where: { $0.title == L.text("diagnosticSettings.exportLog") }) else { throw SmokeFailure("missing diagnostics") }
        let file = directory.appendingPathComponent("events.json")
        log.flush()
        settings.panel.makeFirstResponder(clear)
        for key: UInt16 in [53, 36] {
            settings.panel.sendEvent(event(36))
            guard let dialog = settings.helpDialog else { throw SmokeFailure("missing clear confirmation") }
            try check(dialog.firstResponder === dialog.cancel, "clearing diagnostics defaults to Cancel")
            dialog.sendEvent(event(key))
            try check(settings.presentedDialog == nil && settings.panel.firstResponder === clear && manager.fileExists(atPath: file.path),
                      "Escape or default Return preserves the log and restores focus")
        }
        export.performClick(nil)
        guard let picker = settings.preferencePicker as? NSSavePanel else { throw SmokeFailure("missing diagnostic save panel") }
        try check(picker.nameFieldStringValue.hasSuffix(".txt"), "diagnostic export uses a text file")
        guard let include = picker.accessoryView as? Check else { throw SmokeFailure("missing crash stack choice") }
        try check(include.state == .off && include.acceptsFirstResponder, "crash stacks require an explicit choice")
        include.performClick(nil)
        try check(include.state == .on, "user can opt in for this export")
        picker.cancel(nil)
        try await eventually("cancelling export leaves the local log intact") {
            settings.presentedDialog == nil && self.manager.fileExists(atPath: file.path)
        }
        export.performClick(nil)
        guard let next = settings.preferencePicker as? NSSavePanel else { throw SmokeFailure("missing second diagnostic save panel") }
        try check((next.accessoryView as? Check)?.state == .off, "new export does not inherit consent")
        next.cancel(nil)
        try await eventually("dismiss second diagnostic export") {
            settings.presentedDialog == nil && settings.panel.attachedSheet == nil
        }
        guard let currentClear = settings.form.subviews.compactMap({ $0 as? Button }).first(where: { $0.title == L.text("diagnosticSettings.clearLog") }) else {
            throw SmokeFailure("missing clear action after closing the save panel")
        }
        currentClear.performClick(nil)
        guard let confirmation = settings.helpDialog else { throw SmokeFailure("missing clear confirmation after export") }
        confirmation.sendEvent(event(124))
        confirmation.sendEvent(event(36))
        try await eventually("explicit clear removes only the local diagnostic log") {
            settings.presentedDialog == nil && !self.manager.fileExists(atPath: file.path)
        }
    }

    func routes() async throws {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        try manager.createDirectory(at: output, withIntermediateDirectories: true)
        defer {
            launcher.dismiss(restore: false)
            board.releaseGlobally()
            try? manager.removeItem(at: scratch)
        }
        let docs = project.appendingPathComponent("docs", isDirectory: true)
        try check(store.update { $0.configured = true; $0.searchHome = false; $0.fileRoots = [docs] }, "isolated route settings")
        routeSyntheticKeys()
        try exerciseBookmarkConfirmation(in: scratch)
        try await exerciseDiagnosticRoutes()
        try exerciseClipRoutes()
        try await exercisePluginRoutes(launcher)
        session.indexing = false
        panel.ignoresMouseEvents = true
        if CommandLine.arguments.contains("--require-spotlight") {
            let search = FileSearch()
            for input in ["prd", "md prd", "md"] {
                let result = await withCheckedContinuation { callback in
                    search.start(Query(input), policy: FilePolicy(roots: [docs]), limit: 50) { callback.resume(returning: $0) }
                }
                try check(result.hits.contains { $0.item.title == "PRD.md" } && result.hits.allSatisfy {
                    $0.item.object.local?.url.isInside(docs) == true
                }, "real Spotlight hit stays inside docs")
            }
        }
        launcher.show()
        try check(field.editor != nil && !launcher.view.guide.isHidden, "compact launcher has an editable field and quick guide")
        launcher.pinned = true
        launcher.dismissOnBlur()
        try check(launcher.hasSession && panel.isVisible, "pin protects the panel from an external click")
        launcher.pinned = false
        launcher.dismissOnBlur()
        try check(!launcher.hasSession && !panel.isVisible, "external click dismisses the compact panel without waiting for key resignation")
        launcher.show()
        try capture(launcher.view, "entry")
        for (category, term, sample) in [(Category.files, "", "pdf "), (.folders, "", L.text("navigation.designSample")), (.contents, "", L.text("navigation.meetingSample")),
                                         (.files, ",", L.text("navigation.folderSample")), (.files, "'", L.text("navigation.contentSample"))] {
            launcher.navigate { session.enter(.category(category)) }
            if !term.isEmpty { try type(term) }
            try await eventually("empty file scope offers a relevant starting point") {
                self.session.fileState == .emptyQuery && !self.launcher.view.emptyButton.isHidden
            }
            launcher.view.emptyButton.performClick(nil)
            try check(field.editor?.string == sample && session.text == sample, "sample preserves the chosen file filter")
            key(53)
        }
        try type("calc")
        key(44, .command, "/")
        guard let guide = launcher.openDialog as? Dialog else { throw SmokeFailure("quick guide key") }
        launcher.dismissOnBlur()
        try check(launcher.hasSession && launcher.openDialog === guide, "an internal dialog protects its parent session")
        guide.sendEvent(event(53))
        try check(launcher.openDialog == nil && field.editor?.string == "calc", "canceling guide preserves the query and editor")
        tab()
        try check(session.calculating && session.text.isEmpty, "Tab enters the calculator")
        try type("（１２．５＋２）×４")
        try check(launcher.selected?.title == "58", "full-width expression commits to the panel")
        key(24, [], "=")
        try check(field.editor?.string == "58" && session.text == "58", "equals fills the real editor")
        key(6, .command, "z")
        try check(field.editor?.string == "（１２．５＋２）×４", "Command-Z restores the original characters")
        let baseline = board.changeCount
        guard let editor = field.editor else { throw SmokeFailure("field editor lost during calculation") }
        editor.setMarkedText("１２＋", selectedRange: NSRange(location: 3, length: 0), replacementRange: editor.selectedRange())
        try check(field.isComposing && session.text == "（１２．５＋２）×４", "marked input does not recalculate")
        for action in [event(36), event(24, chars: "="), event(8, flags: .command, chars: "c"), event(44, flags: .command, chars: "/")] {
            try check(!launcher.handle(action) && board.changeCount == baseline && launcher.openDialog == nil, "IME owns the key while composing")
        }
        editor.unmarkText()
        try type("2+2")
        key(124)
        key(36)
        try check(session.text == "4" && launcher.hasSession && board.changeCount == baseline, "selected fill action keeps focus with no copy")
        tab(.shift)
        try check(session.text == "calc" && session.scope == .root && field.editor?.string == "calc", "Shift-Tab returns without losing command")
        try type("prj")
        tab()
        try await eventually("project command waits for an explicit query scope") { self.session.scope.combinesEditors && !self.session.pending }
        try type("does-not-exist")
        key(53)
        try check(session.text == "prj" && !session.scope.inProjects, "Escape from empty project search preserves original command")
        try type("")
        launcher.view.guide.performClick(nil)
        guard let menu = launcher.openDialog as? Dialog else { throw SmokeFailure("guide button") }
        menu.sendEvent(event(125))
        menu.sendEvent(event(125))
        menu.sendEvent(event(36))
        try check(session.scope == .category(.calculator) && launcher.openDialog == nil && field.editor != nil, "guide arrows select calculator and restore field editor")
        try type("1/4")
        key(36)
        try check(board.string(forType: .string) == "0.25" && !panel.isVisible && !launcher.hasSession, "real Return copies to private board and dismisses")
        try exercisePartialTabs()
        try await exerciseTerminal()
        if CommandLine.arguments.contains("--quit-apps") { try await exerciseQuitApps() }
        if CommandLine.arguments.contains("--installed-editors") { try await installedEditorKeys() }
        try exerciseAppBindingRoutes(in: scratch)
        print("PASS · \(checks) keyboard and search checks")
    }

    private func exerciseClipRoutes() throws {
        let clips = ClipController(store: store, board: board)
        defer { clips.close(resume: false); launcher.openClips = nil }
        launcher.openClips = { [unowned self] in
            self.launcher.suspendPanel()
            clips.show(allowPaste: false)
        }
        clips.onClose = { [unowned self] resume in
            if resume { self.launcher.resume() } else { self.launcher.dismiss(restore: false) }
        }
        launcher.show()
        launcher.navigate { session.type("clip") }
        try check(launcher.selected?.object == .entry(.clipboard), "clip command is selectable")
        launcher.runDefault()
        try check(launcher.suspended && !panel.isVisible && clips.view.input.editor != nil, "clipboard owns the only visible search input")
        try capture(clips.view, "clipboard-empty")
        clips.panel.sendEvent(event(45, flags: .command, chars: "n"))
        guard let editor = clips.dialog, let name = editor.surface.subviews.compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable }),
              let body = editor.surface.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? NSTextView }).first else { throw SmokeFailure("snippet form") }
        name.stringValue = "每周进展"
        editor.makeFirstResponder(body)
        body.insertText("本周完成", replacementRange: .init(location: 0, length: 0))
        editor.sendEvent(event(36, chars: "\r"))
        try check(clips.dialog === editor && body.string == "本周完成\n", "Return in the body inserts a newline")
        body.insertText("下周计划", replacementRange: body.selectedRange())
        try capture(editor.surface, "snippet-editor")
        editor.sendEvent(event(36, flags: .command, chars: "\r"))
        try check(clips.dialog == nil && clips.current?.text == "本周完成\n下周计划", "Command Return saves a multiline snippet")
        clips.panel.sendEvent(event(49, chars: " "))
        try check(clips.dialog != nil, "Space previews the saved text")
        clips.dialog?.sendEvent(event(53))
        clips.configure()
        if let settings = clips.dialog { try capture(settings.surface, "clipboard-recording") }
        clips.dialog?.sendEvent(event(53))
        try check(!store.value.clips.recording, "opening recording controls does not opt in")
        clips.panel.sendEvent(event(53))
        try check(!clips.panel.isVisible && panel.isVisible && session.text == "clip", "Escape restores the previous launcher query")
        launcher.dismiss(restore: false)
    }

    private func exerciseClips() throws {
        let local = PreferenceStore(directory: scratch.appendingPathComponent("ClipTests", isDirectory: true))
        let controller = ClipController(store: local, board: board)
        let library = controller.library
        let view = controller.view
        let options = ClipOptions(recording: true)
        let monitor = controller.monitor
        defer { monitor.stop() }
        var sourceID = "org.demo.Editor"
        var secure = false
        monitor.frontmost = { sourceID }
        monitor.secureInput = { secure }
        func externalCopy(_ value: String) {
            board.clearContents()
            board.setString(value, forType: .string)
            monitor.tick()
        }
        monitor.start()
        externalCopy("before consent")
        try check(local.update { $0.clips.recording = true; $0.clips.excluded = ["org.demo.Excluded"] }, "enable recording in isolated settings")
        monitor.start()
        monitor.tick()
        try check(library.history.isEmpty, "enabling history never imports existing contents")
        externalCopy("expected")
        try check(library.history.first?.text == "expected", "monitor observes new external content")
        secure = true
        externalCopy("protected")
        secure = false
        sourceID = "org.demo.Excluded"
        monitor.tick()
        externalCopy("excluded")
        sourceID = "org.demo.Editor"
        externalCopy("ambiguous source")
        monitor.stop()
        externalCopy("asleep")
        monitor.start()
        monitor.tick()
        try check(local.update { $0.clips.recording = false }, "pause fixture recording")
        monitor.start()
        externalCopy("paused")
        try check(library.history.map(\.text) == ["expected"], "secure input, exclusion, app change, sleep and pause prevent capture")
        monitor.stop()
        try check(library.clear() && board.string(forType: .string) == "paused", "clear leaves system content alone")
        let work = ClipGroup(name: "工作", color: 1), dev = ClipGroup(name: "开发", color: 2)
        let main = library.saved.groups[0]
        try check(library.edit { $0.groups += [work, dev] }, "two editable snippet groups")
        library.save(Clip(title: "查看本地端口", text: "lsof -i -P | grep LISTEN"), group: dev.id)
        library.save(Clip(title: "收件确认", text: "收到，谢谢！我会在今天下班前回复。"), group: main.id)
        library.refresh(options, adding: Clip(source: "org.demo.Browser", text: "https://developer.apple.com/documentation/appkit"))
        library.save(Clip(title: "项目周报", text: "本周完成的工作、遇到的问题和下周计划"), group: work.id)
        board.clearContents()
        board.setString("git status --short --branch", forType: .string)
        let source = "org.demo.Terminal"
        let item = ClipBoard.read(board, source: source, options: options)
        try check(item?.text == "git status --short --branch", "read plain text from fixture pasteboard")
        library.refresh(options, adding: item)
        controller.changeScope(.all)
        try check(controller.current?.text == item?.text && controller.rows.count == 5, "mixed chronological clip results")
        try capture(view, "clipboard")
        controller.panel.appearance = NSAppearance(named: .darkAqua)
        try capture(view, "clipboard-dark")
        controller.panel.appearance = nil
        view.input.stringValue = "确认"
        controller.reload()
        try check(controller.rows.count == 1, "snippet title found in mixed view")
        _ = controller.handle(event(48))
        try check(controller.scope == .history && controller.rows.isEmpty, "Tab keeps the clipboard query")
        _ = controller.handle(event(48))
        try check(controller.current?.title == "收件确认", "Tab selects the saved group")
        _ = controller.handle(event(48, flags: .shift))
        try check(controller.scope == .history, "Shift-Tab returns to history")
        _ = controller.handle(event(53))
        try check(controller.rows.count == 2, "Escape clears search before closing")
        _ = controller.handle(event(36))
        try check(board.string(forType: .string) == item?.text && ClipBoard.read(board, source: source, options: options) == nil,
                  "Return without a target only copies and suppresses self capture")
        for type in ClipBoard.blocked {
            board.clearContents()
            board.setString("sensitive fixture", forType: .string)
            board.setString("1", forType: type)
            try check(ClipBoard.read(board, source: source, options: options) == nil, "ignore protected pasteboard type")
        }
        let image = NSImage(size: NSSize(width: 24, height: 32), flipped: false) { rect in NSColor.orange.setFill(); rect.fill(); return true }
        board.clearContents()
        board.setData(image.tiffRepresentation!, forType: .tiff)
        guard let photo = ClipBoard.read(board, source: source, options: options), let bytes = photo.png else { throw SmokeFailure("image clip") }
        try check(library.save(photo, group: main.id) != nil && library.clear() &&
                  ClipLibrary(directory: local.directory).saved.items.first?.png == bytes, "saved image survives history clear and reload")
        try check(ClipBoard.write(photo, to: board, rich: false) && board.data(forType: .png) == bytes, "paste back the saved PNG")
    }

    func pathBrowsing() async throws {
        let root = URL(fileURLWithPath: "/tmp/PimTap-" + UUID().uuidString.prefix(6), isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            launcher.dismiss(restore: false)
            board.releaseGlobally()
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: scratch)
        }
        try manager.createDirectory(at: output, withIntermediateDirectories: true)
        let folder = root.appendingPathComponent("Design", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("会议纪要.txt")
        try Data("PimTap".utf8).write(to: file)
        try Data().write(to: root.appendingPathComponent("README.md"))
        try check(store.update { $0.configured = true; $0.searchHome = false }, "path browsing with no search roots")
        routeSyntheticKeys()
        session.indexing = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.ignoresMouseEvents = true
        launcher.show()
        try await eventually("path field focused") { self.panel.isKeyWindow && self.field.editor != nil }
        let prefix = "paths-" + L.language
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        if home.localPath.hasPrefix("/private/tmp/PimTap-Review.") {
            try check(URL(fileURLWithPath: ("~" as NSString).expandingTildeInPath).localPath == home.localPath, "isolated home expansion")
            for name in ["Documents", "Desktop", "Downloads"] {
                let sample = home.appendingPathComponent(name, isDirectory: true)
                try manager.createDirectory(at: sample, withIntermediateDirectories: true)
                try Data().write(to: sample.appendingPathComponent("Notes.txt"))
            }
            try type("~/")
            try await eventually("home shows standard folders") {
                Set(["Desktop", "Documents", "Downloads"]).isSubset(of: self.session.results.rows.map(\.item.title))
            }
            try capture(launcher.view, prefix + "-home")
            try type("~/Doc")
            try await eventually("home prefix matches Documents") { self.launcher.selected?.title == "Documents" }
            try type("~/Documents")
            try await eventually("exact tilde path lists children without trailing slash") { self.launcher.selected?.title == "Notes.txt" }
            key(126, .command)
            try await eventually("Command-Up restores folder selection") { self.launcher.selected?.title == "Documents" && self.session.scope.isSingleLevel }
            key(53)
            try await eventually("Escape restores exact tilde path") { self.session.text == "~/Documents" && self.launcher.selected?.title == "Notes.txt" }
        }
        try type(root.path + "/")
        try await eventually("direct listing without Return") { self.session.results.rows.count == 2 }
        try check(launcher.selected?.title == "Design" && launcher.actions.first == .level && launcher.view.favorite.isHidden,
                  "Return targets a listed subfolder without offering a pin")
        print("Path review · \(panel.frame.size) pt @\(panel.backingScaleFactor)x")
        try capture(launcher.view, prefix + "-list")
        key(36)
        try await eventually("Return navigates outside search roots") { self.launcher.selected?.title == file.lastPathComponent }
        key(53)
        try await eventually("Escape restores typed path and original row") { self.session.text == root.path + "/" && self.launcher.selected?.title == "Design" }
        panel.appearance = NSAppearance(named: .darkAqua)
        try type(root.path + "/missing/subfolder")
        try await eventually("offer nearest valid ancestor") { self.session.pathParent?.url.localPath == root.localPath }
        key(36)
        try check(launcher.selected == nil && session.query.isPath && launcher.view.emptyButton.title == L.text("navigation.browseParent"),
                  "Return does not trigger empty recovery")
        try capture(launcher.view, prefix + "-missing")
        launcher.view.emptyButton.performClick(nil)
        try await eventually("explicit recovery browses the parent") { self.session.scope.folder?.url.localPath == root.localPath && self.session.results.rows.count == 2 }
        key(53)
        try await eventually("Escape restores invalid input") { self.session.pathParent != nil }
        try type(root.path + "/Des")
        try await eventually("match partial component") { self.launcher.selected?.title == "Design" }
        key(124)
        try await eventually("right arrow enters matching folder") { self.launcher.selected?.title == file.lastPathComponent }
        key(8, .command, "c")
        try await eventually("copy path after navigation") { !self.panel.isVisible }
        let copied = board.string(forType: .string).map { URL(fileURLWithPath: $0, isDirectory: false) }
        try check(copied?.localPath == file.localPath, "private pasteboard has original path")
        let login = LoginItem(status: { .off }, register: {}, unregister: {}, showSystemSettings: {})
        let settings = Settings(store: PreferenceStore(directory: scratch.appendingPathComponent("Default")), keys: hot, loginItem: login)
        settings.page = .files
        settings.panel.appearance = NSAppearance(named: .aqua)
        settings.render()
        try capture(settings.surface, prefix + "-settings")
    }

    func appearance() async throws {
        // With a disposable test home, let the normal path formatter produce ~/文稿.
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let isolated = home.localPath.hasPrefix("/private/tmp/PimTap-Review.")
        let root = isolated ? home.appendingPathComponent("文稿", isDirectory: true)
            : URL(fileURLWithPath: "/tmp/示例-" + UUID().uuidString.prefix(8), isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            launcher.dismiss(restore: false)
            board.releaseGlobally()
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: scratch)
        }
        try manager.createDirectory(at: output, withIntermediateDirectories: true)
        try check(store.update { $0.configured = true; $0.searchHome = false; $0.fileRoots = [root] }, "isolated review settings")
        routeSyntheticKeys()
        let hits = try reviewDocuments(in: root)
        if CommandLine.arguments.contains("--warm") {
            try reviewRowTiming(launcher, hits: hits)
            launcher.dismiss(restore: false)
            try exerciseWarmStarts()
        } else { try await reviewAppearance(launcher, hits: hits) }
    }

    func offscreen() async throws {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.createDirectory(at: output, withIntermediateDirectories: true)
        defer {
            launcher.dismiss(restore: false)
            board.releaseGlobally()
            try? manager.removeItem(at: scratch)
        }
        try check(store.update { $0.configured = true; $0.searchHome = false; $0.fileRoots = [scratch] }, "fixture-only settings")
        try check(PackagedStartup.checkSwitch(in: scratch), "login switch uses an isolated service")
        try await finderChecks()
        try await exerciseSettingsLayout()
        try exerciseAppBindings(in: scratch)
        try exercisePanelMask()
        try exerciseClips()
        try await exerciseBrowserRows()
        try await exerciseWebOpening()
        try exercisePreferenceReview()
        try exercisePower()
        try exerciseCalculation()
        try await exerciseProjects(offscreen: true)
        if CommandLine.arguments.contains("--project-open") {
            let delivered = try await ProjectReceiver.check(in: scratch)
            try check(delivered, "LaunchServices passed a fixture to the selected temporary receiver")
        }
        try check(!panel.isVisible && !launcher.hasSession, "offscreen tests did not show the launcher")
        print("PASS · \(checks) offscreen checks")
    }

    func packagedStartup() async throws {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer {
            board.releaseGlobally()
            try? manager.removeItem(at: scratch)
        }
        let product = project.appendingPathComponent("build/PimTap.app", isDirectory: true)
        try check(panel.title == "PimTap" && panel.accessibilityLabel() == L.text("panel.pimtapSearch"), "PimTap search window and accessibility label")
        try check(AppCatalog.application(at: product)?.object.local?.bundleID == "org.pimtap.app", "PimTap application catalog identity")
        try await exerciseMenuRabbit(in: product)
        try check(PackagedStartup.checkSwitch(in: scratch), "Login switch handles first registration, failure, approval, resume and removal using an isolated service")
        let fresh = try await PackagedStartup.check(product, in: scratch, configured: false)
        try check(fresh, "unconfigured bundle shows one setup window without saving a hotkey")
        let silent = try await PackagedStartup.check(product, in: scratch, configured: true)
        try check(silent, "configured bundle stays in the menu bar with no search or settings window")
        let background = try await PackagedStartup.check(product, in: scratch, configured: false, background: true)
        try check(background, "background relaunch stays silent and preserves unconfigured preferences")
        for previous in ["Keyaroo", "MacLauncher"] {
            let upgrade = try await PackagedStartup.check(product, in: scratch, configured: true, upgradeFrom: previous)
            try check(upgrade, "PimTap reuses \(previous) settings without changing the original or showing setup")
        }
        if CommandLine.arguments.contains("--project-open") {
            try check(store.update { $0.searchHome = false; $0.fileRoots = [scratch] }, "fixture-only project scope")
            try await exerciseProjects(offscreen: true)
            let delivered = try await ProjectReceiver.check(in: scratch)
            try check(delivered, "LaunchServices delivered a synthetic project to the receiver")
        }
        if CommandLine.arguments.contains("--installed-editors") {
            session.indexing = false
            panel.ignoresMouseEvents = true
            routeSyntheticKeys()
            try await installedEditorKeys()
        }
        print("PASS · \(checks) packaged checks")
    }

    func run() async throws {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        try manager.createDirectory(at: output, withIntermediateDirectories: true)
        defer {
            hot.stop()
            launcher.dismiss(restore: true)
            board.releaseGlobally()
            try? manager.removeItem(at: scratch)
        }
        let docs = project.appendingPathComponent("docs", isDirectory: true)
        let folder = scratch.appendingPathComponent("样本目录", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for entry in ["春季报告.txt", "秋季报告.txt", "年度总结.txt"] {
            try Data("PimTap 合成夹具".utf8).write(to: folder.appendingPathComponent(entry))
        }
        try check(store.update { $0.searchHome = false; $0.fileRoots = [docs, scratch] }, "isolated settings")
        try check(PreferenceStore(directory: store.directory).value.fileRoots.count == 2, "preferences round trip")
        let candidates = [38, 40, 37, 45, 46].map { Shortcut(code: UInt32($0), modifiers: UInt32(controlKey | optionKey | shiftKey)) }
        guard let first = candidates.first(where: { hot.replace(.launcher, with: $0) == nil }) else { throw SmokeFailure("exclusive hot key") }
        try check(hot.replace(.item("fixture"), with: first) != nil, "duplicate hot key rejected")
        try check(hot.replace(.launcher, with: candidates.last, commit: { false }) != nil && hot.active(.launcher) == first, "rollback preserves launcher")
        hot.stop()
        if CommandLine.arguments.contains("--project-open") {
            let delivered = try await ProjectReceiver.check(in: scratch)
            try check(delivered, "LaunchServices delivered the correct project directory to the specified application")
        }
        try await exerciseSettings()
        let fileSearch = FileSearch()
        for input in ["prd", "md", "md prd", "'pimtap", ",prototype", "with space", "'", "*"] {
            let batch = await withCheckedContinuation { continuation in
                fileSearch.start(Query(input), policy: FilePolicy(roots: [docs]), limit: 50) { continuation.resume(returning: $0) }
            }
            try check(batch.hits.allSatisfy({ $0.item.object.local?.url.isInside(docs) == true }), "Spotlight scope · \(input) · \(batch.hits.count) hits")
            if ["prd", "md", "md prd"].contains(input), CommandLine.arguments.contains("--require-spotlight") {
                try check(batch.hits.contains { $0.item.title == "PRD.md" }, "real Spotlight result · \(input)")
            }
        }
        session.applications = await Task.detached {
            AppCatalog.load(roots: [URL(fileURLWithPath: "/System/Applications", isDirectory: true)])
        }.value
        session.indexing = false
        routeSyntheticKeys()
        try await exerciseFocusLoss()
        if CommandLine.arguments.contains("--installed-editors") { try await installedEditorKeys() }
        try await exerciseProjects()
        launcher.show()
        try await eventually("key nonactivating panel") { self.panel.isKeyWindow && self.field.editor != nil }
        let initial = panel.convertToScreen(field.convert(field.bounds, to: nil))
        try capture(launcher.view, "compact")
        try type("jsq")
        try await eventually("pinyin application result") { self.launcher.selected?.object.local?.bundleID == "com.apple.calculator" }
        let after = panel.convertToScreen(field.convert(field.bounds, to: nil))
        try check(initial.minX == after.minX && initial.maxY == after.maxY, "caret coordinates stable on expansion")
        try capture(launcher.view, "calculator")
        key(2, .command, "d")
        try check(store.value.pins.count == 1, "pin saved")
        try await exerciseModalsAndRestore()
        key(124)
        try check(session.results.action == 1, "right arrow selects action")
        try check(store.value.pins.count == 1, "pin retained")
        key(0, .command, "a")
        try type("a")
        try await eventually("six full rows") { self.launcher.view.list.visibleCount >= 6 }
        key(125)
        try check(session.results.selectedIndex == 1 && session.results.action == 0, "down after replacement resets action")
        launcher.flagsChanged(.command)
        try check(launcher.view.list.numberedIDs.count == 6, "visible number mapping")
        try await Task.sleep(for: .milliseconds(200))
        launcher.view.layoutSubtreeIfNeeded()
        try check(session.text == "a" && field.stringValue == "a" && launcher.view.list.numberedIDs.count == 6 && launcher.view.list.visibleTagsFit, "numbered labels fit")
        try capture(launcher.view, "applications")
        launcher.view.list.scrollTo(15)
        try check(launcher.view.list.numberedIDs.isEmpty, "scroll cancels numbers")
        launcher.flagsChanged([])
        try await exerciseAppearance()
        guard let editor = field.editor else { throw SmokeFailure("lost text editor") }
        let oldText = session.text
        editor.setMarkedText("wuxing", selectedRange: NSRange(location: 6, length: 0), replacementRange: editor.selectedRange())
        try check(field.isComposing && session.text == oldText, "marked text stays out of search")
        for keyCode in [36, 53, 48, 49, 123, 124, 125, 126] {
            try check(!launcher.handle(event(UInt16(keyCode))), "IME consumes key \(keyCode)")
        }
        editor.unmarkText()
        try type("")
        key(125)
        try check(session.isQuick && launcher.selected?.id == store.value.pins.first?.id, "empty down opens pins")
        key(53)
        try check(!panel.isVisible && session.text.isEmpty, "cancel clears session")
        if CommandLine.arguments.contains("--cycles") { try exerciseWarmStarts() }
        launcher.show()
        try type(String(folder.path.dropLast()))
        try await eventually("partial path selects the matching folder") { self.launcher.selected?.kind == .folder }
        key(36)
        try await eventually("one-level enumeration") { self.session.scope.isSingleLevel && self.session.results.rows.count == 3 }
        try type("baogao")
        try await eventually("local pinyin") { self.session.results.rows.count == 2 }
        key(125)
        let expected = launcher.selected?.object.local?.url.path
        try capture(launcher.view, "files")
        key(16, .command, "y")
        try await eventually("Quick Look opens for local fixture") { self.launcher.openDialog?.isKeyWindow == true }
        launcher.openDialog?.sendEvent(event(53))
        try check(launcher.openDialog == nil && launcher.selected?.object.local?.url.path == expected && field.editor != nil,
                  "Quick Look returns to original file and editor")
        key(31, .command, "o")
        try check(launcher.openDialog != nil, "compatible applications picker")
        launcher.openDialog?.sendEvent(event(53))
        try check(launcher.openDialog == nil && session.text == "baogao" && launcher.selected?.object.local?.url.path == expected,
                  "open-with cancellation preserves selection")
        key(8, .command, "c")
        try await eventually("success closes panel") { !self.panel.isVisible }
        try check(expected != nil && board.string(forType: .string) == expected, "only private pasteboard written")
        launcher.show()
        try check(session.scope == .root && session.text.isEmpty && field.stringValue.isEmpty, "new session starts empty")
        try type("jsq")
        try type(String(folder.path.dropLast()))
        try await eventually("address restored") { self.launcher.selected?.kind == .folder }
        key(48)
        try await eventually("Tab into recursive scope") { !self.session.pending && self.session.scope.folder != nil && !self.session.scope.isSingleLevel }
        key(36, .control)
        try await eventually("Control-return changes depth") { !self.session.pending && self.session.scope.isSingleLevel }
        key(48, .shift)
        try await eventually("Shift-tab restores path and folder") { self.session.scope == .root && self.launcher.selected?.kind == .folder }
        try check(session.text == String(folder.path.dropLast()), "return to original query")
        try type(folder.appendingPathComponent("年度总结.txt").path)
        try await eventually("find file before replacement") { self.launcher.selected?.kind == .file }
        let before = board.changeCount
        try Data("新内容".utf8).write(to: folder.appendingPathComponent("年度总结.txt"), options: .atomic)
        key(8, .command, "c")
        try await eventually("replacement refused") { !self.launcher.executing }
        try check(panel.isVisible && !session.text.isEmpty && board.changeCount == before, "failure keeps query and pasteboard")
        launcher.dismiss(restore: true)
        launcher.show()
        try type("jsq")
        launcher.pinned = true
        key(8, .command, "c")
        try await eventually("pinned copy gives up key focus") { self.panel.isVisible && !self.panel.isKeyWindow && !self.launcher.executing }
        try check(session.text == "jsq" && launcher.selected?.kind == .app, "pinned result kept")
        launcher.toggle()
        launcher.pinned = false
        if CommandLine.arguments.contains("--launch") {
            let front = NSWorkspace.shared.frontmostApplication
            let hadCalculator = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").isEmpty
            var launched: NSRunningApplication?
            launcher.didLaunch = { launched = $0 }
            key(36)
            try await eventually("real Calculator opens", ms: 6000) {
                !self.panel.isVisible && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.calculator"
            }
            if !hadCalculator, let launched, !launched.isTerminated,
               launched.bundleIdentifier == "com.apple.calculator",
               launched.bundleURL?.path == "/System/Applications/Calculator.app",
               launched == NSWorkspace.shared.frontmostApplication {
                launched.terminate()
                if front?.isTerminated == false { front?.activate() }
            }
        }
        print("PASS · \(checks) native checks")
    }
}

print("Testing PimTap in \(L.language)")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
ProjectReceiver.serveIfRequested(app)
Task { @MainActor in
    do {
        let checks = NativeChecks()
        if CommandLine.arguments.contains("--installed-projects") { try await checks.installedProjects() }
        else if CommandLine.arguments.contains("--reopen") { try await checks.reopen() }
        else if CommandLine.arguments.contains("--routes") { try await checks.routes() }
        else if CommandLine.arguments.contains("--clip-focus") { try await checks.clipFocus() }
        else if CommandLine.arguments.contains("--clip-recording") { try checks.clipRecording() }
        else if CommandLine.arguments.contains("--clip-access") { try checks.clipAccess() }
        else if CommandLine.arguments.contains("--clip-paste") { try await checks.clipPaste() }
        else if CommandLine.arguments.contains("--paths") { try await checks.pathBrowsing() }
        else if CommandLine.arguments.contains("--language-tools") { try await checks.languageTools() }
        else if CommandLine.arguments.contains("--chat-images") { try await checks.chatImages() }
        else if CommandLine.arguments.contains("--chat-markdown") { try await checks.chatMarkdown() }
        else if CommandLine.arguments.contains("--websites") { try await checks.websites() }
        else if CommandLine.arguments.contains("--appearance") { try await checks.appearance() }
        else if CommandLine.arguments.contains("--finder-checks") { try await checks.finderChecks() }
        else if CommandLine.arguments.contains("--capture-features") { try await checks.captureFeatureSettings() }
        else if CommandLine.arguments.contains("--menu-shortcut-only") { try await checks.statusMenuShortcut() }
        else if CommandLine.arguments.contains("--update-checks") { try await checks.updateChecks() }
        else if CommandLine.arguments.contains("--finder-service") { try await checks.finderService() }
        else if CommandLine.arguments.contains("--install-reminder") { try await checks.installReminder() }
        else if CommandLine.arguments.contains("--capture-checks") { try await checks.captureChecks() }
        else if CommandLine.arguments.contains("--offscreen") { try await checks.offscreen() }
        else if CommandLine.arguments.contains("--packaged-startup") { try await checks.packagedStartup() }
        else { try await checks.run() }
        exit(0)
    }
    catch { print("FAIL · \(error)"); exit(1) }
}
app.run()
#else
print("请在 Debug 模式下运行 NativeSmoke")
#endif
