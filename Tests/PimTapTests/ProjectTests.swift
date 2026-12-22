import Foundation
import Testing
@testable import PimTapKit

struct ProjectFixture {
    let files: Fixture
    let toolbox: Item
    let idea: Item
    let other: Item
    let prefs: Preferences
    let history: ProjectHistory
    let config: URL

    static func app(_ name: String, bundle: String, selector: String?, files: Fixture) throws -> Item {
        let root = "Apps/\(name).app"
        let info = ["CFBundleIdentifier": bundle, "CFBundleShortVersionString": "2026.3.2", "CFBundleName": name, "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: files.file(root + "/Contents/Info.plist"))
        if let selector {
            let json = try JSONSerialization.data(withJSONObject: ["name": name, "version": "2026.3.2", "dataDirectoryName": selector])
            try json.write(to: files.file(root + "/Contents/Resources/product-info.json"))
        }
        return try #require(AppCatalog.application(at: files.root.appendingPathComponent(root, isDirectory: true)))
    }

    static func xml(_ records: [(String, String, Int)]) -> String {
        let entries = records.map { (key, name, time) in
            """
            <entry key="\(key)"><value><RecentProjectMetaInfo>
              <option name="activationTimestamp" value="\(time)"/>
              <option name="customProjectName" value="\(name)"/>
              <option name="binFolder" value="/never/use/this/ide"/>
              <option name="colorInfo"><RecentProjectColorInfo/></option>
              <option name="projectOpenTimestamp" value="1500000000000"/>
            </RecentProjectMetaInfo></value></entry>
            """
        }
        return """
        <application><component name="RecentProjectsManager">
        <option name="additionalInfo"><map>\(entries.joined())</map></option>
        <option name="lastOpenedProject" value="/ignore"/>
        </component></application>
        """
    }

    init() throws {
        let f = try Fixture()
        files = f
        history = ProjectHistory(home: f.root)
        toolbox = try Self.app("JetBrains Toolbox", bundle: JetBrainsHistory.toolbox, selector: nil, files: f)
        idea = try Self.app("IntelliJ IDEA", bundle: "com.jetbrains.intellij", selector: "IntelliJIdea2026.3", files: f)
        other = try Self.app("WebStorm", bundle: "com.jetbrains.WebStorm", selector: "WebStorm2026.3", files: f)
        _ = try f.folder("Work/alpha")
        _ = try f.folder("Work/旧站/alpha")
        _ = try f.folder("Work/新站 项目")
        _ = try f.folder("Work/skipped")
        _ = try f.folder("other/outside")
        try FileManager.default.createSymbolicLink(at: f.root.appendingPathComponent("Work/link"),
                                                  withDestinationURL: f.root.appendingPathComponent("other/outside"))
        let xml = Self.xml([("$USER_HOME$/Work/旧站/alpha", "", 1_600_000_000_000),
                            ("$USER_HOME$/Work/新站 项目", "重庆 &amp; 出行", 1_680_000_000_000),
                            ("$USER_HOME$/Work/alpha", "", 1_700_000_000_000),
                            ("~/Work/alpha", "duplicate", 1_600_000_000_000),
                            ("$USER_HOME$/Work/missing", "missing", 1_690_000_000_000),
                            ("$USER_HOME$/Work/link", "linked", 1_740_000_000_000),
                            ("$USER_HOME$/Work/skipped", "excluded", 1_710_000_000_000),
                            ("$USER_HOME$/other/outside", "excluded", 1_700_000_000_000),
                            ("ssh://remote.invalid/repo", "remote", 1_700_000_000_000)])
        config = try f.file("Library/Application Support/JetBrains/IntelliJIdea2026.3/options/recentProjects.xml", text: xml)
        try f.file("Library/Application Support/JetBrains/WebStorm2026.3/options/recentProjects.xml",
                   text: Self.xml([("$USER_HOME$/Work/alpha", "", 1_650_000_000_000)]))
        var settings = Preferences()
        settings.searchHome = false
        settings.addRoot(try f.folder("Work"), to: \.fileRoots)
        settings.addRoot(try f.folder("Apps"), to: \.appRoots)
        settings.excludedPaths = [try f.folder("Work/skipped").url]
        prefs = settings
    }
}

@Test func directIDEAndToolboxKeepExactVersionPathsAndOrdering() throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let candidates = [f.other, f.idea].compactMap(\.object.local)
    let snapshot = f.history.load(editors: candidates, preferences: f.prefs)
    #expect(snapshot.editorCount == 2 && snapshot.unavailable == 0 && snapshot.skipped == 5)
    #expect(snapshot.items.map(\.title) == ["alpha", "重庆 & 出行", "alpha", "alpha"])
    #expect(snapshot.items.map(\.subtitle) == ["~/Work/alpha", "~/Work/新站 项目", "~/Work/旧站/alpha", "~/Work/alpha"])
    #expect(Set(snapshot.items.map(\.id)).count == 4)
    #expect(snapshot.items.map { $0.object.project?.editor.name } == ["IntelliJ IDEA", "IntelliJ IDEA", "IntelliJ IDEA", "WebStorm"])
    let host = try #require(f.toolbox.object.local)
    let scope = Scope.projects(host)
    #expect(f.toolbox.object.destination == scope)
    #expect(Query("tool").match(f.toolbox)?.rank == 1)
    #expect(snapshot.filtered(Query("cqcx", scope: scope)).map(\.item.title) == ["重庆 & 出行"])
    #expect(snapshot.filtered(Query("xinzhan", scope: scope)).count == 1)
    #expect(snapshot.filtered(Query("alpha 旧站", scope: scope)).count == 1)
    let fullPath = f.files.root.appendingPathComponent("Work/旧站/alpha").path
    #expect(snapshot.filtered(Query(fullPath, scope: scope)).first?.item.subtitle == "~/Work/旧站/alpha")
    #expect(snapshot.filtered(Query("~/Work/旧站/alpha", scope: scope)).count == 1)
    #expect(snapshot.filtered(Query("WebStorm alpha", scope: scope)).first?.item.object.project?.editor.name == "WebStorm")
    #expect(snapshot.filtered(Query("alpha", scope: scope)).map(\.id) == snapshot.items.filter { $0.title == "alpha" }.map(\.id))
    #expect(snapshot.filtered(Query("https://example.org", scope: scope)).isEmpty)
}

