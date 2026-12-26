#if DEBUG
import AppKit
@testable import PimTapKit

@MainActor
private final class MenuPopupCapturer: NSObject {
    let menu: NSMenu
    let excludedIDs: Set<Int>
    let targetPath: String
    var captured = false
    var menuWindowID: Int = 0
    var error: Error?

    init(menu: NSMenu, excludedIDs: Set<Int>, targetPath: String) {
        self.menu = menu
        self.excludedIDs = excludedIDs
        self.targetPath = targetPath
    }

    @objc func captureNow(_ timer: Timer) {
        defer { menu.cancelTrackingWithoutAnimation() }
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
        menuWindowID = menuWindow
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
        try check(settings.key(event(tabs.sidebar ? 125 : 124)) && settings.page == .keys &&
                  settings.panel.firstResponder === tabs.options[tabs.selectedSegment],
                  "Keyboard navigation from General reaches Shortcuts and keeps focus")
        try check(settings.key(event(53)) && !settings.isOpen, "Escape closes settings from Shortcuts")
    }
}
#endif
