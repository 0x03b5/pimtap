import Foundation
import SQLite3
import Testing
@testable import PimTapKit

private struct ZedFixture {
    let files: Fixture
    let zed: DiskObject
    let work: URL
    let db: URL
    let prefs: Preferences
    let history: ProjectHistory

    init() throws {
        let f = try Fixture()
        files = f
        history = ProjectHistory(home: f.root)
        let app = try ProjectFixture.app("Zed", bundle: "dev.zed.Zed", selector: nil, files: f)
        zed = try #require(app.object.local)
        work = try f.folder("Work").url
        db = try f.file("Library/Application Support/Zed/db/0-stable/db.sqlite", text: "")
        var settings = Preferences()
        settings.searchHome = false
        settings.addRoot(try f.folder("Work"), to: \.fileRoots)
        settings.addRoot(try f.folder("Apps"), to: \.appRoots)
        prefs = settings
    }

    var snapshot: ProjectSnapshot { history.load(editors: [zed], preferences: prefs) }

    func execute(_ database: OpaquePointer, _ sql: String) throws {
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    func connect(_ action: (OpaquePointer) throws -> Void) throws {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        try #require(sqlite3_open_v2(db.path, &connection, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try action(try #require(connection))
    }

    func setup(_ database: OpaquePointer, legacy: Bool = false) throws {
        let columns = legacy ? "ssh_connection_id INTEGER" : "remote_connection_id INTEGER, path_style TEXT, identity_paths TEXT"
        try execute(database, "CREATE TABLE workspaces (workspace_id INTEGER PRIMARY KEY, paths TEXT, paths_order TEXT, timestamp TEXT DEFAULT CURRENT_TIMESTAMP NOT NULL, \(columns))")
    }
}

@Test func zedReadOnlyHistoryFilteringChannelIsolationAndRecency() throws {
    let f = try ZedFixture()
    defer { f.files.remove() }
    let older = try f.files.folder("Work/old/demo").url.path
    let newer = try f.files.folder("Work/new/demo").url.path
    let chinese = try f.files.folder("Work/重庆, 出行 #1").url.path
    let remote = try f.files.folder("Work/ssh").url.path
    let multi = try f.files.folder("Work/multi").url.path
    let file = try f.files.file("Work/no.sln").path
    let excluded = try f.files.folder("Outside/elsewhere").url.path
    try f.connect { db in
        try f.setup(db)
        try f.execute(db, """
            INSERT INTO workspaces (paths, timestamp, remote_connection_id, path_style) VALUES
            ('\(older)', '2024-01-02 08:10:30', NULL, NULL), ('\(newer)', '2025-01-10 11:20:31', NULL, 'unix'),
            ('\(chinese)', '2025-02-01 04:00:00', NULL, 'unix'), ('\(newer)', '2020-11-01 12:20:40', NULL, NULL),
            ('\(remote)', CURRENT_TIMESTAMP, 1, 'unix'), ('\(remote)', CURRENT_TIMESTAMP, NULL, 'windows'),
            ('\(multi)' || char(10) || '\(older)', CURRENT_TIMESTAMP, NULL, 'unix'),
            ('\(remote)' || char(0) || '/tail', CURRENT_TIMESTAMP, NULL, NULL),
            ('\(file)', CURRENT_TIMESTAMP, NULL, NULL), ('\(excluded)', CURRENT_TIMESTAMP, NULL, NULL),
            ('ssh://localhost/unsafe', CURRENT_TIMESTAMP, NULL, NULL), (NULL, CURRENT_TIMESTAMP, NULL, NULL);
            """)
    }
    let bytes = try Data(contentsOf: f.db)
    let result = f.snapshot
    #expect(result.editorCount == 1 && result.unavailable == 0 && result.skipped == 2)
    #expect(result.items.map(\.title) == ["重庆, 出行 #1", "demo", "demo"])
    #expect(result.items.compactMap { $0.object.project?.target.url.path } == [chinese, newer, older])
    let project = try #require(result.items.first?.object.project)
    #expect(project.lastUsed?.timeIntervalSince1970 == 1738382400)
    let scope = try #require(Item(f.zed).object.destination)
    #expect(scope == .projects(f.zed))
    #expect(result.filtered(Query("cqcx", scope: scope)).map(\.item.title) == ["重庆, 出行 #1"])
    #expect(result.filtered(Query("old demo", scope: scope)).map(\.item.subtitle) == ["~/Work/old/demo"])
    #expect(f.history.validate(project, preferences: f.prefs))
    #expect(try Data(contentsOf: f.db) == bytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.db.deletingLastPathComponent().path) == ["db.sqlite"])
    let toolbox = try ProjectFixture.app("Toolbox", bundle: JetBrainsHistory.toolbox, selector: nil, files: f.files)
    let idea = try ProjectFixture.app("Idea", bundle: "com.jetbrains.intellij", selector: nil, files: f.files)
    let preview = try ProjectFixture.app("Zed Preview", bundle: "dev.zed.Zed-Preview", selector: nil, files: f.files)
    let all = [toolbox, idea, preview, Item(f.zed)]
    #expect(ProjectProvider.editors(for: f.zed, in: all) == [f.zed])
    let group = try #require(toolbox.object.local)
    #expect(ProjectProvider.editors(for: group, in: all).map(\.id) == [idea.id])
    let other = try #require(preview.object.local)
    let missing = f.history.load(editors: [other], preferences: f.prefs)
    #expect(missing.unavailable == 1 && missing.items.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: f.files.root.path + "/Library/Application Support/Zed/db/0-preview"))
    try FileManager.default.moveItem(at: project.target.url, to: f.work.appendingPathComponent("moved"))
    try FileManager.default.createDirectory(at: project.target.url, withIntermediateDirectories: false)
    #expect(!f.history.validate(project, preferences: f.prefs))
}

@Test func zedWALRespectsCommittedChangesAndRevokedEntries() throws {
    let f = try ZedFixture()
    defer { f.files.remove() }
    let dir = try f.files.folder("Work/active").url.path
    try f.connect { db in
        try f.execute(db, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;")
        try f.setup(db, legacy: true)
        try f.execute(db, "INSERT INTO workspaces(paths) VALUES ('\(dir)')")
        let project = try #require(f.snapshot.items.first?.object.project)
        try f.execute(db, "BEGIN IMMEDIATE; UPDATE workspaces SET ssh_connection_id=1")
        #expect(f.history.validate(project, preferences: f.prefs))
        try f.execute(db, "COMMIT")
        #expect(!f.history.validate(project, preferences: f.prefs))
        #expect(f.snapshot.items.isEmpty)
        try f.execute(db, "UPDATE workspaces SET ssh_connection_id=NULL")
        #expect(f.history.validate(project, preferences: f.prefs))
        try f.execute(db, "DELETE FROM workspaces")
        #expect(!f.history.validate(project, preferences: f.prefs))
    }
    // macOS SQLite can keep an existing WAL after the writer closes. The reader
    // must leave the same files and database bytes in place in either case.
    let directory = f.db.deletingLastPathComponent().path
    let before = try FileManager.default.contentsOfDirectory(atPath: directory).sorted()
    let bytes = try Data(contentsOf: f.db)
    let closed = f.snapshot
    #expect(closed.unavailable == 0 && closed.items.isEmpty)
    let after = try FileManager.default.contentsOfDirectory(atPath: directory).sorted()
    #expect(before == after)
    #expect(try Data(contentsOf: f.db) == bytes)
}

@Test func zedRejectsUnknownSchemasSymlinksAndIncompleteDatabases() throws {
    let f = try ZedFixture()
    defer { f.files.remove() }
    let dir = try f.files.folder("Work/example").url.path
    try f.connect { db in
        try f.execute(db, "CREATE TABLE workspaces (workspace_id INTEGER, paths TEXT, timestamp TEXT); INSERT INTO workspaces VALUES (1, '\(dir)', CURRENT_TIMESTAMP)")
        #expect(f.snapshot.unavailable == 1)
        try f.execute(db, "DROP TABLE workspaces; CREATE VIEW workspaces AS SELECT 1 AS workspace_id, '\(dir)' AS paths, NULL AS remote_connection_id, CURRENT_TIMESTAMP AS timestamp")
        #expect(f.snapshot.unavailable == 1)
        try f.execute(db, "DROP VIEW workspaces")
        try f.setup(db)
        try f.execute(db, "INSERT INTO workspaces (paths) VALUES ('\(dir)')")
    }
    #expect(f.snapshot.items.count == 1)
    let sidecar = URL(fileURLWithPath: f.db.path + "-wal")
    try Data([1]).write(to: sidecar)
    #expect(f.snapshot.unavailable == 1)
    try FileManager.default.removeItem(at: sidecar)
    let moved = f.files.root.appendingPathComponent("alias.sqlite")
    try FileManager.default.moveItem(at: f.db, to: moved)
    try FileManager.default.createSymbolicLink(at: f.db, withDestinationURL: moved)
    #expect(f.snapshot.unavailable == 1)
    try FileManager.default.removeItem(at: f.db)
    try Data("bad sqlite".utf8).write(to: f.db)
    #expect(f.snapshot.unavailable == 1)
}