@Test func projectActionsRejectChangedTargetsOrRemovedHistory() throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let ide = try #require(f.idea.object.local)
    let projects = f.history.load(editors: [ide], preferences: f.prefs)
    let project = try #require(projects.items.first?.object.project)
    #expect(f.history.validate(project, preferences: f.prefs))
    var denied = f.prefs
    denied.excludedPaths.append(project.target.url)
    #expect(!f.history.validate(project, preferences: denied))
    let original = try Data(contentsOf: f.config)
    try Data(ProjectFixture.xml([]).utf8).write(to: f.config, options: .atomic)
    #expect(!f.history.validate(project, preferences: f.prefs))
    try original.write(to: f.config, options: .atomic)
    try FileManager.default.moveItem(at: project.target.url, to: f.files.root.appendingPathComponent("Work/archived"))
    _ = try f.files.folder("Work/alpha")
    #expect(!f.history.validate(project, preferences: f.prefs))
    let second = try #require(projects.items.last?.object.project)
    try FileManager.default.moveItem(at: ide.url, to: f.files.root.appendingPathComponent("Apps/Archive.app"))
    _ = try ProjectFixture.app("IntelliJ IDEA", bundle: "com.jetbrains.intellij", selector: "IntelliJIdea2026.3", files: f.files)
    #expect(!f.history.validate(second, preferences: f.prefs))
}

