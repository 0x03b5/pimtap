#if DEBUG
import AppKit
import ServiceManagement
@testable import PimTapKit

/// Start a copy of the production app under a one-off identifier and home, so a
/// user's existing menu-bar instance will neither be reopened nor terminated.
@MainActor
enum PackagedStartup {
    /// Verify what AppKit can load from the signed app, including separate
    /// standard- and high-resolution representations at the same pixel size.
    static func hasAppIcons(_ bundle: Bundle) -> Bool {
        guard let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = bundle.url(forResource: name, withExtension: "icns"),
              let icon = NSImage(contentsOf: url), icon.isValid,
              let menu = Style.menuIcon(in: bundle), menu.isTemplate,
              menu.size == NSSize(width: 18, height: 18) else { return false }
        return [16, 32, 128, 256, 512].allSatisfy { points in
            [1, 2].allSatisfy { scale in
                icon.representations.contains {
                    $0.size == NSSize(width: points, height: points) &&
                    $0.pixelsWide == points * scale && $0.pixelsHigh == points * scale
                }
            }
        }
    }

    /// Drive the actual AppKit control with a private service. This verifies
    /// rejection and changes from System Settings without registering anything.
    static func checkSwitch(in scratch: URL) -> Bool {
        var system = SMAppService.Status.notFound
        var attempts = 0
        let service = LoginItem(status: { LoginItem.state(for: system) }, register: {
            attempts += 1
            if attempts == 1 { throw CocoaError(.fileWriteNoPermission) }
            system = .requiresApproval
        }, unregister: { system = .notRegistered }, showSystemSettings: {})
        let settings = Settings(store: PreferenceStore(directory: scratch), keys: HotKeys(), loginItem: service)
        defer { settings.keys.stop() }
        settings.render()
        let control = settings.loginSwitch
        guard settings.panel.title == L.text("settings.pimtapSettings"), control.accessibilityLabel() == L.text("settings.startPimtapAtLogin"),
              control.isEnabled, control.state == .off, attempts == 0 else { return false }
        control.performClick(nil)
        guard attempts == 1, control.state == .off, settings.note.stringValue.contains(L.text("settings.thisCopyIsnTRegistered")),
              control.accessibilityHelp() == settings.note.stringValue else { return false }
        system = .notRegistered
        settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        guard attempts == 1, control.isEnabled, control.state == .off,
              !settings.note.stringValue.contains(L.text("settings.thisCopyIsnTRegistered")) else { return false }
        control.performClick(nil)
        guard control.state == .on, settings.note.stringValue.contains(L.text("settings.allowPimtapInSystemSettings")) else { return false }
        system = .enabled
        settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        guard settings.note.stringValue.contains(L.text("loginItem.onStartsQuietlyInThe")) else { return false }
        control.performClick(nil)
        return control.state == .off && attempts == 2 && system == .notRegistered
    }

