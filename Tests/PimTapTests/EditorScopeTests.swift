import Foundation
import SQLite3
import Testing
@testable import PimTapKit

private struct CodeFixture {
    let project: ProjectFixture
    let code: DiskObject
    let cursor: DiskObject
    let insiders: DiskObject
    let database: URL
    var files: Fixture { project.files }
    var snapshot: ProjectSnapshot { project.history.load(editors: [code, cursor, insiders], preferences: project.prefs) }

    init() throws {
        let p = try ProjectFixture()
        project = p
        func app(_ name: String, _ bundle: String) throws -> DiskObject {
            try #require(ProjectFixture.app(name, bundle: bundle, selector: nil, files: p.files).object.local)
        }
        code = try app("Visual Studio Code", "com.microsoft.VSCode")
        insiders = try app("Visual Studio Code - Insiders", "com.microsoft.VSCodeInsiders")
        cursor = try app("Cursor", "com.todesktop.230313mzl4w4u92")
        database = try p.files.file("Library/Application Support/Code/User/globalStorage/state.vscdb", text: "")
    }

    func sql(_ sql: String, at url: URL? = nil) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open_v2((url ?? database).path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }

    func populate(_ entries: [[String: Any]], at url: URL? = nil, asBlob: Bool = false) throws {
        let json = try JSONSerialization.data(withJSONObject: ["entries": entries])
        let value = String(decoding: json, as: UTF8.self).replacingOccurrences(of: "'", with: "''")
        try sql("""
            CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);
            INSERT INTO ItemTable VALUES ('ignored', 'invalid JSON');
            INSERT INTO ItemTable VALUES ('history.recentlyOpenedPathsList', \(asBlob ? "CAST('\(value)' AS BLOB)" : "'\(value)'"));
            """, at: url)
    }
}

@Test func codeReadsOnlyLocalFoldersAndKeepsEditorsSeparate() throws {
    let f = try CodeFixture()
    defer { f.files.remove() }
    let one = try f.files.folder("Work/试用 空格 & #1").url
    let two = try f.files.folder("Work/OrderService").url
    let three = try f.files.folder("Work/HTTPServerKit").url
    let blocked = try f.files.folder("Work/skipped").url
    let outside = try f.files.folder("other/outside").url
    let file = try f.files.file("Work/NotFolder.txt")
    let notLocal = try f.files.folder("Work/remote").url.absoluteString
    try f.populate([
        ["folderUri": one.absoluteString, "label": "ignore custom path label"],
        ["folderUri": two.absoluteString], ["folderUri": two.absoluteString],
        ["folderUri": file.absoluteString], ["folderUri": blocked.absoluteString], ["folderUri": outside.absoluteString],
        ["folderUri": notLocal, "remoteAuthority": "ssh-remote+example.invalid"], ["folderUri": notLocal, "remoteAuthority": false],
        ["folderUri": notLocal, "workspace": ["configPath": "ignored"]], ["workspace": ["id": "multi"]],
        ["fileUri": file.absoluteString], ["folderUri": "vscode-remote://ssh-remote/Workspace"],
    ], asBlob: true)
    let cursorDB = try f.files.file("Library/Application Support/Cursor/User/globalStorage/state.vscdb", text: "")
    try f.populate([["folderUri": three.absoluteString]], at: cursorDB)
    let original = try Data(contentsOf: f.database)
    let snapshot = f.snapshot
    #expect(snapshot.editorCount == 3 && snapshot.unavailable == 1 && snapshot.skipped == 3)
    #expect(snapshot.items.map(\.title) == ["试用 空格 & #1", "OrderService", "HTTPServerKit"])
    #expect(snapshot.items.compactMap(\.object.project).map(\.editor.app) == [f.code, f.code, f.cursor])
    let scope = Scope.category(.recentProjects)
    #expect(snapshot.filtered(Query("order", scope: scope)).count == 1)
    #expect(snapshot.filtered(Query("vscode os", scope: scope)).first?.item.title == "OrderService")
    #expect(snapshot.filtered(Query("cursor hsk", scope: scope)).first?.item.title == "HTTPServerKit")
    #expect(snapshot.filtered(Query("cursor os", scope: scope)).isEmpty)
    #expect(snapshot.items.allSatisfy { $0.object.project?.lastUsed == nil })
    let first = try #require(snapshot.items.first?.object.project)
    #expect(f.project.history.validate(first, preferences: f.project.prefs))
    #expect(try Data(contentsOf: f.database) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.database.deletingLastPathComponent().path) == ["state.vscdb"])
    try f.sql("DELETE FROM ItemTable WHERE key='history.recentlyOpenedPathsList'")
    #expect(!f.project.history.validate(first, preferences: f.project.prefs))
    #expect(f.snapshot.items.map(\.title) == ["HTTPServerKit"])
}

