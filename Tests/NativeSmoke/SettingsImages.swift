#if DEBUG
import AppKit
@preconcurrency import ScreenCaptureKit
@testable import PimTapKit

@available(macOS 14.4, *)
func captureReviewWindow(_ id: Int, to path: String) async throws {
    let content = try await SCShareableContent.currentProcess
    guard let window = content.windows.first(where: { $0.windowID == id }) else {
        throw SmokeFailure("Missing review window")
    }
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let config = SCStreamConfiguration()
    config.width = Int(window.frame.width * CGFloat(filter.pointPixelScale))
    config.height = Int(window.frame.height * CGFloat(filter.pointPixelScale))
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw SmokeFailure("Cannot encode review window")
    }
    try png.write(to: URL(fileURLWithPath: path))
}

@MainActor
final class MenuPopupCapturer: NSObject {
    let menu: NSMenu
    let excludedIDs: Set<Int>
    let targetPath: String
    var captured = false
    var capture: Task<Void, Never>?
    var error: Error?

    init(menu: NSMenu, excludedIDs: Set<Int>, targetPath: String) {
        self.menu = menu
        self.excludedIDs = excludedIDs
        self.targetPath = targetPath
    }

    @objc func captureNow(_ timer: Timer) {
        defer { if capture == nil { menu.cancelTrackingWithoutAnimation() } }
        let pid = getpid()
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            error = SmokeFailure("cannot list windows for menu capture")
            return
        }
        let candidates = info.compactMap { entry -> (Int, CGFloat)? in
            guard let owner = entry[kCGWindowOwnerPID as String] as? Int32, owner == pid,
                  let number = entry[kCGWindowNumber as String] as? Int, !excludedIDs.contains(number),
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? CGFloat, let height = bounds["Height"] as? CGFloat,
                  width > 120, height > 64
            else { return nil }
            return (number, height)
        }
        guard let menuWindow = candidates.max(by: { $0.1 < $1.1 })?.0 else {
            error = SmokeFailure("popup menu window not found for " + targetPath)
            return
        }
        if #available(macOS 14.4, *) {
            // AppKit tracks the menu in a nested run loop until the snapshot finishes.
            capture = Task.detached { [weak self, targetPath] in
                let failure: Error?
                do { try await captureReviewWindow(menuWindow, to: targetPath); failure = nil }
                catch { failure = error }
                RunLoop.main.perform(inModes: [.eventTracking, .default]) { [weak self] in
                    MainActor.assumeIsolated {
                        self?.error = failure
                        self?.captured = failure == nil
                        self?.menu.cancelTrackingWithoutAnimation()
                    }
                }
            }
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l" + String(menuWindow), targetPath]
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                error = SmokeFailure("screencapture failed for " + targetPath)
                return
            }
            captured = true
        } catch {
            self.error = error
        }
    }
}

