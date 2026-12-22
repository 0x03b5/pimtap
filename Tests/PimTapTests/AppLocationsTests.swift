import Foundation
import Testing
@testable import PimTapKit

@MainActor @Test func renameImportsOnlyKnownSettingsOnce() throws {
    let f = try Fixture()
    defer { f.remove() }
    let locations = AppLocations(support: f.root)
    let old = PreferenceStore(directory: f.root.appendingPathComponent("MacLauncher", isDirectory: true))
    try #require(old.update { $0.configured = true; $0.shortcut = .suggested; $0.searchHome = false })
    let original = try Data(contentsOf: old.file)
    try f.file("MacLauncher/ranking.key", text: String(repeating: "k", count: 32))
    try f.file("MacLauncher/ranking.json", text: "{}")
    try f.file("MacLauncher/LauncherTabs/worker.js")
    try f.file("MacLauncher/tabs.sock")
    let store = PreferenceStore(locations: locations)
    #expect(store.directory.lastPathComponent == "PimTap")
    #expect(store.value.configured && store.value.shortcut == .suggested && !store.value.searchHome)
    #expect(try Data(contentsOf: store.file) == original)
    let files = try FileManager.default.contentsOfDirectory(atPath: locations.data.path).sorted()
    #expect(files == ["ranking.json", "ranking.key", "settings.json"])
    for name in files {
        let attrs = try FileManager.default.attributesOfItem(atPath: locations.data.appendingPathComponent(name).path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
    try #require(store.update { $0.shortcut = nil; $0.mouseScreen = false })
    let reloaded = PreferenceStore(locations: locations)
    #expect(reloaded.value.shortcut == nil && !reloaded.value.mouseScreen)
    #expect(try Data(contentsOf: old.file) == original)
    #expect(!FileManager.default.fileExists(atPath: locations.bridge.path))
    #expect(!FileManager.default.fileExists(atPath: locations.socket.path))
}

@MainActor @Test func pimTapPrefersKeyarooWithoutMixingInOlderData() throws {
    let f = try Fixture()
    defer { f.remove() }
    let locations = AppLocations(support: f.root)
    let oldest = PreferenceStore(directory: f.root.appendingPathComponent("MacLauncher", isDirectory: true))
    try #require(oldest.update { $0.configured = true; $0.shortcut = .suggested })
    try f.file("MacLauncher/ranking.key", text: String(repeating: "a", count: 32))
    try f.file("MacLauncher/ranking.json", text: "{}")
    let recent = PreferenceStore(directory: f.root.appendingPathComponent("Keyaroo", isDirectory: true))
    try #require(recent.update { $0.configured = true; $0.shortcut = nil; $0.learning = false })
    try f.file("Keyaroo/Bridge/manifest.json")
    try f.file("Keyaroo/tabs.sock")
    let original = try Data(contentsOf: recent.file)
    let migrated = PreferenceStore(locations: locations)
    #expect(migrated.value.configured && migrated.value.shortcut == nil && !migrated.value.learning)
    #expect(try Data(contentsOf: migrated.file) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: locations.data.path) == ["settings.json"])
    try #require(migrated.update { $0.searchHome = false })
    #expect(!PreferenceStore(locations: locations).value.searchHome)
    #expect(try Data(contentsOf: recent.file) == original)
}

@Test func emptyOrRedirectedKeyarooDirectoryDoesNotReviveMacLauncher() throws {
    let f = try Fixture()
    defer { f.remove() }
    let locations = AppLocations(support: f.root)
    let source = try f.file("MacLauncher/settings.json", text: "old")
    let recent = try f.folder("Keyaroo")
    let manager = FileManager.default
    try locations.importPreviousSettings()
    #expect(!manager.fileExists(atPath: locations.data.path))
    try manager.removeItem(at: recent.url)
    try manager.createSymbolicLink(at: recent.url, withDestinationURL: source.deletingLastPathComponent())
    try locations.importPreviousSettings()
    #expect(!manager.fileExists(atPath: locations.data.path))
}

@Test func importSkipsLinksAndPreservesExistingDataDirectory() throws {
    let f = try Fixture()
    defer { f.remove() }
    let locations = AppLocations(support: f.root)
    let manager = FileManager.default
    let other = try f.file("Other/settings.json")
    let legacy = f.root.appendingPathComponent("MacLauncher", isDirectory: true)
    try manager.createSymbolicLink(at: legacy, withDestinationURL: other.deletingLastPathComponent())
    try locations.importPreviousSettings()
    #expect(!manager.fileExists(atPath: locations.data.path))
    try manager.removeItem(at: legacy)
    try manager.createDirectory(at: legacy, withIntermediateDirectories: false)
    try manager.createSymbolicLink(at: legacy.appendingPathComponent("settings.json"), withDestinationURL: other)
    #expect(throws: CocoaError.self) { try locations.importPreviousSettings() }
    #expect(!manager.fileExists(atPath: locations.data.path))
    try f.file("MacLauncher/ranking.json", text: "{}")
    let existing = try f.file("PimTap/settings.json", text: "current")
    try locations.importPreviousSettings()
    #expect(try String(contentsOf: existing, encoding: .utf8) == "current")
    #expect(try manager.contentsOfDirectory(atPath: locations.data.path) == ["settings.json"])
}

@MainActor @Test func invalidPreviousSettingsDoNotPublishOnlyRankingFiles() throws {
    let f = try Fixture()
    defer { f.remove() }
    let locations = AppLocations(support: f.root)
    let manager = FileManager.default
    let old = PreferenceStore(directory: f.root.appendingPathComponent("Keyaroo", isDirectory: true))
    try #require(old.update { $0.configured = true; $0.learning = false; $0.shortcut = .suggested })
    let saved = f.root.appendingPathComponent("saved.json")
    try manager.moveItem(at: old.file, to: saved)
    try manager.createSymbolicLink(at: old.file, withDestinationURL: saved)
    try f.file("Keyaroo/ranking.key", text: String(repeating: "k", count: 32))
    try f.file("Keyaroo/ranking.json", text: "{}")

    let blocked = PreferenceStore(locations: locations)
    #expect(blocked.readOnly)
    #expect(!manager.fileExists(atPath: locations.data.path))
    #expect(!blocked.update { $0.configured = true })
    try manager.removeItem(at: old.file)
    try Data("{bad".utf8).write(to: old.file)
    #expect(PreferenceStore(locations: locations).readOnly)
    #expect(!manager.fileExists(atPath: locations.data.path))
    try manager.removeItem(at: old.file)
    try manager.moveItem(at: saved, to: old.file)
    let imported = PreferenceStore(locations: locations)
    #expect(!imported.readOnly && imported.value.configured && !imported.value.learning)
    #expect(imported.value.shortcut == .suggested)
    #expect(try Data(contentsOf: imported.file) == Data(contentsOf: old.file))
}

@MainActor @Test func renameRefusesRedirectedSettingsDestination() throws {
    let f = try Fixture()
    defer { f.remove() }
    let locations = AppLocations(support: f.root)
    let manager = FileManager.default
    let unrelated = PreferenceStore(directory: f.root.appendingPathComponent("Other", isDirectory: true))
    try #require(unrelated.update { $0.configured = true })
    let before = try Data(contentsOf: unrelated.file)
    for linkDirectory in [true, false] {
        if linkDirectory {
            try manager.createSymbolicLink(at: locations.data, withDestinationURL: unrelated.directory)
        } else {
            try manager.createDirectory(at: locations.data, withIntermediateDirectories: false)
            try manager.createSymbolicLink(at: locations.data.appendingPathComponent("settings.json"), withDestinationURL: unrelated.file)
        }
        let store = PreferenceStore(locations: locations)
        #expect(store.readOnly && !store.value.configured)
        #expect(!store.update { $0.configured = false })
        Learning(store).clear()
        #expect(!manager.fileExists(atPath: locations.data.appendingPathComponent("ranking.json").path))
        #expect(try Data(contentsOf: unrelated.file) == before)
        try manager.removeItem(at: locations.data)
    }
}
