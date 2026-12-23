#if DEBUG
import AppKit
@testable import PimTapKit

/// A disposable application verifies the actual LaunchServices document handoff.
/// It has a unique identifier, declares no default file types and never opens an IDE.
@MainActor
final class ProjectReceiver: NSObject, NSApplicationDelegate {
    private static let prefix = "org.pimtap.ProjectReceiver."
    private static let directory = "合成项目 空格 & #1"
    private static let flag = "project-received"
    private var focusWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let focusTest = CommandLine.arguments.contains("--focus-window")
        let pasteTest = CommandLine.arguments.contains("--paste-window")
        guard focusTest || pasteTest || CommandLine.arguments.contains("--minimize-window") else { return }
        let parent = Bundle.main.bundleURL.deletingLastPathComponent()
        guard parent.lastPathComponent.hasPrefix("PimTapSmoke-"),
              parent.isInside(FileManager.default.temporaryDirectory) else { exit(3) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
                              styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        window.center()
        if pasteTest {
            let editor = PasteReceiver(frame: window.contentView!.bounds)
            editor.isRichText = true
            editor.importsGraphics = true
            window.contentView = editor
            window.initialFirstResponder = editor
            let menu = NSMenu()
            let edit = NSMenu(title: "Edit")
            // AppKit's normal menu validation would consult the user's general board.
            edit.autoenablesItems = false
            edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            menu.addItem(NSMenuItem())
            menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
            NSApp.mainMenu = menu
        }
        window.makeKeyAndOrderFront(nil)
        if pasteTest { NSApp.activate() }
        if focusTest || pasteTest { focusWindow = window; return }
        window.miniaturize(nil)
        Task { @MainActor in
            do {
                while !window.isMiniaturized { try await Task.sleep(for: .milliseconds(20)) }
                try Data().write(to: parent.appendingPathComponent("minimized"))
                while window.isMiniaturized || !window.isKeyWindow || !window.occlusionState.contains(.visible) {
                    try await Task.sleep(for: .milliseconds(20))
                }
                try Data().write(to: parent.appendingPathComponent("restored"))
            } catch { exit(4) }
        }
    }

    static func serveIfRequested(_ application: NSApplication) {
        guard Bundle.main.bundleIdentifier?.hasPrefix(prefix) == true else { return }
        if Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool == false {
            application.setActivationPolicy(.regular)
        }
        let receiver = ProjectReceiver()
        application.delegate = receiver
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(7))
            exit(2)
        }
        withExtendedLifetime(receiver) { application.run() }
        exit(0)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let parent = Bundle.main.bundleURL.deletingLastPathComponent()
        guard parent.lastPathComponent.hasPrefix("PimTapSmoke-"),
              parent.isInside(FileManager.default.temporaryDirectory), urls.count == 1,
              urls[0].localPath == parent.appendingPathComponent(Self.directory, isDirectory: true).localPath else { exit(3) }
        do {
            try Data([1]).write(to: parent.appendingPathComponent(Self.flag), options: .withoutOverwriting)
            exit(0)
        } catch { exit(4) }
    }

    static func make(in root: URL, regular: Bool) throws -> (app: URL, id: String) {
        let manager = FileManager.default
        let app = root.appendingPathComponent("Receiver.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let binaries = contents.appendingPathComponent("MacOS", isDirectory: true)
        try manager.createDirectory(at: binaries, withIntermediateDirectories: true)
        guard let executable = Bundle.main.executableURL else { throw SmokeFailure("receiver executable") }
        try manager.copyItem(at: executable, to: binaries.appendingPathComponent("Receiver"))
        let id = prefix + UUID().uuidString
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": "PimTap Receiver Test", "LSUIElement": !regular,
                                   "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleExecutable": "Receiver"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", "--timestamp=none", app.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        guard sign.terminationStatus == 0 else { throw SmokeFailure("receiver signing") }
        return (app, id)
    }

    static func check(in root: URL) async throws -> Bool {
        let manager = FileManager.default
        let folder = root.appendingPathComponent(directory, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let (app, id) = try make(in: root, regular: false)
        try await PimTapController.openInIDE(folder, app)
        let until = ContinuousClock.now.advanced(by: .seconds(6))
        while ContinuousClock.now < until {
            if manager.fileExists(atPath: root.appendingPathComponent(flag).path),
               NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { return true }
            try await Task.sleep(for: .milliseconds(40))
        }
        return false
    }
}
#endif