    private static func hasLocalizations(_ bundle: Bundle) -> Bool {
        guard bundle.developmentLocalization == "zh-Hans", let root = bundle.resourceURL else { return false }
        for language in ["en", "zh-Hans"] {
            let folder = root.appendingPathComponent(language + ".lproj")
            func table(_ name: String) -> [String: String]? {
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".strings")) else { return nil }
                return try? PropertyListDecoder().decode([String: String].self, from: data)
            }
            guard let strings = table("Localizable"), let privacy = table("InfoPlist"),
                  strings["actions.open"] == (language == "en" ? "Open" : "打开"),
                  let info = bundle.infoDictionary else { return false }
            for key in info.keys where key.hasSuffix("UsageDescription") {
                guard privacy[key]?.isEmpty == false else { return false }
            }
        }
        return true
    }

    static func hasFinderExtension(_ host: Bundle) -> Bool {
        guard let id = host.bundleIdentifier, let plugins = host.builtInPlugInsURL,
              let plugin = Bundle(url: plugins.appendingPathComponent("PimTapFinder.appex")),
              plugin.bundleIdentifier == id + ".finder",
              let entry = plugin.infoDictionary?["NSExtension"] as? [String: String],
              entry["NSExtensionPointIdentifier"] == "com.apple.FinderSync",
              entry["NSExtensionPrincipalClass"] == "PimTapFinderSync",
              let worker = Bundle(url: plugin.bundleURL.appendingPathComponent("Contents/XPCServices/PimTapFinderActions.xpc")),
              worker.bundleIdentifier == id + ".finder.actions", worker.infoDictionary?["NSExtension"] == nil,
              let service = worker.infoDictionary?["XPCService"] as? [String: String],
              service["ServiceType"] == "Application" else { return false }
        for bundle in [plugin, worker] {
            guard let binary = bundle.executableURL, FileManager.default.isExecutableFile(atPath: binary.path),
                  bundle.infoDictionary?["PimTapFinderLanguageDomain"] as? String == id + ".finder-language",
                  hasLocalizations(bundle) else { return false }
            for field in ["CFBundleVersion", "CFBundleShortVersionString", "LSMinimumSystemVersion"] {
                guard let value = host.infoDictionary?[field] as? String,
                      bundle.infoDictionary?[field] as? String == value else { return false }
            }
            for ext in ["docx", "xlsx", "pptx"] {
                guard let url = bundle.url(forResource: "Blank", withExtension: ext, subdirectory: "Templates"),
                      let data = try? Data(contentsOf: url), data.starts(with: [0x50, 0x4b, 3, 4]) else { return false }
            }
        }
        return true
    }

    static func check(_ source: URL, in scratch: URL, configured: Bool, background: Bool = false,
                      upgradeFrom: String? = nil) async throws -> Bool {
        let fm = FileManager.default
        let id = "org.pimtap.StartupTest." + UUID().uuidString
        let home = scratch.appendingPathComponent(id, isDirectory: true)
        let app = home.appendingPathComponent("PimTap.app", isDirectory: true)
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let prefs = PreferenceStore(directory: support.appendingPathComponent(upgradeFrom ?? "PimTap", isDirectory: true))
        guard let bundle = Bundle(url: source), bundle.bundleIdentifier == "org.pimtap.app",
              bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "PimTap",
              bundle.executableURL?.lastPathComponent == "PimTap", hasAppIcons(bundle), hasLocalizations(bundle), hasFinderExtension(bundle),
              (bundle.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") as? String)?.isEmpty == false,
              !fm.fileExists(atPath: source.appendingPathComponent("Contents/Resources/BrowserExtension").path) else {
            throw SmokeFailure("run ./scripts/package.sh --release before --packaged-startup")
        }
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if configured {
            guard prefs.update({ $0.configured = true; $0.searchHome = false; $0.expanded = true }) else { return false }
        }
        // Do not register a second copy of the user's Finder extension with a
        // throwaway parent identifier when Launch Services sees the test app.
        let original = source.appendingPathComponent("Contents", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        for entry in try fm.contentsOfDirectory(at: original, includingPropertiesForKeys: nil) where entry.lastPathComponent != "PlugIns" {
            try fm.copyItem(at: entry, to: contents.appendingPathComponent(entry.lastPathComponent))
        }
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
              info["LSUIElement"] as? Bool == true else { return false }
        info["CFBundleIdentifier"] = id
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist, options: .atomic)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", "--timestamp=none", app.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        guard sign.terminationStatus == 0, NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.promptsUserIfNeeded = false
        configuration.addsToRecentItems = false
        configuration.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path]
        configuration.arguments = ["-AppleLanguages", "(\(L.language))"] + (background ? ["--background"] : [])
        let start = Date()
        let run = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        guard run.bundleIdentifier == id, run.bundleURL?.localPath == app.localPath,
              run.executableURL?.localPath == app.appendingPathComponent("Contents/MacOS/PimTap").localPath,
              let date = run.launchDate, date >= start.addingTimeInterval(-0.1) else { return false }
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        var windows = 0
        var observations = 0
        let pid = run.processIdentifier
        while !run.isTerminated && ContinuousClock.now < deadline && observations < 20 {
            if let count = panelCount(pid) {
                windows = max(windows, count)
                if run.isFinishedLaunching { observations += 1 }
            }
            try await Task.sleep(for: .milliseconds(65))
        }
        let ready = run.isFinishedLaunching && run.activationPolicy == .accessory && observations == 20
        guard run.terminate() else { return false }
        let limit = ContinuousClock.now.advanced(by: .seconds(5))
        while !run.isTerminated && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
        if upgradeFrom != nil {
            let migrated = support.appendingPathComponent("PimTap/settings.json")
            guard try Data(contentsOf: prefs.file) == Data(contentsOf: migrated) else { return false }
        }
        return ready && run.isTerminated && windows == (configured || background ? 0 : 1)
            && fm.fileExists(atPath: prefs.file.path) == configured
    }

    // Only test this process's on-screen geometry. No window titles or pixel data.
    private static func panelCount(_ pid: pid_t) -> Int? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.filter { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Double] else { return false }
            return bounds["Width", default: 0] > 300 && bounds["Height", default: 0] > 50
        }.count
    }
}
#endif
