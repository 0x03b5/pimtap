import Foundation
import Testing
@testable import PimTapKit

private extension Fixture {
    func portableApp(_ name: String, _ bundle: String) throws -> Item {
        let url = try folder(name + ".app").url
        let info = try file(name + ".app/Contents/Info.plist")
        let properties = ["CFBundleIdentifier": bundle, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: properties, format: .xml, options: 0).write(to: info)
        return try #require(AppCatalog.application(at: url))
    }
}

@Test func portableFormatOnlyIncludesExplicitShareableValues() throws {
    let f = try Fixture()
    defer { f.remove() }
    let app = try f.portableApp("PrivateTitle", "test.fixed")
    let file = try f.folder("PrivateFolder")
    var prefs = Preferences()
    prefs.pins = [file]
    prefs.recents = [file]
    prefs.shortcut = .suggested
    prefs.expanded = true
    prefs.mode = .files
    prefs.fileRoots = [file.url]
    prefs.bookmarkSources = [BookmarkSource(id: UUID(), location: file.url, browser: .chrome, profile: "PrivateProfile")]
    prefs.editBinding(for: app) { $0.alias = "作图"; $0.shortcut = .suggested }
    prefs.editBinding(for: Item(file)) { $0.alias = "秘密文件" }
    prefs.appRoots = [f.root]
    let preview = SharedPreferences.Export(prefs, applications: [app])
    let package = try preview.file(including: IndexSet(preview.rows.indices))
    let text = String(decoding: try package.encoded(), as: UTF8.self)
    #expect(package.applications == [.init(bundleID: "test.fixed", alias: "作图")])
    for excluded in ["Private", "秘密文件", "http", "file:", "/", "identity", "recent", "shortcut", "bookmark", "mode", "learning"] {
        #expect(!text.contains(excluded))
    }
    let destination = f.root.appendingPathComponent("shared.json")
    try package.write(destination, excluding: file.url)
    #expect(try SharedPreferences.read(destination) == package)
    let permission = try FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions] as? Int
    #expect(permission == 0o600)
    #expect(throws: SharedPreferences.Problem.save) { try package.write(file.url.appendingPathComponent("settings.json"), excluding: file.url) }
    let link = f.root.appendingPathComponent("alias.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
    #expect(throws: SharedPreferences.Problem.unavailable) { try SharedPreferences.read(link) }
    #expect(throws: SharedPreferences.Problem.save) { try package.write(link, excluding: file.url) }
    #expect(try SharedPreferences.read(destination) == package)
}

@Test func malformedPreferenceFilesNeverBecomePlans() throws {
    let valid = #"{"portableSchema":1,"keyboardNavigation":true,"expanded":false,"applications":[{"bundleID":"test.fixed","alias":"abc"}]}"#
    #expect(try SharedPreferences.decode(Data(valid.utf8)).keyboardNavigation)
    for input in ["", "{}", "null", "{}[]", "not JSON", valid.replacingOccurrences(of: ":1,", with: ":2,"),
                  valid.replacingOccurrences(of: "true", with: "1"), valid.replacingOccurrences(of: "true", with: "true,\"mode\":\"apps\""),
                  valid.replacingOccurrences(of: "abc", with: "abc\",\"path\":\"private"),
                  valid.replacingOccurrences(of: "abc", with: "abc\"},{\"bundleID\":\"test.other\",\"alias\":\"AbC"),
                  valid.replacingOccurrences(of: "abc", with: "abc\"},{\"bundleID\":\"test.fixed\",\"alias\":\"xyz"),
                  valid.replacingOccurrences(of: "test.fixed", with: "../a"), String(repeating: " ", count: SharedPreferences.maxBytes) + valid] {
        #expect(throws: SharedPreferences.Problem.invalid) { try SharedPreferences.decode(Data(input.utf8)) }
    }
    for bad in ["", " abc", "'file", ",doc", "http://example.invalid", "x/y", "～／目录", "ｈｔｔｐｓ：／／example.invalid", "abc\\n", "a\\u202Eb", String(repeating: "b", count: 65)] {
        let data = Data(valid.replacingOccurrences(of: "abc", with: bad).utf8)
        #expect(throws: SharedPreferences.Problem.invalid) { try SharedPreferences.decode(data) }
    }
}

