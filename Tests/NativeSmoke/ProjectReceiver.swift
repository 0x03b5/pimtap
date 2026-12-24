#if DEBUG
import AppKit
@testable import FinderSupport
@testable import PimTapKit

/// A disposable application verifies the actual LaunchServices document handoff.
/// It has a unique identifier, declares no default file types and never opens an IDE.
@MainActor
final class ProjectReceiver: NSObject, NSApplicationDelegate {
    private static let prefix = "org.pimtap.ProjectReceiver."
    private static let directory = "合成项目 空格 & #1"
    private static let document = "demo ' $(test) %20.md"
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
              parent.isInside(FileManager.default.temporaryDirectory), urls.count == 1 else { exit(3) }
        let folder = parent.appendingPathComponent(Self.directory, isDirectory: true)
        let file = folder.appendingPathComponent(Self.document)
        let isFile = urls[0].localPath == file.localPath
        guard isFile || urls[0].localPath == folder.localPath else { exit(3) }
        do {
            let name = isFile ? Self.flag + "-file" : Self.flag
            try Data([1]).write(to: parent.appendingPathComponent(name), options: .withoutOverwriting)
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
        return try await received(flag, in: root, from: id)
    }

    // Exercise the last URL handoff with an isolated receiver. Production
    // discovery and the service never accept test application identities.
    static func checkFinder() async throws -> Bool {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("PimTapSmoke-" + UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent(directory, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        let file = folder.appendingPathComponent(document)
        try Data().write(to: file, options: .withoutOverwriting)
        let (app, id) = try make(in: root, regular: false)
        for (target, name) in [(folder, flag), (file, flag + "-file")] {
            let result = await FinderWorker.deliver(target, to: app)
            let matched = try await received(name, in: root, from: id)
            guard result == .opened, matched else {
                throw SmokeFailure("Finder handoff \(name) returned \(result), receiver confirmed \(matched)")
            }
        }
        return true
    }

    private static func received(_ flag: String, in root: URL, from id: String) async throws -> Bool {
        let until = ContinuousClock.now.advanced(by: .seconds(6))
        while ContinuousClock.now < until {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(flag).path),
               NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { return true }
            try await Task.sleep(for: .milliseconds(40))
        }
        return false
    }
}
#endif
