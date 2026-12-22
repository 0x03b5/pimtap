import Foundation
import Testing
@testable import PimTapKit

@MainActor @Test func backupLocationsRoundTripMapsFoldersReordersPinsAndUndoes() throws {
    let f = try Fixture()
    defer { f.remove() }
    let from = try f.folder("old"), to = try f.folder("new")
    let oldFile = try #require(DiskObject.read(f.file("old/报告 #1.txt", text: "private contents")))
    let newFile = try #require(DiskObject.read(f.file("new/报告 #1.txt")))
    let originalFolder = try f.folder("old/子目录"), mappedFolder = try f.folder("new/子目录")
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    let app = try #require(finder.object.local)
    var source = Preferences()
    source.addRoot(from, to: \.fileRoots)
    source.pins = [oldFile, app, originalFolder, from]
    source.recents = [try f.folder("private recent")]
    let plan = SharedPreferences.Export(source, applications: [finder], includeConfiguration: true, includeExclusions: false)
    #expect(plan.locations.map(\.kind) == [.search, .file, .app, .folder, .folder])
    let bytes = try plan.file(including: []).encoded()
    let file = try SharedPreferences.decode(bytes)
    #expect(file.portableSchema == 3)
    let text = String(decoding: bytes, as: UTF8.self)
    for token in ["private contents", "private recent", "identity", "volume", "Finder.app", "chosenRoots", "bookmark"] {
        #expect(!text.contains(token))
    }
    #expect(try plan.file(including: [], locations: []).portableSchema == 2)
    #expect(try plan.file(including: [], locations: [2]).locations?.map(\.kind) == [.app])
    #expect(SharedPreferences.Export(source, applications: [finder]).locations.isEmpty)
    let store = PreferenceStore(directory: try f.folder("settings").url)
    let local = try f.folder("local")
    store.update {
        $0.searchHome = false
        $0.addRoot(local, to: \.fileRoots)
        $0.pins = [local, app]
    }
    let before = store.value
    let delta = PreferenceImport(file, local: store.value, applications: [finder], mappings: [from.url.path: to])
    #expect(delta.skipped.isEmpty)
    #expect(delta.locations.rows.map(\.disk.id) == [to, newFile, app, mappedFolder, to].map(\.id))
    #expect(throws: SharedPreferences.Problem.scope) { try delta.apply([], locations: [1], in: store, applications: [finder]) }
    #expect(store.value.pins == before.pins && store.value.fileRoots == before.fileRoots)
    let receipt = try delta.apply([], locations: IndexSet(delta.locations.rows.indices), in: store, applications: [finder])
    let restored = try Preferences.read(from: store.file)
    #expect(restored.fileRoots == [local.url, to.url])
    #expect(restored.chosenRoots?.last?.identity == to.identity)
    #expect(restored.pins.map(\.id) == [newFile, app, mappedFolder, to, local].map(\.id))
    #expect(!restored.searchHome && restored.recents.isEmpty)
    store.update { $0.mode = .apps }
    try receipt.undo(in: store, applications: [finder])
    #expect(store.value.fileRoots == before.fileRoots && store.value.chosenRoots == before.chosenRoots)
    #expect(store.value.pins == before.pins && store.value.mode == .apps)
}

@MainActor @Test func backupLocationsRequireScopeRejectStaleIdentitiesAndPreserveLocalEdits() throws {
    let f = try Fixture()
    defer { f.remove() }
    let root = try f.folder("docs")
    let file = try #require(DiskObject.read(f.file("docs/f.txt")))
    var prefs = Preferences()
    prefs.expanded = true
    prefs.addRoot(root, to: \.fileRoots)
    prefs.pins = [file]
    let package = try SharedPreferences.Export(prefs, applications: [], includeConfiguration: true).file(including: [])
    let store = PreferenceStore(directory: try f.folder("prefs").url)
    store.update { $0.searchHome = false }
    let skipped = PreferenceImport(package, local: store.value, applications: [])
    #expect(skipped.locations.rows.isEmpty && skipped.skipped.count == 2)
    let plan = PreferenceImport(package, local: store.value, applications: [], mappings: [root.url.path: root])
    try FileManager.default.moveItem(at: file.url, to: root.url.appendingPathComponent("old"))
    _ = try f.file("docs/f.txt")
    #expect(throws: SharedPreferences.Problem.stale) { try plan.apply([0], locations: [0, 1], in: store, applications: []) }
    #expect(!store.value.expanded && store.value.fileRoots.isEmpty)
    let receipt = try plan.apply([], locations: [0], in: store, applications: [])
    store.update { $0.pins = [root] }
    #expect(throws: SharedPreferences.Problem.stale) { try receipt.undo(in: store, applications: []) }
    #expect(store.value.fileRoots == [root.url] && store.value.pins == [root])
    try FileManager.default.moveItem(at: root.url, to: f.root.appendingPathComponent("moved"))
    _ = try f.folder("docs")
    let another = PreferenceStore(directory: try f.folder("more").url)
    another.update { $0.searchHome = false }
    #expect(throws: SharedPreferences.Problem.stale) { try plan.apply([], locations: [0], in: another, applications: []) }
    #expect(another.value.fileRoots.isEmpty)
}

