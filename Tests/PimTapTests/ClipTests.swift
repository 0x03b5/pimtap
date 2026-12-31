import AppKit
import Testing
@testable import PimTapKit

@MainActor @Test func clipboardRequiresAnIdentifiableUnprotectedEditor() {
    for role in [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, kAXGroupRole, kAXUnknownRole] {
        #expect(PasteTarget.focusKind(role: role, subrole: nil, protected: false, customEditor: true) == .editor)
        #expect(PasteTarget.focusKind(role: role, subrole: nil, protected: true, customEditor: true) == .blocked)
        #expect(PasteTarget.focusKind(role: role, subrole: kAXSecureTextFieldSubrole, protected: false, customEditor: true) == .blocked)
    }
    #expect(PasteTarget.focusKind(role: kAXTextAreaRole, subrole: nil, protected: false, customEditor: false) == .editor)
    for role in [kAXWindowRole, kAXGroupRole, kAXUnknownRole] {
        #expect(PasteTarget.focusKind(role: role, subrole: nil, protected: false, customEditor: false) == .opaque)
    }
    #expect(PasteTarget.focusKind(role: kAXButtonRole, subrole: nil, protected: false, customEditor: true) == .blocked)
}

@MainActor @Test func clipboardWeChatMenuRequiresAnUnmodifiedPasteCommand() {
    for title in ["粘贴", "粘貼", "貼上", "Paste"] {
        #expect(PasteTarget.isPasteCommand(title: title, modifiers: 0, character: "V", virtualKey: nil))
        #expect(PasteTarget.isPasteCommand(title: title, modifiers: 0, character: nil, virtualKey: 9))
        #expect(!PasteTarget.isPasteCommand(title: title, modifiers: 0, character: "C", virtualKey: 8))
        #expect(!PasteTarget.isPasteCommand(title: title, modifiers: 1, character: "v", virtualKey: 9))
    }
    #expect(!PasteTarget.isPasteCommand(title: "Paste and Send", modifiers: 0, character: "V", virtualKey: 9))
}

@MainActor @Test func clipboardWindowFallbackIsLimitedToTheSameWeChatWindow() throws {
    func window(_ id: CGWindowID, pid: pid_t = 11, layer: Int = 0, height: Double = 520) -> [String: Any] {
        [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowNumber as String: id,
         kCGWindowBounds as String: ["Height": height, "Width": 600.0]]
    }
    let ignored = [window(1, pid: 12), window(2, layer: 21), window(3, height: 30), window(0)]
    #expect(PasteTarget.weChatWindow(pid: 11, in: ignored) == nil)
    let initial = try #require(PasteTarget.weChatWindow(pid: 11, in: ignored + [window(39)]))
    #expect(initial == .weChatWindow(39))
    #expect(initial == PasteTarget.weChatWindow(pid: 11, in: [window(39, layer: 3), window(40)]))
    #expect(initial != PasteTarget.weChatWindow(pid: 11, in: [window(40), window(39)]))
    let destination = PasteTarget(app: .current, location: initial)
    #expect(destination.isWeChat)
    let (down, up) = try #require(destination.commandVEvents())
    #expect(down.type == .keyDown && down.flags.contains(.maskCommand))
    #expect(up.type == .keyUp && !up.flags.contains(.maskCommand))
    #expect(down.getIntegerValueField(.keyboardEventKeycode) == 9)
    #expect(up.getIntegerValueField(.keyboardEventKeycode) == 9)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let before = PasteTarget.InputStamp { _ in 7 }
    board.setString("fixture", forType: .string)
    #expect(destination.canDeliver(board: board, count: board.changeCount, input: before, now: before))
    board.clearContents()
    board.setData(Data([1]), forType: .png)
    let count = board.changeCount
    #expect(destination.canDeliver(board: board, count: count, input: before, now: before))
    #expect(!destination.canDeliver(board: board, count: count, input: nil, now: before))
    for type in [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown] {
        let after = PasteTarget.InputStamp { $0 == type ? 8 : 7 }
        #expect(!destination.canDeliver(board: board, count: count, input: before, now: after))
    }
    board.clearContents()
    board.setData(Data([2]), forType: .png)
    #expect(!destination.canDeliver(board: board, count: count, input: before, now: before))
}