@MainActor @Test func portablePreferencesResolveUniqueLocalAppsAndUndoSelectively() throws {
    let first = try Fixture(), second = try Fixture()
    defer { first.remove(); second.remove() }
    var shared = Preferences()
    shared.appRoots = [first.root]
    var sourceApps: [Item] = []
    shared.expanded = true
    shared.keyboardNavigation = true
    for (id, name) in [("test.unique", "art"), ("test.missing", "ms"), ("test.twins", "tt"), ("test.busy", "bb"), ("test.old", "new")] {
        let source = try first.portableApp(name, id)
        sourceApps.append(source)
        shared.editBinding(for: source) { $0.alias = name }
    }
    let app = try second.portableApp("新名称", "test.unique")
    let existing = try second.portableApp("Local", "test.old")
    let apps = try [app, existing, second.portableApp("Work", "test.twins"), second.portableApp("Home", "test.twins"), second.portableApp("Busy", "test.busy")]
    let file = try second.folder("LocalOnly")
    let store = PreferenceStore(directory: second.root)
    try #require(store.update {
        $0.appRoots = [second.root]; $0.fileRoots = [second.root]; $0.shortcut = .suggested; $0.mode = .files
        $0.editBinding(for: app) { $0.shortcut = .suggested }
        $0.editBinding(for: existing) { $0.alias = "local" }
        $0.editBinding(for: Item(file)) { $0.alias = "BB" }
    })
    let bindings = store.value.bindings
    let preview = SharedPreferences.Export(shared, applications: sourceApps)
    let delta = try PreferenceImport(preview.file(including: IndexSet(preview.rows.indices)), local: store.value, applications: apps)
    #expect(delta.skipped.count == 3 && delta.changes.count == 4)
    #expect(delta.changes.filter(\.selectedByDefault).map(\.after) == ["art"])
    let proposed = IndexSet(delta.changes.indices.filter { !delta.changes[$0].isReplacement })
    let receipt = try delta.apply(proposed, in: store, applications: apps)
    let result = try Preferences.read(from: store.file)
    #expect(result.expanded && result.keyboardNavigation && result.mode == .files && result.shortcut == .suggested)
    #expect(result.aliases == ["art": app.id, "bb": file.id, "local": existing.id])
    #expect(result.bindings.first?.shortcut == .suggested && result.fileRoots == [second.root])
    store.update { $0.mode = .apps }
    try receipt.undo(in: store, applications: apps)
    #expect(store.value.bindings == bindings && !store.value.expanded && !store.value.keyboardNavigation)
    #expect(store.value.mode == .apps)
    let overwrite = try delta.apply(IndexSet(delta.changes.indices), in: store, applications: apps)
    #expect(store.value.aliases["new"] == existing.id)
    store.update { $0.editBinding(for: existing) { $0.alias = "later" } }
    let changed = try Data(contentsOf: store.file)
    #expect(throws: SharedPreferences.Problem.stale) { try overwrite.undo(in: store, applications: apps) }
    #expect(try Data(contentsOf: store.file) == changed)
}

