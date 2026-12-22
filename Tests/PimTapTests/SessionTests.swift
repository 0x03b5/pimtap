import Foundation
import Testing
@testable import PimTapKit

@Test func lateBatchesNeverMoveTheTarget() throws {
    let f = try Fixture()
    defer { f.remove() }
    let hits = try ["A", "B", "C", "D"].map { name in Hit(Item(try f.folder(name))) }
    var result = Results()
    let old = result.begin()
    result.merge([hits[0]], generation: old)
    let request = result.begin()
    result.merge(hits, generation: old)
    #expect(result.rows.isEmpty)
    result.merge([hits[2], hits[3]], generation: request, complete: false)
    result.merge([hits[1], hits[2], hits[3]], generation: request, complete: false)
    #expect(result.rows.map(\.id) == [hits[2].id, hits[1].id, hits[3].id])
    result.move(1)
    result.chooseAction(3)
    result.merge(hits, generation: request)
    #expect(result.rows.map(\.id) == [hits[2].id, hits[1].id, hits[3].id, hits[0].id])
    #expect(result.action == 3 && result.selectedID == hits[1].id)
    result.merge([hits[0], hits[2]], generation: request)
    #expect(result.selectedID == nil && result.action == 0 && result.numberSelectsOnly)
    result.merge(hits, generation: request)
    #expect(result.selectedID == nil)
    result.move(-1)
    #expect(result.selectedIndex == 3)
    let next = result.begin(.onlyIfSole)
    result.merge([hits[2]], generation: next, complete: false)
    #expect(result.selected == nil)
    result.merge([hits[2]], generation: next)
    #expect(result.selectedID == hits[2].id)
}

@MainActor @Test func historyPreservesIdentity() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("Project")
    let child = try f.folder("Project/文档")
    let store = PreferenceStore(directory: f.root)
    store.update { $0.searchHome = false; $0.fileRoots = [f.root]; $0.pins = [folder, child] }
    let session = SearchSession(store: store)
    session.start()
    #expect(!session.visible)
    session.quick(true, last: true)
    #expect(session.results.selectedID == child.id)
    session.enter(.directory(child, .current))
    while session.pending { try await Task.sleep(for: .milliseconds(4)) }
    #expect(session.scope.isSingleLevel && session.results.rows.isEmpty)
    session.back()
    #expect(session.results.selectedID == child.id && session.expanded)
    session.enter(.directory(child, .current))
    store.update { $0.pins.removeLast() }
    session.back()
    #expect(session.results.selectedID == nil)
    #expect(session.results.rows.count == 1)
    session.close()
    #expect(session.history.isEmpty && !session.visible && session.text.isEmpty && session.scope == .root)
}

@MainActor @Test func openingTotalsFollowObjectsAcrossQueriesModesAndScopes() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let model = Learning(store)
    let app = try #require(AppCatalog.application(at: AppCatalog.finder))
    let file = Item(try #require(DiskObject.read(f.file("finder.txt"))))
    let hits = [Hit(app, rank: 1), Hit(file, rank: 5)]
    model.recordOpen(file, query: Query("fin"))
    model.recordOpen(app, query: Query("访达"))
    model.recordOpen(file, query: Query("txt", scope: .category(.files), mode: .files))
    model.recordOpen(file, query: Query("fin"))
    model.recordOpen(app, query: Query(""))
    let query = Query("finder")
    let counts = try #require(model.ranking(query)?.counts(in: hits))
    #expect(model.count == 2 && counts == [file.id: 3, app.id: 2])
    #expect(query.ordered(hits, counts: counts).first?.id == file.id)
    #expect(Learning(store).ranking(Query("f", mode: .apps))?.counts(in: hits) == counts)
    model.recordOpen(app)
    let tied = try #require(model.ranking(query)?.counts(in: hits))
    #expect(tied == [file.id: 3, app.id: 3])
    #expect(query.ordered(hits.reversed(), counts: tied).first?.id == app.id)
    model.undo()
    #expect(model.ranking(query)?.counts(in: hits) == counts)
    model.removeObjects([file.id])
    #expect(Learning(store).ranking(Query("fin"))?.counts(in: hits) == [app.id: 2])
}