@MainActor @Test func clipboardImageOffersPNGAndTIFFAsOnePrivateItem() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 23, pixelsHigh: 17,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    var red = [255, 0, 0, 255]
    bitmap.setPixel(&red, atX: 7, y: 3)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    #expect(ClipBoard.write(Clip(png: png), to: board, rich: false))
    let count = board.changeCount
    let items = try #require(board.pasteboardItems)
    #expect(items.count == 1)
    let item = try #require(items.first)
    #expect(!item.types.contains(.fileURL) && !item.types.contains(.string))
    #expect(item.types.contains(.tiff))
    let tiff = try #require(item.data(forType: .tiff))
    let decoded = try #require(NSBitmapImageRep(data: tiff))
    #expect(decoded.pixelsWide == 23 && decoded.pixelsHigh == 17)
    var pixel = [Int](repeating: 0, count: decoded.samplesPerPixel)
    decoded.getPixel(&pixel, atX: 7, y: 3)
    #expect(pixel == red)
    decoded.getPixel(&pixel, atX: 0, y: 0)
    #expect(pixel.last == 0)
    #expect(item.data(forType: .png) == png)
    #expect(board.changeCount == count)
    #expect(ClipBoard.read(board, source: "org.fixture.Editor", options: ClipOptions(recording: true)) == nil)
    #expect(ClipBoard.copy("sample", to: board))
    #expect(board.data(forType: .png) == nil && board.data(forType: .tiff) == nil)
}

@MainActor @Test func clipboardPrivacyDependsOnSourceAndMarkers() throws {
    var options = ClipOptions(recording: true, excluded: ["org.fixture.Private"])
    let legacy = try JSONDecoder().decode(ClipOptions.self, from: JSONEncoder().encode(options))
    #expect(legacy.filtersCopies)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let sample = "RELEASE_KEY=synthetic-test-only"
    func read(_ app: String) -> Clip? { ClipBoard.read(board, source: app, options: options) }
    board.setString(sample, forType: .string)
    #expect(read("org.fixture.Editor")?.text == sample)
    for source in ["com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "org.fixture.Private"] {
        #expect(read(source) == nil)
        options.unfiltered = true
        #expect(read(source)?.text == sample)
        #expect(options.excludes(source)) // Paste destinations stay restricted.
        options.unfiltered = false
    }
    for type in ClipBoard.blocked.subtracting([ClipBoard.marker]) {
        let item = NSPasteboardItem()
        item.setString(sample, forType: .string)
        item.setString("1", forType: type)
        board.clearContents()
        #expect(board.writeObjects([item]))
        #expect(read("org.fixture.Editor") == nil)
        options.unfiltered = true
        #expect(read("org.fixture.Editor")?.text == sample)
        options.unfiltered = false
    }
    let declared = NSPasteboardItem()
    declared.setString(sample, forType: .string)
    declared.setString("org.fixture.Private", forType: .init("org.nspasteboard.source"))
    board.clearContents()
    #expect(board.writeObjects([declared]))
    #expect(read("org.fixture.Editor") == nil)
    options.unfiltered = true
    #expect(read("org.fixture.Editor")?.text == sample)
    #expect(ClipBoard.write(Clip(text: sample), to: board, rich: false))
    #expect(read("org.fixture.Editor") == nil)
}

@MainActor @Test func clipboardUnfilteredRespectsConsentAndSystemAccess() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let monitor = ClipMonitor(store: store, board: board)
    defer { monitor.stop() }
    var source: String? = "org.fixture.Editor"
    monitor.frontmost = { source }
    monitor.secureInput = { true }
    monitor.permissionCheck = { _ in false }
    func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
        monitor.tick()
    }
    try #require(store.update { $0.clips.recording = true })
    monitor.start()
    copy("filtered")
    try #require(store.update { $0.clips.unfiltered = true })
    monitor.start()
    monitor.tick()
    #expect(monitor.library.history.isEmpty)
    source = "org.fixture.Other"
    copy("new")
    #expect(monitor.library.history.first?.source == "")
    source = nil
    copy("unknown")
    monitor.permissionCheck = { _ in true }
    copy("denied")
    monitor.permissionCheck = { _ in false }
    monitor.tick()
    try #require(store.update { $0.clips.recording = false })
    monitor.start()
    copy("paused")
    #expect(monitor.library.history.map(\.text) == ["unknown", "new"])
}

