import AppKit
import Testing
@testable import PimTapKit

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
