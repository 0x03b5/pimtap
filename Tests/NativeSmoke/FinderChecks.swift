#if DEBUG
import AppKit
@testable import FinderSupport
@testable import PimTapKit

@MainActor
private final class FinderMenuReceiver: NSObject {
    @objc func selected(_ sender: NSMenuItem) {}
}

extension NativeChecks {
    // Tests/Finder/run.sh supplies only synthetic folders outside the sandbox.
    // First check the original signed service, then a private language domain.
    func finderService() async throws {
        let bundle = Bundle.main
        let parent = bundle.bundleURL.deletingLastPathComponent()
        let sample = parent.appendingPathComponent("Sample", isDirectory: true)
        guard bundle.bundleIdentifier == "org.pimtap.app.dev.finder",
              bundle.object(forInfoDictionaryKey: "NSExtension") == nil,
              parent.lastPathComponent.hasPrefix("PimTapFinderCheck-"),
              let selection = FinderSelection(source: .container, urls: [sample]),
              !FileManager.default.isWritableFile(atPath: sample.path) else { throw SmokeFailure("Require sandbox test fixture") }
        if let index = CommandLine.arguments.firstIndex(of: "--expect-language") {
            let language = CommandLine.arguments[index + 1]
            guard ["en", "zh-Hans"].contains(language),
                  let domain = bundle.infoDictionary?["PimTapFinderLanguageDomain"] as? String,
                  domain.hasPrefix("org.pimtap.finder-test."),
                  let folder = FinderSelection(source: .container, urls: [sample.appendingPathComponent(language)])
            else { throw SmokeFailure("Missing language fixture") }
            let expected = language == "en" ? "Untitled.md" : "未命名.md"
            try check(L.language == language && FinderFileType.md.name(1) == expected, "Sandbox reads the requested language " + language)
            let result = await FinderLink.send(.create(folder, .md))
            guard case .created(let url) = result else { throw SmokeFailure("Service did not create the language fixture") }
            try check(url.lastPathComponent == expected, "Service and sandbox agree on " + language)
            return
        }
        let menus = FinderMenu()
        let receiver = FinderMenuReceiver()
        func displayedApps() -> [String] {
            let root = menus.make(container: true, target: sample, selected: nil, owner: receiver,
                                  selector: #selector(FinderMenuReceiver.selected(_:)))
            guard let items = root?.items.first?.submenu?.items.last?.submenu?.items else { return [] }
            return items.filter { $0.action == #selector(FinderMenuReceiver.selected(_:)) }.map(\.title)
        }
        try check(displayedApps() == [L.text("terminalApp.terminal")], "System terminal is available on the very first menu")
        let catalog = await FinderLink.send(.catalog)
        guard case .applications(let apps) = catalog else { throw SmokeFailure("Finder service unavailable") }
        try check(apps.contains { $0.bundleID == ApplicationIdentity.terminal }, "Signed service resolves installed applications")
        try check(apps.allSatisfy { $0.isInstalled && $0.target(in: selection) == sample },
                  "The sandbox can display the verified application list")
        try await eventually("Sandbox menu loads all verified IDE and terminal actions", ms: 12_000) {
            displayedApps().count == apps.count
        }
        print("Finder service matches:", apps.map(\.title))
        guard let fake = FinderNode(sample, classify: false) else { throw SmokeFailure("Missing fixture") }
        let invalid = FinderApplication(bundleID: "dev.zed.Zed", role: .editor, name: "Fake", app: fake)
        let denied = await FinderLink.send(.open(selection, invalid))
        try check(denied == .failure(.application), "The signed service rejects unverified targets")
        for type in FinderFileType.allCases {
            let result = await FinderLink.send(.create(selection, type))
            guard case .created(let url) = result else { throw SmokeFailure("Failed to create " + type.rawValue) }
            try check(url.deletingLastPathComponent().path == sample.path && url.lastPathComponent == type.name(1) &&
                      FinderNode(url)?.kind == .file, "Confirmed Finder service creation of " + type.rawValue)
        }
    }

    func finderChecks() async throws {
        if let index = CommandLine.arguments.firstIndex(of: "--finder-package") {
            guard index + 1 < CommandLine.arguments.count,
                  let host = Bundle(path: CommandLine.arguments[index + 1]) else { throw SmokeFailure("Missing packaged app") }
            try check(PackagedStartup.hasFinderExtension(host), "Packaged Finder extension and service match their host and contain both languages and all templates")
        }
        if CommandLine.arguments.contains("--finder-delivery") {
            let received = try await ProjectReceiver.checkFinder()
            try check(received, "Launch Services delivered a folder and a file to the exact Finder test receiver")
        }
        let fm = FileManager.default
        let scratch = URL(fileURLWithPath: "/private/tmp/PimTapFinder-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: scratch) }
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let images = CommandLine.arguments.contains("--finder-images")
        let root = scratch.appendingPathComponent("研发 ' & $()", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let note = root.appendingPathComponent("计划.md")
        try Data().write(to: note)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let paths = note.path + "\n" + root.path
        try check(FinderMenu.copy(paths, to: board) && board.string(forType: .string) == paths &&
                  board.string(forType: ClipBoard.marker) == "1" &&
                  ClipBoard.read(board, source: "com.apple.finder", options: ClipOptions(recording: true)) == nil,
                  "Finder preserves raw paths on a private pasteboard and excludes its own clipboard history")

        let receiver = FinderMenuReceiver()
        let menus = FinderMenu()
        let selector = #selector(FinderMenuReceiver.selected(_:))
        guard let terminal = FinderNode(ApplicationIdentity.systemTerminal, classify: false) else {
            throw SmokeFailure("No system terminal for Finder fixture")
        }
        let fixture = FinderApplication(bundleID: ApplicationIdentity.terminal, role: .terminal, name: "Terminal", app: terminal)
        func menu(_ selected: [URL], folder: URL? = nil, tools: [FinderApplication] = []) throws -> NSMenu {
            guard let menu = menus.build(container: folder != nil, target: folder, selected: selected,
                                         applications: tools, owner: receiver, selector: selector,
                                         appIcon: { Icons.shared.fileIcon(at: $0) })?.items.first?.submenu
            else { throw SmokeFailure("No native Finder menu") }
            return menu
        }
        let many = try menu([note, root], tools: [fixture])
        try check(many.items.map(\.title) == [L.text("finder.copyPath")], "Multi-selection offers only copy")
        let old = many.items[0].tag
        let blank = try menu([note], folder: root, tools: [fixture])
        try check(blank.items.map(\.title) == [L.text("finder.new"), L.text("finder.openIn")], "Container ignores a stale selection")
        let stale = try menus.take(old, target: root, selected: [note])
        try check(stale == nil, "A stale Finder item never executes a new operation")
        guard let types = blank.items.first?.submenu else { throw SmokeFailure("Missing blank-file submenu") }
        try check(types.items.map(\.title) == FinderFileType.allCases.map(\.title) && types.items.allSatisfy {
            $0.action == selector && $0.target === receiver && $0.keyEquivalent.isEmpty
        }, "All six native items target the principal object without launcher shortcuts")
        let tag = types.items[1].tag
        let choice = try menus.take(tag, target: root, selected: [note])
        let repeated = try menus.take(tag, target: root, selected: [note])
        try check(choice?.0.directory?.url == root && choice?.1 == .new(.md) && repeated == nil,
                  "Finder callback acts on its captured folder only once")

        let child = root.appendingPathComponent("Child", isDirectory: true)
        try fm.createDirectory(at: child, withIntermediateDirectories: false)
        let ghostty = FinderApplication(bundleID: ApplicationIdentity.ghostty, role: .terminal, name: "Ghostty", app: terminal)
        func openTag(_ selected: [URL], folder: URL? = nil) throws -> Int {
            let group = try menu(selected, folder: folder, tools: [ghostty])
            guard let action = group.items.last?.submenu?.items.first(where: { $0.title == ghostty.title }) else {
                throw SmokeFailure("No terminal in the Finder Open In menu")
            }
            return action.tag
        }
        let backgroundTag = try openTag([child], folder: root)
        var queries = 0
        func missingFolder() -> URL? { queries += 1; return nil }
        func staleItems() -> [URL] { queries += 1; return [child] }
        let background = try menus.take(backgroundTag, target: missingFolder(), selected: staleItems())
        try check(background?.1 == .open(ghostty) && background?.0.source == .container &&
                  background.flatMap { ghostty.target(in: $0.0) } == root && queries == 0,
                  "Background Open In uses the clicked folder when Finder drops its target and retains a stale selection")
        let another = try openTag([], folder: root)
        let originalFolder = try menus.take(another, target: child, selected: nil)
        try check(originalFolder.flatMap { ghostty.target(in: $0.0) } == root,
                  "Background Open In never follows a different Finder target after the click")
        let selectedTag = try openTag([child])
        let selected = try menus.take(selectedTag, target: root, selected: [child])
        try check(selected?.1 == .open(ghostty) && selected?.0.source == .items &&
                  selected.flatMap { ghostty.target(in: $0.0) } == child,
                  "An explicit folder selection opens that child, not the container")
        let changedTag = try openTag([child])
        do {
            _ = try menus.take(changedTag, target: root, selected: nil)
            throw SmokeFailure("Lost explicit selection fell back to its container")
        } catch FinderFailure.changed {}
        let replaced = try openTag([], folder: child)
        try fm.moveItem(at: child, to: root.appendingPathComponent("Moved"))
        try fm.createDirectory(at: child, withIntermediateDirectories: false)
        do {
            _ = try menus.take(replaced, target: nil, selected: nil)
            throw SmokeFailure("A replacement folder was opened from an old background menu")
        } catch FinderFailure.changed {}

        let single = try menu([note])
        try check(single.items.map(\.title) == [L.text("finder.copyPath"), L.text("finder.newBeside")],
                  "Single-file wording identifies the parent and omits an empty app group")
        do {
            _ = try menus.take(single.items[0].tag, target: root, selected: [root])
            throw SmokeFailure("Changed Finder selection was accepted")
        } catch FinderFailure.changed {}

        let local = PreferenceStore(directory: scratch.appendingPathComponent("Prefs", isDirectory: true))
        let settings = Settings(store: local, keys: HotKeys(), loginItem: .init(status: { .off }, register: {}, unregister: {}, showSystemSettings: {}))
        defer { settings.close(); settings.keys.stop() }
        var state = FinderExtension.State.off
        var opened = 0
        settings.finderExtension = FinderExtension(state: { state }, manage: { opened += 1 })
        settings.page = .features
        if images {
            settings.panel.ignoresMouseEvents = true
            settings.show(.features)
            try await eventually("Finder settings test window is visible") { settings.panel.isVisible }
        }
        for (size, look, tag) in [(Settings.defaultSize, NSAppearance.Name.aqua, "light"),
                                  (NSSize(width: 544, height: 490), .darkAqua, "narrow-dark")] {
            settings.panel.setContentSize(size)
            settings.panel.appearance = NSAppearance(named: look)
            settings.render()
            guard let button = settings.finderManagement, let label = settings.finderStatus else {
                throw SmokeFailure("Missing Finder status and management action")
            }
            button.scrollToVisible(button.bounds.insetBy(dx: 0, dy: -32))
            try check(button.isEnabled && button.acceptsFirstResponder && button.frame.maxX <= settings.form.width &&
                      button.frame.minX > label.frame.maxX && button.accessibilityLabel() == L.text("finder.managementHelp") &&
                      label.stringValue == state.detail && label.intrinsicContentSize.width <= label.frame.width,
                      "Finder settings fit, remain keyboard accessible and describe the system state at " + tag)
            try capture(settings.surface, "finder-" + L.language + "-" + tag)
            try check(settings.panel.makeFirstResponder(button), "Focus the extension management action")
            if images && button.canBecomeKeyView {
                settings.panel.selectPreviousKeyView(nil)
                settings.panel.selectNextKeyView(nil)
                try check(settings.panel.firstResponder === button && button.showsFocusMark,
                          "Keyboard traversal restores the Finder management focus mark")
            }
            if images {
                settings.panel.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(250))
                let file = output.appendingPathComponent("window-finder-" + L.language + "-" + tag + ".png")
                try captureOwnedWindow(settings.panel.windowNumber, to: file.path)
                print("Finder settings", tag, settings.panel.frame.size, "scale", settings.panel.backingScaleFactor)
            }
            let previous = opened
            try check(settings.key(event(36)) && opened == previous + 1, "Return dispatches only to system management")
            state = .on
            let origin = settings.scroll.contentView.bounds.origin
            settings.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: settings.panel))
            try check(label.stringValue == state.detail && settings.panel.firstResponder === button &&
                      settings.scroll.contentView.bounds.origin == origin, "System return refreshes status without rebuilding or losing focus")
        }
        state = .unavailable
        settings.refreshFinderStatus()
        try check(settings.finderManagement?.isEnabled == false && settings.finderStatus?.stringValue == state.detail,
                  "Missing packaged extension has a recovery message, no fake switch")
        if images {
            settings.panel.orderOut(nil)
            let installed = await Task.detached { FinderApplication.installed() }.value
            print("Finder matches:", installed.map(\.title))
            try check(installed.contains { $0.bundleID == ApplicationIdentity.terminal } &&
                      !installed.contains { ["com.tencent.xinWeChat", "com.tencent.qq", "com.jetbrains.toolbox"].contains($0.bundleID) },
                      "Live installed-app scan recognizes Terminal and excludes unrelated apps")
            let signed = await Task.detached {
                installed.allSatisfy { ApplicationIdentity.trusted($0.app.url, bundleID: $0.bundleID) }
            }.value
            try check(signed, "All displayed apps pass the same full signature check used before opening")
            let actual = try menu([note], tools: installed)
            guard let files = actual.items[1].submenu, let apps = actual.items.last?.submenu else {
                throw SmokeFailure("Missing Finder submenus")
            }
            for (name, source) in [("actions", actual), ("files", files), ("apps", apps)] {
                guard let copy = source.copy() as? NSMenu else { throw SmokeFailure("Cannot copy Finder menu for display") }
                try await Task.sleep(for: .milliseconds(350))
                try await capturePopupMenu(copy, dark: L.language == "en", tag: "finder-" + name)
            }
        }
    }
}
#endif