@Test func codeRejectsAmbiguousOrMalformedHistory() throws {
    let f = try CodeFixture()
    defer { f.files.remove() }
    let invalid = ["file://remote/dir", "file:////host/mount", "file:///foo%2Fbar", "file:///foo?query", "file:///foo#hash",
                   "file:///bad%2", "file:///invalid%ff", "file:///nul%00end", "file:///foo/%2E%2E/bar", "file:///abc%0adef", "~/Work"]
    let input = try JSONSerialization.data(withJSONObject: ["entries": invalid.map { ["folderUri":$0] }])
    let rows = try #require(CodeHistory.parse(input))
    #expect(rows.compactMap { $0.location(home: f.files.root) }.isEmpty)
    #expect(CodeHistory.parse(Data("{}".utf8)) == nil)
    #expect(CodeHistory.parse(Data(repeating: 32, count: 2 * 1024 * 1024 + 1)) == nil)
    try f.sql("CREATE VIEW ItemTable AS SELECT 'history.recentlyOpenedPathsList' AS key, '{}' AS value")
    #expect(f.snapshot.unavailable == 3)
    try f.sql("DROP VIEW ItemTable; CREATE TABLE ItemTable(key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('history.recentlyOpenedPathsList', 'broken')")
    #expect(f.snapshot.unavailable == 3)
    try f.sql("DROP TABLE ItemTable")
    try f.populate([["folderUri": try f.files.folder("Work/Local").url.absoluteString]])
    let backup = f.database.appendingPathExtension("backup")
    try FileManager.default.moveItem(at: f.database, to: backup)
    try FileManager.default.createSymbolicLink(at: f.database, withDestinationURL: backup)
    #expect(f.snapshot.items.isEmpty && f.snapshot.unavailable == 3)
}

@Test func duplicateParentsUseShortestDistinctSuffix() throws {
    let f = try Fixture()
    defer { f.remove() }
    let paths = ["north/api/gateway", "south/api/gateway", "studio/gateway", "other/project"]
    let rows = try paths.map { path -> Hit in
        let folder = try f.folder(path)
        return Hit(Item(.local(folder), title: folder.title, subtitle: "~/repos/" + path))
    }
    let hints = ProjectSnapshot.parentHints(for: rows + [rows[0]])
    #expect(rows.map { hints[$0.id] } == ["north/api", "south/api", "studio", nil])
    #expect(ProjectSnapshot.parentHints(for: [rows[0], rows[0]]).isEmpty)
    #expect(Text.codeWords("HTTPServerKit-v2") == ["http","server","kit","v2"])
}

@MainActor @Test func projectScopeWaitsForExplicitEntryAndPreservesVerifiedChoice() async throws {
    let f = try CodeFixture()
    defer { f.files.remove() }
    let store = PreferenceStore(directory: f.files.root.appendingPathComponent("Prefs"))
    try #require(store.update { $0 = f.project.prefs; $0.mode = .files })
    let codePath = try f.files.folder("Work/PimTap").url
    try f.populate([["folderUri": codePath.absoluteString]])
    let session = SearchSession(store: store, projects: ProjectCatalog(home: f.files.root))
    session.applications = [f.project.toolbox, f.project.idea, f.project.other, Item(f.code)]
    session.indexing = false
    var demand: Scope?
    session.demandTabs = { demand = $0; return false }
    session.start()
    session.type("tool")
    #expect(session.results.selected?.id == f.project.toolbox.id)
    for term in ["prj","PROJ","最近项目","项目","xm"] {
        session.type(term)
        #expect(session.results.selected?.object.destination == .category(.recentProjects))
        #expect(!session.projects.loading && session.projects.snapshot.items.isEmpty)
    }
    session.enter(.category(.recentProjects))
    session.type("alpha")
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.projects.snapshot.editorCount == 3 && session.results.rows.count == 3)
    #expect(demand == nil && !session.filePending && session.address == nil)
    #expect(session.results.selected == nil && session.results.numberSelectsOnly)
    #expect(session.results.rows.compactMap { $0.item.object.project?.editor.name } == ["IntelliJ IDEA", "WebStorm", "IntelliJ IDEA"])
    session.results.move(1)
    session.results.move(1)
    let point = session.savePosition()
    session.suspend()
    session.resume(point, previousMode: .files, previousStyle: false)
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.results.selectedID == point.selected)
    session.type("vscode pt")
    #expect(session.results.selected?.title == "PimTap")
    session.type("https://example.invalid")
    #expect(session.results.rows.isEmpty && session.address == nil && demand == nil)
    #expect(session.back() && session.text == "xm")
    #expect(session.projects.snapshot.items.isEmpty && session.projects.source == nil)
    session.close()
}