@MainActor @Test func clipboardReceivesOnlyCopiedScreenshotsOnce() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let monitor = ClipMonitor(store: store, board: board)
    let capture = CaptureController()
    capture.screenshotCopied = monitor.recordScreenshot
    monitor.frontmost = { "org.fixture.Editor" }
    monitor.secureInput = { false }
    var updates = 0
    monitor.changed = { updates += 1 }
    monitor.start()
    defer { monitor.stop() }
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 31, pixelsHigh: 15,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    let png = try CaptureFiles.encode([#require(bitmap.cgImage)])
    _ = try capture.copyScreenshot(png, to: board)
    #expect(board.data(forType: .png) == png && monitor.library.history.isEmpty)
    try #require(store.update { $0.clips.recording = true })
    monitor.start()
    _ = try capture.copyScreenshot(png, to: board)
    let original = try #require(monitor.library.history.first)
    #expect(original.png == png && original.sourceName == AppLocations.current.name)
    monitor.tick()
    #expect(updates == 1 && monitor.library.history.count == 1)
    #expect(ClipLibrary(directory: fixture.root).history.first?.png == png)
    try #require(store.update { $0.clips.unfiltered = true })
    _ = try capture.copyScreenshot(png, to: board)
    monitor.tick()
    #expect(updates == 2 && monitor.library.history.map(\.id) == [original.id])
    #expect(ClipBoard.write(original, to: board, rich: false))
    monitor.tick()
    #expect(updates == 2)
    #expect(monitor.recordScreenshot(Data(count: 6 * 1024 * 1024 + 1)) == L.text("capture.copiedOverHistoryLimit"))
    try #require(store.update { $0.setEnabled(false, for: .clipboard) })
    _ = try capture.copyScreenshot(png, to: board)
    #expect(updates == 2)
}

@MainActor @Test func clipboardAccessFollowsSystemPolicy() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let monitor = ClipMonitor(store: PreferenceStore(directory: fixture.root), board: board)
    #expect(!monitor.needsPermission)
    if #available(macOS 15.4, *) {
        #expect(!ClipMonitor.legacyPermissionRequired(board))
        #if canImport(AppKit, _version: 2600)
        for policy in [NSPasteboard.AccessBehavior.default, .alwaysAllow, .ask, .alwaysDeny] {
            #expect(ClipMonitor.needsPermission(for: policy.rawValue) == (policy == .ask || policy == .alwaysDeny))
        }
        #endif
    }
}

@MainActor @Test func clipboardMonitorSkipsBlockedCopiesAndResumesWithNewContent() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let store = PreferenceStore(directory: fixture.root)
    try #require(store.update { $0.clips.recording = true })
    let monitor = ClipMonitor(store: store, board: board)
    var policy = 0
    var reads = 0
    monitor.permissionCheck = { _ in ClipMonitor.needsPermission(for: policy) }
    monitor.secureInput = { false }
    monitor.frontmost = { "org.fixture.Editor" }
    monitor.read = { board, app, options in
        reads += 1
        if policy == 0 { policy = 1 }
        return ClipBoard.read(board, source: app, options: options)
    }
    var transitions = 0
    monitor.permissionChanged = { transitions += 1 }
    monitor.start()
    defer { monitor.stop() }
    func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
        monitor.tick()
    }
    copy("first")
    #expect(reads == 1 && transitions == 1 && monitor.needsPermission)
    for blocked in [1, 3, 99] {
        policy = blocked
        copy("private")
    }
    #expect(reads == 1 && monitor.library.history.map(\.text) == ["first"])
    let controller = ClipController(store: store, monitor: monitor)
    controller.reload()
    #expect(controller.view.status.image != nil && controller.view.status.accessibilityHelp() != nil)
    policy = 2
    monitor.tick()
    #expect(reads == 1)
    copy("new")
    controller.reload()
    #expect(controller.view.status.image == nil)
    #expect(reads == 2 && monitor.library.history.map(\.text) == ["new", "first"])
}

@MainActor @Test func clipsAreOptInAndDoNotChangeOldSettings() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    #expect(store.update { $0.configured = true })
    let legacy = PreferenceStore(directory: f.root)
    #expect(!legacy.readOnly && !legacy.value.clips.recording)
    #expect(legacy.value.clips.shortcut?.display == "⌥V")
    #expect(legacy.update { $0.clips.shortcut = nil; $0.clips.excluded = ["org.fixture.Private"] })
    let prefs = PreferenceStore(directory: f.root).value
    #expect(prefs.clips.shortcut == nil && prefs.clips.excludes("org.fixture.private"))
    #expect(prefs.clips.excludes("com.apple.Passwords") && prefs.clips.excludes(""))
    #expect(Query("Snippet").entry == .clipboard && Query("剪贴板").entry == .clipboard)
    #expect(Query("clip", scope: .category(.files)).entry == nil)
    let library = ClipLibrary(directory: f.root)
    #expect(!library.refresh(prefs.clips, adding: Clip(text: "skipped")))
    #expect(library.history.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("Clipboard.noindex").path))
}

