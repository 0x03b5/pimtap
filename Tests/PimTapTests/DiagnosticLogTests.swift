import Foundation
import Testing
@testable import PimTapKit

@Test func diagnosticsPersistAndExportOnlyTypedFields() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let directory = f.root.appendingPathComponent("logs")
    let settings = try f.folder("settings").url
    let log = DiagnosticLog(directory: directory)
    let now = Date()
    log.record(.started, at: now.addingTimeInterval(-DiagnosticLog.lifetime - 1))
    log.record(.ready, at: now)
    log.record(.openFailed, kind: .file, code: -10814, at: now)
    log.record(.openFailed, kind: .file, code: -10814, at: now)
    log.flush()
    let file = directory.appendingPathComponent("events.json")
    let exported = f.root.appendingPathComponent("report.txt")
    let manager = FileManager.default
    func permissions(_ url: URL) throws -> Int? {
        try manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
    #expect(try permissions(directory) == 0o700)
    #expect(try permissions(file) == 0o600)
    var rows = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    #expect(rows.count == 2)
    let privateText = "https://example.invalid/?token=private-text"
    rows[0]["message"] = privateText
    try JSONSerialization.data(withJSONObject: rows).write(to: file)
    let next = DiagnosticLog(directory: directory)
    next.record(.terminated)
    try await next.export(to: exported, excluding: settings)
    let text = try String(contentsOf: exported, encoding: .utf8)
    #expect(try permissions(exported) == 0o600)
    #expect(text.contains("PimTap ") && text.contains("macOS ") && text.contains("events=3"))
    #expect(text.contains("Z INFO ready") && text.contains("Z ERROR openFailed") && text.contains("kind=文件 code=-10814"))
    #expect(text.contains("Z INFO terminated") && !text.contains("started"))
    #expect(!text.contains(privateText) && !text.contains(f.root.path))
    try await next.clear()
    #expect(!manager.fileExists(atPath: file.path))
    #expect(try String(contentsOf: exported, encoding: .utf8) == text)
    try await next.export(to: exported, excluding: settings)
    #expect(try String(contentsOf: exported, encoding: .utf8).contains("events=0"))
}

@Test func diagnosticsBoundHistoryAndRecoverFromCorruption() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let original = try f.file("logs/events.json", text: "private invalid data")
    let log = DiagnosticLog(directory: original.deletingLastPathComponent())
    let settings = f.root.appendingPathComponent("settings")
    let exported = f.root.appendingPathComponent("report.txt")
    for code in 0...DiagnosticLog.limit { log.record(.shortcutRegistrationFailed, code: code) }
    try await log.export(to: exported, excluding: settings)
    let text = try String(contentsOf: exported, encoding: .utf8)
    #expect(text.contains("events=\(DiagnosticLog.limit)"))
    #expect(text.contains("code=\(DiagnosticLog.limit)\n"))
    #expect(!text.contains("code=0\n") && !text.contains("private"))
    #expect(!text.contains("logStorageUnavailable"))
    let persisted = try String(contentsOf: original, encoding: .utf8)
    #expect(!persisted.contains("private"))
}

@Test func diagnosticsProtectLocalDataAndRejectRedirects() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let protected = try f.file("settings/settings.json", text: "confidential")
    let settings = protected.deletingLastPathComponent()
    let link = try f.folder("logs").url.appendingPathComponent("events.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: protected)
    let log = DiagnosticLog(directory: link.deletingLastPathComponent())
    log.record(.backupFailed)
    let report = f.root.appendingPathComponent("report.txt")
    try await log.export(to: report, excluding: settings)
    let text = try String(contentsOf: report, encoding: .utf8)
    #expect(text.contains("logStorageUnavailable") && text.contains("backupFailed") && !text.contains("confidential"))
    await #expect(throws: (any Error).self) { try await log.clear() }
    await #expect(throws: (any Error).self) { try await log.export(to: protected, excluding: settings) }
    await #expect(throws: (any Error).self) { try await log.export(to: link, excluding: settings) }
    #expect(try String(contentsOf: protected, encoding: .utf8) == "confidential")
}

@MainActor @Test func diagnosticsSurviveUnreadablePreferences() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let file = try f.file("settings/settings.json", text: "malformed secret settings")
    let log = DiagnosticLog(directory: f.root.appendingPathComponent("logs"))
    let store = PreferenceStore(directory: file.deletingLastPathComponent(), diagnostics: log)
    #expect(store.readOnly)
    let url = f.root.appendingPathComponent("report.txt")
    try await store.diagnostics.export(to: url, excluding: store.directory)
    let report = try String(contentsOf: url, encoding: .utf8)
    #expect(report.contains("settingsReadFailed"))
    #expect(!report.contains("secret") && !report.contains(file.path))
}