@MainActor @Test func pyOpensTheEditorScopeWithoutDisablingPythonFileSearch() throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let pycharm = try ProjectFixture.app("PyCharm", bundle: "com.jetbrains.PyCharm", selector: "PyCharm2026.3", files: f.files)
    let python = try #require(DiskObject.read(f.files.file("Work/sample.py")))
    let store = PreferenceStore(directory: f.files.root.appendingPathComponent("Prefs"))
    try #require(store.update { $0 = f.prefs; $0.pins = [python]; $0.mode = .files })
    let session = SearchSession(store: store, projects: ProjectCatalog(home: f.files.root))
    session.applications = [pycharm, f.idea]
    session.indexing = false
    session.start()
    defer { session.close() }
    session.type("PY")
    #expect(session.results.selected?.object.destination == pycharm.object.destination)
    #expect(session.results.rows.map(\.id) == [pycharm.id, python.id])
    session.type("py sample")
    #expect(session.results.rows.map(\.id) == [python.id])
    session.enter(.category(.files))
    session.type("py")
    #expect(session.results.rows.map(\.id) == [python.id])
    #expect(session.back())
    try #require(store.update { $0.editBinding(for: f.idea) { $0.alias = "py" } })
    session.type("py")
    #expect(session.results.selected?.id == f.idea.id)
}

@Test func ambiguousProjectsWaitAcrossEditorScopesAndRanks() throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let single = try #require(f.idea.object.destination), aggregate = try #require(f.toolbox.object.destination)
    let snapshot = f.history.load(editors: [f.idea, f.other].compactMap(\.object.local), preferences: f.prefs)
    let same = snapshot.items.filter { $0.object.project?.target.url.path.hasSuffix("/Work/alpha") == true }
    let other = try #require(snapshot.items.first { $0.object.project?.target.url.path.hasSuffix("旧站/alpha") == true })
    try #require(same.count == 2)
    let alternate = Item(same[1].object, title: "不同的项目名", subtitle: same[1].subtitle)
    for scope in [aggregate, Scope.category(.recentProjects)] {
        for term in ["", "alpha"] {
            var results = Results()
            results.mergeProjects([Hit(same[0], rank: 1), Hit(other, rank: 2), Hit(alternate, rank: 5)], query: Query(term, scope: scope))
            #expect(results.numberSelectsOnly && results.selected == nil)
            results.move(1)
            #expect(results.selectedID == same[0].id)
        }
    }
    var results = Results()
    results.mergeProjects([Hit(same[0]),Hit(other)], query: Query("alpha", scope: single))
    #expect(results.selected == nil && results.numberSelectsOnly)
    results.begin()
    results.mergeProjects([Hit(other)], query: Query("旧站", scope: single))
    #expect(results.selectedID == other.id)
    #expect(snapshot.filtered(Query("ws alpha", scope: aggregate)).map(\.id) == [same[1].id])
    #expect(Query("ws").match(f.other)?.rank == 1)
}

@MainActor @Test func anEditorReinstallRefreshesTheScopeWithoutInheritingTheSelection() async throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let store = PreferenceStore(directory: f.files.root.appendingPathComponent("Prefs"))
    try #require(store.update { $0 = f.prefs })
    let session = SearchSession(store: store, projects: ProjectCatalog(home: f.files.root))
    session.applications = [f.idea]
    session.enter(try #require(f.idea.object.destination))
    session.type("chongqing")
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    let selected = try #require(session.results.selectedID)
    let old = try #require(f.idea.object.local)
    let name = old.url.deletingPathExtension().lastPathComponent
    try FileManager.default.moveItem(at: old.url, to: f.files.root.appendingPathComponent("Retired.app"))
    let replacement = try ProjectFixture.app(name, bundle: "com.jetbrains.intellij", selector: "IntelliJIdea2026.3", files: f.files)
    session.applications = [replacement]
    session.refresh()
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.scope.projectHost?.identity == replacement.object.local?.identity && session.scope.projectHost?.identity != old.identity)
    #expect(session.results.rows.count == 1 && session.results.selected == nil && session.results.rows[0].id != selected)
    session.results.move(1)
    #expect(session.results.selected?.object.project?.editor.app.identity == replacement.object.local?.identity)
    session.close()
}
