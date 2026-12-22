import Foundation
import Testing
@testable import PimTapKit

@MainActor @Test func backupExclusionsMapDirectoriesWithoutReadingThemAndRestoreSelectively() throws {
    let f = try Fixture()
    defer { f.remove() }
    let old = try f.folder("from"), new = try f.folder("to")
    var source = Preferences()
    source.addRoot(old, to: \.fileRoots)
    source.excludedPaths = ["private", "cache", "offline"].map { old.url.appendingPathComponent($0, isDirectory: true) }
    source.excludedSuffixes = ".ZIP， txt\nlog"
    source.excludedFolders = "build， DerivedData"
    let plan = SharedPreferences.Export(source, applications: [], includeConfiguration: true)
    #expect(SharedPreferences.Export(source, applications: []).exclusions.isEmpty)
    #expect(plan.exclusions.map(\.kind) == [.directory, .directory, .directory, .suffixes, .folders])
    let file = try SharedPreferences.decode(plan.file(including: []).encoded())
    #expect(file.portableSchema == 4 && file.exclusions == plan.exclusions)
    let partial = try plan.file(including: [], locations: [], exclusions: [3])
    #expect(partial.locations == nil && partial.exclusions == [plan.exclusions[3]])
    #expect(try plan.file(including: [], exclusions: []).portableSchema == 3)
    #expect(try plan.file(including: [], locations: [], exclusions: []).portableSchema == 2)
    let store = PreferenceStore(directory: try f.folder("settings").url)
    let existing = new.url.appendingPathComponent("CACHE", isDirectory: true)
    store.update { $0.excludedPaths = [existing]; $0.excludedSuffixes = "bak"; $0.searchHome = false }
    let initial = store.value
    let delta = PreferenceImport(file, local: initial, applications: [], mappings: [old.url.path: new])
    let rules = delta.locations.exclusions
    #expect(rules.map(\.entry.kind) == [.directory, .directory, .suffixes, .folders])
    #expect(rules[0].directory == new.url.appendingPathComponent("private", isDirectory: true))
    let receipt = try delta.apply([], locations: [0], exclusions: [0, 2, 3], in: store, applications: [])
    let saved = try Preferences.read(from: store.file)
    #expect(receipt.count == 4 && saved.excludedPaths.count == 2 && saved.excludedPaths.first == existing)
    #expect(saved.excludedSuffixes == source.excludedSuffixes && saved.excludedFolders == source.excludedFolders)
    #expect(saved.filePolicy.allowed(new.url.appendingPathComponent("offline/ok.pdf")))
    for path in ["private/a.pdf", "cache/notes.pdf", "file.zip", "nested/name.TXT", "a.log", "build/test.pdf"] {
        #expect(!saved.filePolicy.allowed(new.url.appendingPathComponent(path)))
    }
    #expect(!FileManager.default.fileExists(atPath: new.url.appendingPathComponent("private").path))
    try receipt.undo(in: store, applications: [])
    #expect(store.value.excludedPaths == [existing] && store.value.excludedSuffixes == "bak")
    #expect(store.value.excludedFolders == initial.excludedFolders && store.value.fileRoots.isEmpty)
}

@MainActor @Test func backupExclusionsDistinguishEmptyFromOmittedAndProtectLaterChanges() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.excludedFolders = "local"; $0.excludedSuffixes = "tmp" }
    var source = Preferences()
    source.excludedFolders = ""
    let plan = SharedPreferences.Export(source, applications: [], includeConfiguration: true)
    let old = try SharedPreferences.decode(plan.file(including: [], exclusions: []).encoded())
    #expect(PreferenceImport(old, local: store.value, applications: []).locations.exclusions.isEmpty)
    let file = try SharedPreferences.decode(plan.file(including: [], exclusions: [1]).encoded())
    let delta = PreferenceImport(file, local: store.value, applications: [])
    let receipt = try delta.apply([], exclusions: [0], in: store, applications: [])
    #expect(store.value.excludedFolders.isEmpty && store.value.excludedSuffixes == "tmp")
    store.update { $0.excludedFolders = "changed" }
    #expect(throws: SharedPreferences.Problem.stale) { try receipt.undo(in: store, applications: []) }
    #expect(throws: SharedPreferences.Problem.stale) { try delta.apply([], exclusions: [0], in: store, applications: []) }
    #expect(store.value.excludedFolders == "changed")
}