@MainActor @Test func clipRetentionAndIndependentSavedCopy() throws {
    let f = try Fixture()
    defer { f.remove() }
    let library = ClipLibrary(directory: f.root)
    let epoch = Date(timeIntervalSince1970: 5000000)
    var options = ClipOptions(recording: true, days: 7, count: 2)
    func copy(_ text: String, _ time: TimeInterval, rtf: Data? = nil) {
        library.refresh(options, adding: Clip(source: "org.demo.Notes", text: text, rtf: rtf), now: epoch.addingTimeInterval(time))
    }
    copy("hello\nworld", 0)
    let first = try #require(library.history.first)
    copy("second", 1)
    copy("hello\nworld", 2)
    #expect(library.history.map(\.id).first == first.id && library.history.count == 2)
    copy("hello\nworld", 3, rtf: Data("styled".utf8))
    #expect(library.history.count == 2 && library.history.last?.id == first.id)
    let group = library.saved.groups[0].id
    let saved = try #require(library.save(first, group: group, now: epoch.addingTimeInterval(4)))
    #expect(saved != first.id && library.saved.items.first?.source.isEmpty == true)
    #expect(library.rows(.all, search: "hello world").count == 3)
    #expect(library.rows(.history, search: "notes").count == 2)
    #expect(library.rows(.group(group), search: "notes").isEmpty)
    options.recording = false
    library.refresh(options, now: epoch.addingTimeInterval(604802))
    #expect(library.history.count == 1)
    library.refresh(options, now: epoch.addingTimeInterval(604803))
    #expect(library.history.isEmpty)
    #expect(library.clear())
    let restored = ClipLibrary(directory: f.root)
    #expect(restored.rows(.all, search: "").map(\.id) == [saved])
    #expect(restored.saved.items.first?.text == "hello\nworld")
    let permissions = try FileManager.default.attributesOfItem(atPath: f.root.appendingPathComponent("Clipboard.noindex/Snippets.plist").path)
    #expect(permissions[.posixPermissions] as? Int == 0o600)
}

@MainActor @Test func groupSortEditSearchAndRestore() throws {
    let f = try Fixture()
    defer { f.remove() }
    let library = ClipLibrary(directory: f.root)
    let work = ClipGroup(name: "工作", color: 2)
    let general = library.saved.groups[0]
    #expect(library.edit { $0.groups.append(work); $0.move(work.id, to: general.id) })
    #expect(library.saved.groups.first == work)
    #expect(!library.edit { $0.groups.append(ClipGroup(name: "工作", color: 3)) })
    #expect(!library.edit { $0.groups.append(ClipGroup(name: "全部", color: 3)) })
    let id = try #require(library.save(Clip(title: "周报", text: "第一行\n第二行"), group: work.id))
    #expect(library.rows(.group(work.id), search: "zhoubao gz").first?.id == id)
    let snapshot = library.saved
    var changed = snapshot.items[0]
    changed.text = "new"
    #expect(library.save(changed, group: work.id) == id)
    #expect(library.edit { $0.merge(snapshot); $0.removeGroup(work.id) })
    let live = ClipLibrary(directory: f.root)
    #expect(live.saved.groups == [general] && live.saved.items.count == 1)
    #expect(live.saved.items.first?.text == "new" && live.saved.items.first?.group == general.id)
    #expect(live.delete(changed))
    #expect(live.edit { $0.merge(snapshot); $0.merge(snapshot) })
    #expect(live.saved.items == snapshot.items)
}

@MainActor @Test func clipDamageDoesNotOverwriteOrBlockTheOtherStore() throws {
    let f = try Fixture()
    defer { f.remove() }
    let broken = try f.file("Clipboard.noindex/Snippets.plist", text: "unreadable")
    let library = ClipLibrary(directory: f.root)
    #expect(library.problem != nil)
    #expect(library.save(Clip(text: "replacement"), group: library.saved.groups[0].id) == nil)
    #expect(try Data(contentsOf: broken) == Data("unreadable".utf8))
    #expect(library.refresh(ClipOptions(recording: true), adding: Clip(text: "sample")))
    #expect(!library.refresh(ClipOptions(recording: true), adding: Clip(text: String(repeating: "a", count: 524289))))
    #expect(library.history.count == 1)
}