@MainActor @Test func backupLocationsRespectExclusionsRecentsAndPinLimit() throws {
    let f = try Fixture()
    defer { f.remove() }
    let root = try f.folder("docs")
    let file = try #require(DiskObject.read(f.file("docs/chosen.txt")))
    let excluded = try #require(DiskObject.read(f.file("docs/private.jpg")))
    var source = Preferences()
    source.addRoot(root, to: \.fileRoots)
    source.pins = [file, excluded]
    let package = try SharedPreferences.Export(source, applications: [], includeConfiguration: true).file(including: [])
    let store = PreferenceStore(directory: try f.folder("prefs").url)
    let local = try (0..<20).map { try f.folder("docs/dir-\($0)") }
    store.update {
        $0.addRoot(root, to: \.fileRoots)
        $0.excludedSuffixes = "jpg"
        $0.recentEnabled = true
        $0.recents = [file]
        $0.pins = local
    }
    let plan = PreferenceImport(package, local: store.value, applications: [])
    #expect(plan.locations.rows.map(\.disk) == [file] && plan.skipped.count == 1)
    #expect(throws: SharedPreferences.Problem.pinLimit) { try plan.apply([], locations: [0], in: store, applications: []) }
    #expect(store.value.pins == local && store.value.recents == [file])
    store.update { $0.pins.removeLast() }
    let ready = PreferenceImport(package, local: store.value, applications: [])
    let receipt = try ready.apply([], locations: [0], in: store, applications: [])
    #expect(store.value.pins.first == file && store.value.recents.isEmpty)
    try receipt.undo(in: store, applications: [])
    #expect(store.value.pins == Array(local.dropLast()) && store.value.recents == [file])
}

@Test func backupLocationsValidatePathsAndRejectRedirects() throws {
    let f = try Fixture()
    defer { f.remove() }
    let root = try f.folder("valid")
    let other = try f.folder("other")
    try FileManager.default.createSymbolicLink(at: f.root.appendingPathComponent("link"), withDestinationURL: other.url)
    try FileManager.default.createSymbolicLink(at: root.url.appendingPathComponent("redirect"), withDestinationURL: other.url)
    #expect(LocationRestore.folder(f.root.appendingPathComponent("link")) == nil)
    let home = FilePolicy.home.appendingPathComponent("Projects/中文", isDirectory: true)
    #expect(BackupLocation.path(home) == "~/Projects/中文")
    #expect(BackupLocation(kind: .search, value: BackupLocation.path(home)).url == home)
    var prefs = Preferences()
    prefs.addRoot(root, to: \.fileRoots)
    var package = try SharedPreferences.Export(prefs, applications: [], includeConfiguration: true).file(including: [])
    package.locations = [.init(kind: .folder, value: root.url.path + "/redirect")]
    #expect(PreferenceImport(package, local: prefs, applications: []).locations.rows.isEmpty)
    for path in ["", "foo", "~other", "//remote/path", "file:///tmp", "~/../secret", "/a/./b", "/a//b", "/a\u{202e}b", "/a\0b"] {
        package.locations = [.init(kind: .search, value: path)]
        #expect(throws: SharedPreferences.Problem.invalid) { try package.encoded() }
    }
    package.locations = Array(repeating: BackupLocation(kind: .search, value: "~/Work"), count: 2)
    #expect(throws: SharedPreferences.Problem.invalid) { try package.encoded() }
    package.locations = (0...20).map { BackupLocation(kind: .file, value: "~/file\($0)") }
    #expect(throws: SharedPreferences.Problem.invalid) { try package.encoded() }
}

@MainActor @Test func cloudBackupIncludesPathsOnlyWhenEnabled() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let root = try f.folder("files"), cloud = try f.folder("cloud").url
    let store = PreferenceStore(directory: try f.folder("settings").url)
    let controller = BackupController(store: store) { _ in true }
    controller.applicationIndex = { [] }
    let backup = try CloudBackup(directory: cloud, excluding: store.directory) { _ in true }
    store.update { $0.cloudBackup = backup; $0.addRoot(root, to: \.fileRoots); $0.pins = [root] }
    for (index, include) in [true, false, true].enumerated() {
        store.update { $0.cloudBackup?.includeLocations = include }
        controller.schedule(now: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while store.value.cloudBackup?.history.count == index && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let name = try #require(store.value.cloudBackup?.history.first?.name)
        let file = try SharedPreferences.read(cloud.appendingPathComponent(name))
        #expect(file.locations?.map(\.kind) == (include ? [.search, .folder] : nil))
    }
    #expect(store.value.cloudBackup?.history.count == 3)
}

@Test func backupLocationsPreserveOfflinePathsAndUseClosestSelectedParent() throws {
    let f = try Fixture()
    defer { f.remove() }
    let source = try f.folder("from"), nested = try f.folder("from/sub")
    let dest = try f.folder("to")
    let old = try #require(DiskObject.read(f.file("from/sub/pin.txt")))
    let moved = try #require(DiskObject.read(f.file("to/sub/pin.txt")))
    var prefs = Preferences()
    prefs.addRoot(source, to: \.fileRoots)
    prefs.addRoot(nested, to: \.fileRoots)
    prefs.pins = [old]
    try FileManager.default.moveItem(at: source.url, to: f.root.appendingPathComponent("offline"))
    let plan = SharedPreferences.Export(prefs, applications: [], includeConfiguration: true)
    let file = try plan.file(including: [])
    #expect(file.locations?.count == 3)
    let mapped = PreferenceImport(file, local: Preferences(), applications: [], mappings: [source.url.path: dest])
    #expect(mapped.locations.rows.map(\.disk.id) == [dest.id, moved.id])
}