@MainActor @Test func backupExclusionsRequireConsentForExactRemovalsAndUndoAtomically() throws {
    let f = try Fixture()
    defer { f.remove() }
    let root = try f.folder("root")
    let pin = try #require(DiskObject.read(f.file("root/a.tmp")))
    let recent = try #require(DiskObject.read(f.file("root/b.tmp")))
    let replacement = try #require(DiskObject.read(f.file("root/c.tmp")))
    let store = PreferenceStore(directory: try f.folder("settings").url)
    store.update {
        $0.addRoot(root, to: \.fileRoots)
        $0.pins = [pin, root]; $0.recentEnabled = true; $0.recents = [recent]
        $0.editBinding(for: Item(pin)) { $0.alias = "private" }
        $0.editBinding(for: Item(root)) { $0.alias = "work" }
    }
    var source = Preferences()
    source.excludedSuffixes = "tmp"
    source.expanded = true
    let package = try SharedPreferences.Export(source, applications: [], includeConfiguration: true).file(including: [])
    let delta = PreferenceImport(package, local: store.value, applications: [])
    let original = store.value
    let before = try Data(contentsOf: store.file)
    let consent = try #require(delta.locations.impact(of: [0], in: original))
    #expect(consent.pins == [pin] && consent.recents == [recent] && consent.bindings.count == 1)
    #expect(throws: SharedPreferences.Problem.exclusionConflict) {
        try delta.apply([0], exclusions: [0], in: store, applications: [])
    }
    #expect(try Data(contentsOf: store.file) == before)
    store.update { $0.recents = [replacement] }
    #expect(throws: SharedPreferences.Problem.exclusionConflict) {
        try delta.apply([0], exclusions: [0], confirming: consent, in: store, applications: [])
    }
    store.update { $0.recents = [recent] }
    let receipt = try delta.apply([0], exclusions: [0], confirming: consent, in: store, applications: [])
    #expect(store.value.pins == [root] && store.value.recents.isEmpty && store.value.bindings.count == 1)
    #expect(store.value.expanded && store.value.excludedSuffixes == "tmp" && pin.refreshed() != nil)
    try receipt.undo(in: store, applications: [])
    #expect(store.value.pins == original.pins && store.value.recents == original.recents)
    #expect(store.value.bindings == original.bindings && !store.value.expanded && store.value.excludedSuffixes.isEmpty)
    let next = try delta.apply([0], exclusions: [0], confirming: consent, in: store, applications: [])
    store.update { $0.editBinding(for: Item(root)) { $0.alias = "private" } }
    #expect(throws: SharedPreferences.Problem.stale) { try next.undo(in: store, applications: []) }
    #expect(store.value.expanded && store.value.excludedSuffixes == "tmp" && store.value.aliases["private"] == root.id)
}

@Test func backupExclusionsValidateVersionPathsAndRuleShape() throws {
    let plan = SharedPreferences.Export(Preferences(), applications: [], includeConfiguration: true)
    let file = try plan.file(including: [])
    let json = try #require(JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any])
    for malformed: [[String: Any]] in [[], [["kind": "directory", "value": "~/bad/../path"]],
            [["kind": "directory", "value": "~/a"], ["kind": "directory", "value": "~/A"]],
            [["kind": "folders", "value": "a"], ["kind": "folders", "value": "b"]],
            [["kind": "suffixes", "value": "\u{202E}pdf"]], [["kind": "suffixes", "value": "foo", "extra": true]]] {
        var bad = json
        bad["exclusions"] = malformed
        let data = try JSONSerialization.data(withJSONObject: bad)
        #expect(throws: SharedPreferences.Problem.invalid) { try SharedPreferences.decode(data) }
    }
    for version in [1, 2, 3, 5] {
        var bad = json
        bad["portableSchema"] = version
        let data = try JSONSerialization.data(withJSONObject: bad)
        #expect(throws: SharedPreferences.Problem.invalid) { try SharedPreferences.decode(data) }
    }
}

@MainActor @Test func cloudBackupExclusionsAreIndependentAndLegacyDestinationsOmitThem() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("cloud").url
    let store = PreferenceStore(directory: try f.folder("settings").url)
    let controller = BackupController(store: store) { _ in true }
    controller.applicationIndex = { [] }
    var backup = try CloudBackup(directory: folder, excluding: store.directory) { _ in true }
    backup.includeLocations = false
    backup.includeExclusions = nil
    let previous = try JSONDecoder().decode(CloudBackup.self, from: JSONEncoder().encode(backup))
    store.update {
        $0.cloudBackup = previous
        $0.excludedPaths = [f.root.appendingPathComponent("private", isDirectory: true)]
        $0.excludedSuffixes = "secret"
    }
    for (index, option) in [nil, true, false].enumerated() {
        store.update { $0.cloudBackup?.includeExclusions = option }
        controller.schedule(now: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while store.value.cloudBackup?.history.count == index && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let last = try #require(store.value.cloudBackup?.history.first)
        let bytes = try Data(contentsOf: folder.appendingPathComponent(last.name))
        let file = try SharedPreferences.decode(bytes)
        #expect(file.locations == nil && (file.exclusions != nil) == (option == true))
        #expect(String(decoding: bytes, as: UTF8.self).contains("secret") == (option == true))
    }
}
