import AppKit
import Testing
@testable import PimTapKit

private func instance(_ pid: pid_t, launched: TimeInterval = 1) -> Item {
    RunningApp(pid: pid, launched: Date(timeIntervalSince1970: launched),
               url: URL(fileURLWithPath: "/Applications/Test Editor.app"), bundleID: "org.example.editor").item(name: "测试编辑器")
}

@MainActor @Test func quitSearchStaysLocalAndTargetsOneInstance() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.searchHome = false; $0.directCalculation = true }
    let session = SearchSession(store: store)
    let a = instance(4321), b = instance(43210)
    var reads = 0
    session.runningApps = { reads += 1; return [a, b] }
    session.demandTabs = { $0 != nil }
    session.start()
    session.type("killer")
    #expect(reads == 0 && Query("kill", scope: .category(.files)).entry == nil)
    session.type("KILL")
    let entry = try #require(session.results.selected)
    #expect(entry.object.destination == .category(.quitApps))
    #expect(Action.available(for: entry, in: .root, running: false, isPath: false, canSave: false) == [.enter])
    #expect(session.runningPreview.rows.count == 2)
    session.type("kill  Test Editor")
    #expect(session.runningPreview.rows.count == 2 && session.tabScope == nil && !session.pending)
    session.enter(.category(.quitApps), select: .restore(b.id))
    #expect(session.text == "Test Editor" && session.results.selectedID == b.id)
    #expect(session.results.numberSelectsOnly && !session.filePending)
    #expect(Action.available(for: b, in: session.scope, running: true, isPath: false, canSave: false) == [.quit, .forceQuit, .reveal, .copyPath])
    for name in ["测试", "csbjq", "ceshi", "editor", "org.example.editor"] {
        session.type(name)
        #expect(Set(session.results.rows.map(\.id)) == [a.id, b.id])
    }
    session.type("4321")
    #expect(session.results.rows.map(\.id) == [a.id])
    session.type("432")
    #expect(session.results.rows.isEmpty)
    session.type("https://example.org")
    #expect(session.address == nil && session.results.rows.isEmpty)
    session.type("2+2")
    #expect(!session.calculating && session.results.rows.isEmpty)
    session.type("")
    session.results.select(a.id, user: true)
    session.results.chooseAction(1)
    session.updateTabs([], pending: true, refresh: true)
    #expect(reads == 1 && !session.pending && session.results.selectedID == a.id)
    session.runningApps = { [b, a] }
    session.runningAppsChanged()
    #expect(session.results.selectedID == a.id && session.results.action == 1)
    session.runningApps = { [b, instance(4321, launched: 2)] }
    session.runningAppsChanged()
    #expect(session.results.rows.count == 2 && session.results.selected == nil && session.results.action == 0)
    session.refresh()
    #expect(session.results.selected == nil)
    #expect(session.back() && session.text == "kill  Test Editor" && session.results.selectedID == entry.id)
    session.close()
    #expect(session.runningPreview.rows.isEmpty)
}

@MainActor @Test func quitCommandRespectsAnExistingAliasAndExcludesProtectedApps() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    store.update { $0.searchHome = false; $0.bindings = [Binding(target: SavedTarget(finder), alias: "kill")] }
    let session = SearchSession(store: store)
    session.applications = [finder]
    session.type("kill")
    #expect(session.results.selectedID == finder.id)
    #expect(session.results.rows.contains { $0.item.object == .entry(.quitApps) })
    #expect(session.runningPreview.rows.allSatisfy {
        guard let app = $0.item.object.runningApp else { return false }
        return app.pid != getpid() && app.bundleID != "com.apple.finder"
    })
    #expect(instance(getpid()).object.runningApp?.resolve() == nil)
    let sample = try #require(ProcessSample(pid: getpid()))
    #expect(sample.memory > 0 && sample.cpu(since: nil) == "—")
}
