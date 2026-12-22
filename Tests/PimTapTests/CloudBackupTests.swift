import Foundation
import Testing
@testable import PimTapKit

@Test func cloudBackupPreservesOtherDevicesAndModifiedFiles() throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("cloud").url, settings = try f.folder("settings").url
    let destination = try CloudBackup(directory: folder, excluding: settings) { _ in true }
    let plan = SharedPreferences.Export(Preferences(), applications: [], includeConfiguration: true)
    func save(_ backup: CloudBackup, force: Bool = true) throws -> CloudBackup {
        try backup.save(plan, excluding: settings, force: force) { _ in true }
    }
    var current = try save(destination)
    let first = try #require(current.history.first)
    let url = folder.appendingPathComponent(first.name)
    #expect(try SharedPreferences.read(url) == plan.file(including: []))
    #expect(try save(current, force: false) == current)
    let other = try save(destination)
    #expect(other.history.first?.name != first.name)
    let custom = try f.file("cloud/user.json")
    try Data("edited".utf8).write(to: url)
    current = try save(current, force: false)
    #expect(current.history.count == 2)
    let prune = folder.appendingPathComponent(current.history[0].name)
    for _ in 0..<CloudBackup.limit { current = try save(current) }
    #expect(current.history.count == CloudBackup.limit)
    #expect(try String(contentsOf: url, encoding: .utf8) == "edited")
    #expect(FileManager.default.fileExists(atPath: custom.path))
    #expect(!FileManager.default.fileExists(atPath: prune.path))
    #expect(try SharedPreferences.read(folder.appendingPathComponent(other.history[0].name)).portableSchema == 4)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == CloudBackup.limit + 3)
}

@Test func cloudBackupRejectsLocalMissingRedirectedOrReplacedFolders() throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("cloud").url, settings = try f.folder("settings").url
    #expect(throws: CloudBackup.Problem.folder) { try CloudBackup(directory: folder, excluding: settings) }
    #expect(throws: CloudBackup.Problem.folder) { try CloudBackup(directory: settings, excluding: settings) { _ in true } }
    let link = f.root.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
    #expect(throws: CloudBackup.Problem.folder) { try CloudBackup(directory: link, excluding: settings) { _ in true } }
    let destination = try CloudBackup(directory: folder, excluding: settings) { _ in true }
    let plan = SharedPreferences.Export(Preferences(), applications: [], includeConfiguration: true)
    #expect(throws: CloudBackup.Problem.unavailable) { try destination.save(plan, excluding: settings, force: true) { _ in false } }
    try FileManager.default.moveItem(at: folder, to: f.root.appendingPathComponent("moved"))
    #expect(throws: CloudBackup.Problem.unavailable) { try destination.save(plan, excluding: settings, force: true) { _ in true } }
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    _ = try f.folder("cloud")
    #expect(throws: CloudBackup.Problem.unavailable) { try destination.save(plan, excluding: settings, force: true) { _ in true } }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}

@MainActor @Test func cloudBackupCoalescesUpdatesAndStopsWhenDisabled() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("cloud").url
    let store = PreferenceStore(directory: try f.folder("settings").url)
    let controller = BackupController(store: store) { _ in true }
    controller.applicationIndex = { [] }
    let backup = try CloudBackup(directory: folder, excluding: store.directory) { _ in true }
    store.update { $0.cloudBackup = backup }
    store.update { $0.mode = .apps }
    store.update { $0.mode = .files }
    let deadline = ContinuousClock.now.advanced(by: .seconds(6))
    while store.value.cloudBackup?.history.isEmpty == true && .now < deadline { try await Task.sleep(for: .milliseconds(30)) }
    let reloaded = PreferenceStore(directory: store.directory)
    let record = try #require(reloaded.value.cloudBackup?.history.first)
    #expect(try SharedPreferences.read(folder.appendingPathComponent(record.name)).configuration?.mode == .files)
    store.update { $0.learning = false }
    controller.schedule(now: true)
    store.update { $0.cloudBackup = nil }
    controller.schedule(now: true)
    await Task.yield()
    #expect(controller.status == nil && store.value.cloudBackup == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [record.name])
}