@Test func recentXMLIsBoundedAndIgnoresExternalEntitiesAndOtherComponents() throws {
    let f = try Fixture()
    defer { f.remove() }
    let legacy = """
    <application><component name="Other"><option name="recentPaths"><list><option value="not-recent"/></list></option></component>
    <component name="RecentProjectsManager"><option name="recentPaths"><list>
    <option value="file:///tmp/One%20Two"/><option value="$USER_HOME$/Projects/three"/>
    </list></option></component></application>
    """
    let rows = try #require(JetBrainsHistory.parse(Data(legacy.utf8)))
    #expect(rows.count == 2)
    #expect(rows.first?.location(home: f.root)?.path == "/tmp/One Two")
    #expect(rows.last?.location(home: f.root)?.path == f.root.path + "/Projects/three")
    for value in ["<!DOCTYPE root [<!ENTITY f SYSTEM 'file:///tmp/fixture'>]><root>&f;</root>", "<broken>"] {
        #expect(JetBrainsHistory.parse(Data(value.utf8)) == nil)
    }
    for value in ["//host/a", "file://server/path", "https://invalid.example", "../work", "$USER_HOME$/../other", "relative", "~/a\nb"] {
        #expect(ProjectRecord(path: value).location(home: f.root) == nil)
    }
    let bad = try ProjectFixture.app("Bad", bundle: "com.jetbrains.intellij", selector: "IntelliJIdea2026.3/../outside", files: f)
    #expect(ProjectEditor.identify(try #require(bad.object.local)) == nil)
}

@MainActor @Test func onlySelectedEditorIsSearchedAndLateResponsesAreDiscarded() async throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let prefs = PreferenceStore(directory: f.files.root.appendingPathComponent("Prefs"))
    try #require(prefs.update { $0 = f.prefs })
    let session = SearchSession(store: prefs, projects: ProjectCatalog(home: f.files.root))
    session.applications = [f.toolbox, f.idea, f.other]
    var demand: Scope?
    session.demandTabs = { demand = $0; return false }
    session.indexing = false
    session.start()
    session.type("tool")
    #expect(session.results.selected?.id == f.toolbox.id)
    #expect(demand == .root)
    session.enter(try #require(f.toolbox.object.destination))
    session.type("alpha")
    session.type("chongqing")
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.results.rows.count == 1 && session.results.selected?.title == "重庆 & 出行")
    #expect(demand == nil && session.tabs.isEmpty)
    session.updateTabs([f.toolbox], pending: true, refresh: true)
    #expect(!session.pending && session.tabs.isEmpty && session.results.selected?.title == "重庆 & 出行")
    session.type("")
    #expect(session.results.rows.count == 4)
    session.refresh()
    session.close()
    try await Task.sleep(for: .milliseconds(30))
    #expect(session.projects.snapshot.items.isEmpty && session.results.rows.isEmpty && !session.pending)
    session.enter(try #require(f.idea.object.destination))
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.results.rows.count == 3 && session.results.rows.allSatisfy { $0.item.object.project?.editor.app.id == f.idea.id })
    session.back()
    session.close()
}

@MainActor @Test func projectSelectionRequiresTheSameDirectoryAfterSettings() async throws {
    let f = try ProjectFixture()
    defer { f.files.remove() }
    let store = PreferenceStore(directory: f.files.root.appendingPathComponent("Prefs"))
    try #require(store.update { $0 = f.prefs })
    let session = SearchSession(store: store, projects: ProjectCatalog(home: f.files.root))
    session.applications = [f.toolbox, f.idea, f.other]
    session.start()
    session.enter(try #require(f.toolbox.object.destination))
    session.type("alpha")
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    try #require(session.results.rows.count == 3)
    session.results.move(1)
    let saved = session.savePosition()
    let original = try #require(session.results.selected?.object.project)
    session.suspend()
    #expect(session.projects.snapshot.items.isEmpty)
    session.resume(saved, previousMode: store.value.mode, previousStyle: store.value.expanded)
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.results.selectedID == saved.selected)
    session.suspend()
    try FileManager.default.moveItem(at: original.target.url, to: f.files.root.appendingPathComponent("Work/moved"))
    try FileManager.default.createDirectory(at: original.target.url, withIntermediateDirectories: false)
    session.resume(saved, previousMode: store.value.mode, previousStyle: store.value.expanded)
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.results.rows.count == 3 && session.results.selectedID == nil)
    #expect(session.text == "alpha" && session.results.action == 0)
    session.close()
}