extension NativeChecks {
    func captureOwnedWindow(_ windowID: Int, to path: String) throws {
        guard windowID > 0 else { throw SmokeFailure("invalid owned window ID") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l" + String(windowID), path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SmokeFailure("window capture failed for " + path) }
    }

    func capturePopupMenu(_ menu: NSMenu, dark: Bool, tag: String) async throws {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Style.menuIcon()
        menu.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        status.menu = menu
        defer {
            status.menu = nil
            NSStatusBar.system.removeStatusItem(status)
        }

        let targetPath = ".build/Smoke/window-settings-" + L.language + "-" + tag + ".png"
        var excluded: Set<Int> = []
        if let buttonWindow = status.button?.window?.windowNumber { excluded.insert(buttonWindow) }
        let capturer = MenuPopupCapturer(menu: menu, excludedIDs: excluded, targetPath: targetPath)
        let timer = Timer(timeInterval: 0.45, target: capturer, selector: #selector(MenuPopupCapturer.captureNow(_:)), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        status.button?.performClick(nil)
        timer.invalidate()
        if let captureError = capturer.error { throw captureError }
        try check(capturer.captured, "captured native menu bar popup " + tag)
        print("\(tag) · NSStatusItem NSMenu captured")
    }

    func captureFeatureSettings() async throws {
        let fm = FileManager.default
        if let directory = ProcessInfo.processInfo.environment["PIMTAP_SMOKE_WORKDIR"],
           !fm.changeCurrentDirectoryPath(directory) { throw SmokeFailure("Missing smoke test working directory") }
        let workDir = fm.temporaryDirectory.appendingPathComponent("PimTap-SettingsReview-" + UUID().uuidString, isDirectory: true)
        let smokeOut = URL(fileURLWithPath: ".build/Smoke", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: smokeOut, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let localDir = workDir.appendingPathComponent("SettingsReview", isDirectory: true)
        let local = PreferenceStore(directory: localDir)
        try check(local.update { $0.configured = true; $0.searchHome = false }, "isolated settings review store")
        let hot = HotKeys()
        let service = LoginItem(status: { .off }, register: {}, unregister: {}, showSystemSettings: {})
        let settings = Settings(store: local, keys: hot, loginItem: service)
        let domain = "org.pimtap.settingsreview." + UUID().uuidString
        guard let preferences = UserDefaults(suiteName: domain) else { throw SmokeFailure("language review suite") }
        defer { preferences.removePersistentDomain(forName: domain) }
        settings.languagePreference = L.Preference(defaults: preferences, domain: domain)
        let panel = settings.panel
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .aqua)
        settings.show(.general)
        try await eventually("settings review window visible") { panel.isVisible }

        defer { settings.close() }
        func snapshot(_ tag: String) async throws {
            panel.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(160))
            try captureOwnedWindow(panel.windowNumber, to: ".build/Smoke/window-settings-" + L.language + "-" + tag + ".png")
        }
        guard let finder = AppCatalog.application(at: AppCatalog.finder) else { throw SmokeFailure("Missing Finder fixture") }
        settings.resolve = { $0.id == finder.id ? finder : nil }
        try check(local.update {
            $0.captureDirectory = URL(fileURLWithPath: "/Users/Example/Pictures/截图", isDirectory: true)
            $0.clips.shortcut = nil
            $0.editBinding(for: finder) { $0.alias = "fd" }
        }, "Use sample bindings and a synthetic screenshot folder")
        settings.show(.features)
        try await snapshot("features")
        guard let button = settings.form.subviews.compactMap({ $0 as? Button }).first(where: { $0.title == L.text("capture.configure") }) else {
            throw SmokeFailure("Missing screenshot settings action")
        }
        button.performClick(nil)
        try check(settings.page == .capture && settings.target == .capture && settings.page.tab == .features,
                  "Screenshot editor belongs to Features")
        try await snapshot("capture")
        defer { hot.stop() }
        let chord = event(11, flags: [.control, .option, .shift], chars: "b")
        let key = Shortcut(event: chord)
        settings.recorder?.performClick(nil)
        try check(settings.key(chord) && settings.candidate == key, "Record a non-preset screenshot shortcut")
        try check(settings.key(event(36)) && hot.active(.capture) == key && local.value.captureKey == key,
                  "Return registers the screenshot shortcut")
        _ = hot.replace(.capture, with: nil)
        settings.render()
        let conflict = L.text("capture.shortcutInactive", key.display)
        try check(settings.form.subviews.contains { ($0 as? NSTextField)?.stringValue == conflict }, "Retained inactive key is clearly labeled")
        try await snapshot("capture-inactive")
        guard let clear = settings.form.subviews.compactMap({ $0 as? Button }).first(where: { $0.title == L.text("settings.clearShortcut") }) else {
            throw SmokeFailure("Missing screenshot shortcut removal")
        }
        clear.performClick(nil)
        settings.saveButton?.performClick(nil)
        try check(local.value.captureKey == nil && local.value.captureDirectory != nil, "Clear inactive binding without clearing the folder")
        settings.recorder?.performClick(nil)
        try check(settings.key(event(53)) && !settings.recording && settings.page == .capture, "Escape cancels recording first")
        try check(settings.key(event(53)) && settings.page == .features, "Escape returns to Features")
        func openDetail(_ page: SettingsPage) throws {
            guard let link = settings.form.subviews.first(where: { $0.identifier?.rawValue == page.rawValue }) as? Button else {
                throw SmokeFailure("Missing settings action for " + page.rawValue)
            }
            link.performClick(nil)
            try check(settings.page == page && settings.tabs.options[settings.tabs.selectedSegment].title == page.tab.displayName,
                      "Open " + page.rawValue + " under " + page.tab.displayName)
        }
        try openDetail(.clips)
        try await snapshot("clips")
        settings.recorder?.performClick(nil)
        try check(settings.key(chord) && settings.key(event(36)) && hot.active(.clipboard) == key &&
                  local.value.clips.shortcut == key && local.value.captureKey == nil && local.value.shortcut == nil,
                  "Clipboard shortcut saves independently of launcher and screenshot")
        try check(settings.key(event(53)) && settings.page == .features &&
                  (panel.firstResponder as? Button)?.identifier?.rawValue == SettingsPage.clips.rawValue,
                  "Clipboard shortcut returns to its button in Features")
        try openDetail(.bindings)
        try await snapshot("bindings")
        settings.show(.itemShortcut, object: finder)
        settings.select(key)
        try check(settings.key(event(36)) && settings.hasCandidate && hot.active(.clipboard) == key &&
                  local.value.bindings.first?.shortcut == nil, "Conflicting object shortcut leaves the panel shortcut active")
        try check(settings.key(event(53)) && settings.page == .bindings && !settings.hasCandidate &&
                  (panel.firstResponder as? Button)?.identifier?.rawValue == "binding.shortcut/" + finder.id,
                  "Escape discards the draft and focuses the matching binding")
        guard let back = settings.surface.subviews.compactMap({ $0 as? Button }).first(where: {
            $0.toolTip == L.text("settings.backToPage", SettingsPage.features.heading) && !$0.isHidden
        }) else { throw SmokeFailure("Missing return to Features") }
        back.performClick(nil)
        try check(settings.page == .features && (panel.firstResponder as? Button)?.identifier?.rawValue == SettingsPage.bindings.rawValue,
                  "Back restores the binding settings button")
        try openDetail(.clips)
        settings.select(nil)
        try check(settings.key(event(36)) && hot.active(.clipboard) == nil && local.value.clips.shortcut == nil,
                  "Clear the shared panel shortcut")
        settings.show(.general)
        try await snapshot("general")
        try openDetail(.launcherShortcut)
        try await snapshot("launcherShortcut")
        try check(settings.target == .launcher && settings.key(event(53)) && settings.page == .general,
                  "Launcher shortcut returns to General")
        settings.show(.launcherShortcut, firstRun: true)
        try check(settings.candidate == .suggested && hot.active(.launcher) == nil, "First run previews the launcher preset")
        try check(settings.key(event(53)) && !settings.isOpen && !settings.hasCandidate, "Escape cancels first-run setup")
        settings.show(.launcherShortcut, firstRun: true)
        settings.select(nil)
        try check(settings.key(event(36)) && !settings.isOpen && local.value.configured && local.value.shortcut == nil,
                  "First run accepts menu bar only and closes")
        settings.show(.general)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.setContentSize(NSSize(width: settings.form.width + 48, height: 510))
        for page in [SettingsPage.general, .launcherShortcut, .features, .capture, .clips, .bindings] {
            settings.page = page
            settings.render()
            try check(!settings.tabs.sidebar && settings.tabs.options[settings.tabs.selectedSegment].title == page.tab.tabTitle,
                      "Compact navigation keeps the parent selected")
            try await snapshot(String(describing: page) + "-narrow-dark")
        }
        try exerciseAppBindingRoutes(in: workDir)
    }

    func statusMenuShortcut() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("PimTap-SettingsReview-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: workDir) }

        let localDir = workDir.appendingPathComponent("SettingsReview", isDirectory: true)
        let local = PreferenceStore(directory: localDir)
        try check(local.update { $0.configured = true; $0.searchHome = false }, "isolated settings review store")
        let hot = HotKeys()
        let service = LoginItem(status: { .off }, register: {}, unregister: {}, showSystemSettings: {})
        let settings = Settings(store: local, keys: hot, loginItem: service)
        defer { hot.stop() }
        let version = AppUpdates.displayVersion(Bundle.main.infoDictionary ?? [:])
        let menuTitle = version.map { "PimTap " + $0 } ?? "PimTap"
        let menu = PimTapDelegate.buildStatusMenu(
            title: menuTitle, launcherHint: Shortcut.commandGrave.display, missingShortcut: false,
            preferences: Preferences(), clipHint: "⇧⌘C", clipState: L.text("pimTapDelegate.recording"),
            utilities: PowerController(), updateTitle: settings.updates.menuCheckTitle, captureHint: "⌃⌘A",
            openSettings: { settings.show($0) }
        )
        let titles = menu.items.map(\.title)
        try check(titles.contains(settings.updates.menuCheckTitle) &&
                  menu.items.last?.keyEquivalent == "q", "menu includes the current update action and Quit shortcut")
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let rabbit = MenuRabbit(item: status, image: Style.menuIcon())
        status.menu = menu
        defer { settings.close(); rabbit.detach(); NSStatusBar.system.removeStatusItem(status) }
        // Post only to this process, inside AppKit's menu tracking loop.
        let shortcut = Timer(timeInterval: 0.25, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                    characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43) else { return }
                NSApp.postEvent(event, atStart: false)
            }
        }
        let timeout = Timer(timeInterval: 2, target: menu, selector: #selector(NSMenu.cancelTrackingWithoutAnimation),
                            userInfo: nil, repeats: false)
        RunLoop.main.add(shortcut, forMode: .eventTracking)
        RunLoop.main.add(timeout, forMode: .eventTracking)
        defer { shortcut.invalidate(); timeout.invalidate() }
        status.button?.performClick(nil)
        try check(!shortcut.isValid && timeout.isValid && rabbit.trackingMenu == nil, "Command-comma dismisses the status menu")
        timeout.invalidate()
        try await eventually("Command-comma opens General with full navigation") {
            settings.isOpen && settings.page == .general && settings.tabs.options.count == SettingsPage.tabs.count
        }
        try await eventually("Settings receives keyboard focus") { settings.panel.isKeyWindow }
        let tabs = settings.tabs
        try check(settings.panel.firstResponder === tabs.options[tabs.selectedSegment],
                  "General receives focus without an extra click")
        try check(settings.key(event(tabs.sidebar ? 125 : 124)) && settings.page == .files &&
                  settings.panel.firstResponder === tabs.options[tabs.selectedSegment],
                  "Keyboard navigation from General reaches Files and keeps focus")
        try check(settings.key(event(53)) && !settings.isOpen, "Escape closes settings from Files")
    }
}
#endif