@MainActor @Test func legacyQueriesMergeIntoObjectTotalsOnce() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let model = Learning(store)
    let first = Item(try f.folder("One")), second = Item(try f.folder("Two"))
    model.recordOpen(first)
    model.recordOpen(first)
    model.recordOpen(second)
    let url = f.root.appendingPathComponent("ranking.json")
    let table = try JSONDecoder().decode([String: [String: Int]].self, from: Data(contentsOf: url))
    let a = try #require(table["counts"]?.first { $0.value == 2 }?.key)
    let b = try #require(table["counts"]?.first { $0.value == 1 }?.key)
    let date = Date().timeIntervalSinceReferenceDate
    let legacy: [String: Any] = [
        "query1": ["preferred": a, "lastUsed": date, "candidate": b, "firstUsed": date],
        "query2": ["uses": [a: ["count": 4, "lastUsed": date], b: ["count": 3, "lastUsed": date]]],
        "query3": ["uses": [b: ["count": 5, "lastUsed": date]]],
    ]
    try JSONSerialization.data(withJSONObject: legacy).write(to: url)
    let query = Query("other")
    let hits = [Hit(first), Hit(second)]
    let upgraded = Learning(store)
    #expect(upgraded.ranking(query)?.counts(in: hits) == [first.id: 6, second.id: 9])
    #expect(try !String(contentsOf: url, encoding: .utf8).contains("query"))
    upgraded.recordOpen(first, query: query)
    #expect(Learning(store).ranking(query)?.counts(in: hits) == [first.id: 7, second.id: 9])
}

@MainActor @Test func pausedLearningDoesNotReadOrChangeObjectTotals() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let model = Learning(store)
    let item = Item(try f.folder("Folder"))
    let query = Query("folder")
    model.recordOpen(item, query: query)
    model.privateSession = true
    model.recordOpen(item, query: query)
    #expect(model.ranking(query) == nil)
    model.privateSession = false
    store.update { $0.learning = false }
    model.recordOpen(item)
    #expect(model.ranking(query) == nil)
    store.update { $0.learning = true }
    #expect(model.ranking(query)?.counts(in: [Hit(item)]) == [item.id: 1])
    model.undo()
    #expect(model.ranking(query) == nil)
    model.recordOpen(item)
    model.clear()
    #expect(model.count == 0 && !model.canUndo && Learning(store).count == 0)
}

@MainActor @Test func learningSkipsSensitiveTermsAndStoresDigests() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let model = Learning(store)
    let item = Item(try f.folder("unique-name"))
    for text in ["123456", "~/file", "https://example.org", "user@example.org", String(repeating: "x", count: 65)] {
        model.recordOpen(item, query: Query(text))
    }
    #expect(model.count == 0)
    let query = Query("private-test-term")
    model.recordOpen(item, query: query)
    let file = f.root.appendingPathComponent("ranking.json")
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(!text.contains(query.normalized) && !text.contains(item.title) && !text.contains(f.root.path))
    let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
    model.recordOpen(item, query: query)
    #expect(model.ranking(query) != nil)
    model.removeObjects([item.id])
    #expect(model.ranking(query) == nil && !model.canUndo)
    #expect(model.count == 0)
}

@MainActor @Test func preferencesAndRecentCleanup() throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("Folder")
    let other = try f.folder("Other")
    let prefs = PreferenceStore(directory: f.root)
    #expect(prefs.update {
        $0.searchHome = false
        $0.fileRoots = [f.root]
        $0.recentEnabled = true
        $0.remember(folder); $0.remember(other); $0.remember(folder)
        $0.shortcut = .suggested
    })
    #expect(prefs.value.recents == [folder, other])
    prefs.update { _ = $0.togglePin(folder) }
    #expect(prefs.value.recents == [other])
    prefs.update { $0.recentEnabled = false }
    let restored = PreferenceStore(directory: f.root)
    #expect(restored.value.pins == [folder] && restored.value.recents.isEmpty)
    #expect(restored.value.shortcut == .suggested)
    prefs.update { $0.excludedPaths.append(folder.url) }
    #expect(prefs.value.pins.isEmpty)
    try Data("broken".utf8).write(to: prefs.file)
    let corrupt = PreferenceStore(directory: f.root)
    #expect(corrupt.readOnly && corrupt.update { $0.expanded = true } == false)
    #expect(try String(contentsOf: prefs.file, encoding: .utf8) == "broken")
}
