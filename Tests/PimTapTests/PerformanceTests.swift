import Foundation
import Testing
@testable import PimTapKit

/// Run using PIMTAP_BENCHMARK=1 swift test -c release --disable-xctest --filter benchmark
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PIMTAP_BENCHMARK"] == "1"))
func benchmarkIsolatedSearch() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let web = try WebFixture(fixture)
    let json = try web.json(repeatCount: 10_000)
    try json.write(to: web.file)
    let store = PreferenceStore(directory: fixture.root)
    store.update { $0.searchHome = false; $0.bookmarks[.chrome] = .direct; $0.bookmarkSources = [web.source] }
    let marks = Bookmarks()
    let session = SearchSession(store: store)
    defer { session.close(); marks.stop() }
    func elapsed(_ start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 }
    func report(_ name: String, _ samples: [Double]) {
        let ordered = samples.sorted()
        let p95 = ordered[Int(ceil(Double(ordered.count) * 0.95)) - 1]
        print("Benchmark \(name) · n=\(ordered.count) · p95=\(String(format: "%.2f", p95)) ms")
    }
    let loadStart = DispatchTime.now().uptimeNanoseconds
    marks.update(store.value)
    while marks.loading { try await Task.sleep(for: .milliseconds(2)) }
    try #require(marks.items.count == 10_000)
    print("Benchmark 10000 bookmark load · \(Int(elapsed(loadStart))) ms")
    session.bookmarks = marks.items
    session.applications = AppCatalog.load(roots: [URL(fileURLWithPath: "/System/Applications")])
    var input = [Double](), lookup = [Double](), validation = [Double](), broad = [Double]()
    for index in 0..<100 {
        let time = DispatchTime.now().uptimeNanoseconds
        session.type("cqcx " + String(9000 + index))
        input.append(elapsed(time))
        while session.pending { await Task.yield() }
        lookup.append(elapsed(time))
        let item = try #require(session.results.selected)
        let verify = DispatchTime.now().uptimeNanoseconds
        try #require(await marks.validate(item))
        validation.append(elapsed(verify))
        do {
            let all = DispatchTime.now().uptimeNanoseconds
            session.type("重庆")
            while session.pending { await Task.yield() }
            broad.append(elapsed(all))
        }
    }
    report("synchronous query work", input)
    report("specific 10000 bookmarks", lookup)
    report("all 10000 bookmarks match", broad)
    report("action revalidation", validation)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PIMTAP_BENCHMARK"] == "1"))
func benchmarkOneDirectory() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let directory = try fixture.folder("目录样本")
    for n in 0..<1000 { try fixture.file("目录样本/年度报告-\(n).txt") }
    let folder = try #require(directory.refreshed())
    let search = FileSearch()
    var elapsed = [Double]()
    for index in 0..<6 {
        let start = DispatchTime.now().uptimeNanoseconds
        let query = Query("baogao " + String(801 + index), scope: .directory(folder, .current))
        let batch = await withCheckedContinuation { continuation in
            search.start(query, policy: fixture.policy, limit: 100) { continuation.resume(returning: $0) }
        }
        elapsed.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        #expect(batch.hits.count == 1)
    }
    print("Benchmark 1000 local files · first \(Int(elapsed.first ?? -1)) ms · subsequent maximum \(Int(elapsed.dropFirst().max() ?? -1)) ms")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PIMTAP_BENCHMARK"] == "1"))
func benchmarkManyEditorProjects() throws {
    let fixture = try ProjectFixture()
    defer { fixture.files.remove() }
    let app = try #require(fixture.idea.object.local)
    let editor = try #require(ProjectEditor.identify(app))
    var snapshot = ProjectSnapshot()
    for i in 0..<1000 {
        let name = i % 10 == 0 ? "API" : "订单服务-\(i)"
        let target = try fixture.files.folder("Work/group\(i)/\(name)")
        let project = EditorProject(editor: editor, target: target, lastUsed: Date(timeIntervalSince1970: 1_700_000_000 - Double(i)), group: "IDE")
        snapshot.items.append(Item(.project(project), title: name, subtitle: "~/Work/group\(i)/\(name)",
                                   keywords: ["IDE", "idea"], splitWords: true))
    }
    let scope = Scope.category(.recentProjects)
    for term in ["", "ddfw", "api", "idea ddfw 655"] {
        var samples: [Double] = []
        for _ in 0..<25 {
            let start = DispatchTime.now().uptimeNanoseconds
            let query = Query(term, scope: scope)
            var results = Results()
            results.mergeProjects(snapshot.filtered(query), query: query)
            let hints = ProjectSnapshot.parentHints(for: results.rows)
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            if term == "api" { try #require(hints.count == 100 && results.selected == nil) }
            if term == "idea ddfw 655" { try #require(results.selected?.title == "订单服务-655") }
        }
        let p95 = samples.sorted()[23]
        print("Benchmark 1000 project matches and labels [\(term)] · p95=\(String(format: "%.2f", p95)) ms")
    }
}