@MainActor @Test func preferenceImportFailsClosedWhenPreviewOrFileChanges() throws {
    let f = try Fixture()
    defer { f.remove() }
    let app = try f.portableApp("Target", "test.target")
    let store = PreferenceStore(directory: f.root)
    store.update { $0.appRoots = [f.root] }
    let source = SharedPreferences(portableSchema: 1, expanded: true, keyboardNavigation: false,
                                   applications: [.init(bundleID: "test.target", alias: "abc")])
    let plan = PreferenceImport(source, local: store.value, applications: [app])
    let before = try Data(contentsOf: store.file)
    let locked = PreferenceStore(directory: f.root, readOnly: true)
    let all = IndexSet([0,1])
    #expect(throws: SharedPreferences.Problem.readOnly) { try plan.apply(all, in: locked, applications: [app]) }
    #expect(throws: SharedPreferences.Problem.stale) { try plan.apply(all, in: store, applications: []) }
    let clone = try f.portableApp("Copy", "test.target")
    #expect(throws: SharedPreferences.Problem.stale) { try plan.apply(all, in: store, applications: [app, clone]) }
    try FileManager.default.moveItem(at: try #require(app.object.local?.url), to: f.root.appendingPathComponent("Old.app"))
    _ = try f.portableApp("Target", "test.target")
    #expect(throws: SharedPreferences.Problem.stale) { try plan.apply(all, in: store, applications: [app]) }
    #expect(try Data(contentsOf: store.file) == before)
    try FileManager.default.moveItem(at: store.file, to: f.root.appendingPathComponent("backup.json"))
    try FileManager.default.createDirectory(at: store.file, withIntermediateDirectories: false)
    #expect(throws: SharedPreferences.Problem.save) { try plan.apply(IndexSet(integer: 0), in: store, applications: []) }
    #expect(!store.value.expanded)
    #expect(try !FileManager.default.contentsOfDirectory(atPath: f.root.path).contains { $0.hasPrefix(".pimtap-") })
}

@Test func exportRequiresUniqueLiveApplicationAndExplicitlySelectedRows() throws {
    let f = try Fixture()
    defer { f.remove() }
    let a = try f.portableApp("A", "demo.one"), b = try f.portableApp("B", "demo.two")
    let twin = try f.portableApp("Other", "DEMO.one")
    var prefs = Preferences()
    prefs.editBinding(for: a) { $0.alias = "secretnick" }
    prefs.editBinding(for: b) { $0.alias = "keep" }
    #expect(SharedPreferences.Export(prefs, applications: [a,b]).rows.isEmpty)
    prefs.appRoots = [f.root]
    let preview = SharedPreferences.Export(prefs, applications: [a,b])
    #expect(preview.rows.count == 2)
    let onlyB = try preview.file(including: IndexSet(integer: 1))
    #expect(onlyB.applications == [.init(bundleID: "demo.two", alias: "keep")])
    #expect(try !String(decoding: onlyB.encoded(), as: UTF8.self).contains("secretnick"))
    #expect(try preview.file(including: []).applications.isEmpty)
    #expect(throws: SharedPreferences.Problem.stale) { try preview.file(including: IndexSet(integer: 9)) }
    #expect(SharedPreferences.Export(prefs, applications: [a,b,twin]).skipped == 1)
    prefs.editBinding(for: twin) { $0.alias = "not/shared" }
    #expect(SharedPreferences.Export(prefs, applications: [a,b]).skipped == 2)
    try FileManager.default.removeItem(at: #require(b.object.local?.url))
    #expect(SharedPreferences.Export(prefs, applications: [b]).rows.isEmpty)
    let replacement = try f.portableApp("B", "demo.two")
    #expect(SharedPreferences.Export(prefs, applications: [replacement]).rows.isEmpty)
}

@MainActor @Test func undoCanRemoveAnImportedAliasAfterTheAppDisappears() throws {
    let f = try Fixture()
    defer { f.remove() }
    let app = try f.portableApp("Target", "test.removed")
    let store = PreferenceStore(directory: f.root)
    store.update { $0.appRoots = [f.root] }
    let file = SharedPreferences(portableSchema: 1, expanded: true, keyboardNavigation: false,
                                 applications: [.init(bundleID: "test.removed", alias: "gone")])
    let delta = PreferenceImport(file, local: store.value, applications: [app])
    let receipt = try delta.apply(IndexSet(delta.changes.indices), in: store, applications: [app])
    try FileManager.default.removeItem(at: #require(app.object.local?.url))
    try receipt.undo(in: store, applications: [])
    #expect(!store.value.expanded && store.value.bindings.isEmpty)
}

@MainActor @Test func configurationBackupRoundTripAndSelectiveUndo() throws {
    let f = try Fixture()
    defer { f.remove() }
    let app = try f.portableApp("PrivateApp", "org.example.app")
    let other = try f.portableApp("Other", "org.example.other")
    let privateFolder = try f.folder("PrivateFolder")
    var source = Preferences()
    source.mode = .files
    source.directCalculation = true
    source.expanded = true
    source.keyboardNavigation = true
    source.showThumbnails = false
    source.learning = false
    source.mouseScreen = false
    source.shortcut = .alternate
    source.appRoots = [f.root]
    source.bookmarks = [.chrome: .direct]
    source.browserFolderGrants = [.chrome: Data("secret".utf8)]
    source.bookmarkSources = [.init(id: UUID(), location: privateFolder.url, browser: .safari, profile: "Secret")]
    source.cloudBackup = try CloudBackup(directory: privateFolder.url, excluding: f.root.appendingPathComponent("Prefs")) { _ in true }
    source.recents = [privateFolder]
    source.pins = [privateFolder]
    source.editBinding(for: Item(privateFolder)) { $0.alias = "私人" }
    source.editBinding(for: app) { $0.alias = "工具"; $0.shortcut = .suggested }
    source.editBinding(for: other) { $0.shortcut = .space }
    let apps = [app, other]
    let plan = SharedPreferences.Export(source, applications: apps, includeConfiguration: true, includeExclusions: false)
    let file = try plan.file(including: IndexSet(plan.rows.indices))
    #expect(file.portableSchema == 2 && file.configuration?.launcher == .alternate)
    #expect(file.configuration?.shortcuts == ["org.example.app": .suggested, "org.example.other": .space])
    #expect(try plan.file(including: []).configuration?.shortcuts.isEmpty == true)
    let bytes = try file.encoded()
    #expect(try SharedPreferences.decode(bytes) == file)
    let json = String(decoding: bytes, as: UTF8.self)
    for token in ["browser", "bookmark", "Private", "私人", "Secret", "cloudBackup", "file:", "identity", "recents", "pins", "Roots"] {
        #expect(!json.contains(token))
    }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.appRoots = [f.root]; $0.pins = [privateFolder]; $0.fileRoots = [f.root] }
    let delta = PreferenceImport(file, local: store.value, applications: apps)
    #expect(delta.changes.filter(\.selectedByDefault).map(\.after) == ["工具"])
    let fields = IndexSet(delta.changes.indices.filter { if case .shortcut = delta.changes[$0].field { return false }; return true })
    let receipt = try delta.apply(fields, in: store, applications: apps)
    let saved = try Preferences.read(from: store.file)
    #expect(saved.mode == .files && saved.directCalculation == true && saved.expanded && saved.keyboardNavigation)
    #expect(!saved.showThumbnails && !saved.learning && !saved.mouseScreen)
    #expect(saved.pins == [privateFolder] && saved.shortcut == nil && saved.cloudBackup == nil)
    #expect(saved.aliases["工具"] == app.id && saved.bindings.first?.shortcut == nil)
    try receipt.undo(in: store, applications: apps)
    #expect(store.value.bindings.isEmpty && store.value.mode == .mixed && store.value.directCalculation == nil)
    #expect(store.value.showThumbnails && store.value.learning && store.value.mouseScreen)
}

@Test func configurationBackupRejectsUnknownOrUnsafeFields() throws {
    var prefs = Preferences()
    prefs.shortcut = .suggested
    let plan = SharedPreferences.Export(prefs, applications: [], includeConfiguration: true)
    let file = try plan.file(including: [])
    let original = try #require(JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any])
    let config = try #require(original["configuration"] as? [String: Any])
    let launcher = try #require(config["launcher"] as? [String: Any])
    for patch: [String: Any] in [["unknown": true], ["mode": "future"], ["launcher": ["code": 500, "modifiers": 0]],
                                 ["shortcuts": ["../bad": launcher]], ["shortcuts": ["test.duplicate": launcher]]] {
        var modified = original
        modified["configuration"] = config.merging(patch) { _, new in new }
        let data = try JSONSerialization.data(withJSONObject: modified)
        #expect(throws: SharedPreferences.Problem.invalid) { try SharedPreferences.decode(data) }
    }
    for version in [1, 3] {
        var modified = original
        modified["portableSchema"] = version
        let data = try JSONSerialization.data(withJSONObject: modified)
        #expect(throws: SharedPreferences.Problem.invalid) { try SharedPreferences.decode(data) }
    }
}

@MainActor @Test func configurationBackupSkipsConflictsAndRejectsStaleSelection() throws {
    let f = try Fixture()
    defer { f.remove() }
    let app = try f.portableApp("A", "test.a")
    var prefs = Preferences()
    prefs.shortcut = .alternate
    prefs.mode = .files
    let package = try SharedPreferences.Export(prefs, applications: [], includeConfiguration: true).file(including: [])
    let store = PreferenceStore(directory: f.root)
    store.update { $0.appRoots = [f.root]; $0.editBinding(for: app) { $0.shortcut = .alternate } }
    let delta = PreferenceImport(package, local: store.value, applications: [app])
    #expect(delta.skipped.count == 1 && delta.changes.count == 1)
    store.update { $0.mode = .apps }
    #expect(throws: SharedPreferences.Problem.stale) { try delta.apply([0], in: store, applications: [app]) }
    #expect(store.value.mode == .apps && store.value.bindings.first?.shortcut == .alternate)
}
