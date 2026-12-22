import Foundation
import Testing
@testable import PimTapKit

@Test func guardedWebAddresses() throws {
    let raw = "HTTPS://Example.ORG:443/Review?a=1&b=2#Notes"
    let web = try #require(WebAddress("  " + raw + "  "))
    #expect(web.original == raw)
    #expect(web.comparison == "https://example.org/Review?a=1&b=2#Notes")
    #expect(web.needsConfirmation == false)
    for value in ["http://example.org/", "https://重庆.example/", "https://xn--fiqs8s.example/"] {
        #expect(WebAddress(value)?.needsConfirmation == true)
    }
    for destination in ["/review?a=1&b=2#Notes", "/Review?b=2&a=1#Notes", "/Review?a=1&b=2#notes", "/Re%76iew?a=1&b=2#Notes"] {
        #expect(WebAddress("https://example.org" + destination)?.comparison != web.comparison)
    }
    let literal = try #require(WebAddress("https://[::1:8443]/"))
    let port = try #require(WebAddress("https://[::1]:8443/"))
    #expect(literal.comparison != port.comparison)
    #expect(WebAddress("http://127.0.0.1:80/")?.comparison == "http://127.0.0.1/")
    for value in ["https://", "https://john@example.org/", "javascript:alert(1)", "ftp://example.org", "http://127.1/",
                  "https://example.org:65536", "https://%65xample.org/", "https://user:pass@example.org", "https://example.org/%%",
                  "https://example.org:0/", "https://example..org", "https://example.org/a b", "https://example\n.org/",
                  "https://example.org\\@evil.example", "file:///etc/hosts", "http://2130706433/", "https://host:bad/"] {
        #expect(WebAddress(value) == nil, "invalid URL accepted")
    }
}

struct WebFixture {
    let file: URL
    var source: BookmarkSource
    init(_ fixture: Fixture, browser: Browser = .chrome) throws {
        file = try fixture.file("Bookmarks", text: "")
        source = BookmarkSource(id: UUID(), location: file, browser: browser, profile: "工作")
    }
    func json(_ url: String = "https://example.org/a?a=1#b", repeatCount: Int = 1) throws -> Data {
        var children = (0..<repeatCount).map { ["type": "url", "id": String($0), "name": "重庆出行 \($0)", "url": url] }
        children.append(["type": "url", "id": "invalid", "name": "不采集", "url": "file:///tmp/sample.txt"])
        return try JSONSerialization.data(withJSONObject: ["roots": ["bookmark_bar": ["type": "folder", "name": "常用", "children": children]]])
    }
}

@Test func parseLocalBookmarkFormats() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let web = try WebFixture(fixture)
    var reader = BookmarkReader(web.source)
    let marks = try reader.parse(web.json(repeatCount: 2))
    #expect(marks.count == 2)
    #expect(marks[0].id != marks[1].id)
    #expect(marks[0].object.webAddress?.original == marks[1].object.webAddress?.original)
    #expect(Query("cqcx 工作").match(marks[0]) != nil)
    var domainReader = BookmarkReader(web.source)
    let bookmark = try #require(domainReader.parse(web.json("https://gitlab.example.org/")).first)
    #expect(Query("gitlab.").match(bookmark) != nil)
    var safari = BookmarkReader(BookmarkSource(id: UUID(), location: web.file, browser: .safari, profile: "收藏"))
    let child: [String: Any] = ["WebBookmarkUUID": "abc", "URIDictionary": ["title": "个人"], "URLString": "https://example.org/one"]
    let tree: [String: Any] = ["Children": [child, ["Title": "com.apple.ReadingList", "Children": [child]]]]
    let plist = try PropertyListSerialization.data(fromPropertyList: tree, format: .binary, options: 0)
    #expect(try safari.parse(plist).map(\.title) == ["个人"])
    #expect(throws: BookmarkError.wrongSource) { try reader.parse(plist) }
    let html = #"""
    <!DOCTYPE NETSCAPE-Bookmark-file-1>
    <DT><H3>测试</H3>
    <DT><A HREF="https://example.org/a?b=2&amp;c=1" ICON="ignored">文档 &amp; 示例</A>
    <DT><A HREF="data:text/plain,secret">拒绝</A>
    """#
    let exported = try reader.parse(Data(html.utf8))
    #expect(exported.map(\.title) == ["文档 & 示例"])
    #expect(exported.first?.object.webAddress?.original == "https://example.org/a?b=2&c=1")
    #expect(throws: BookmarkError.unsupported) { try reader.parse(Data("junk".utf8)) }
}

@MainActor @Test func frequentlyOpenedBookmarkSurvivesResultLimit() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let web = try WebFixture(fixture)
    var reader = BookmarkReader(web.source)
    let items = try reader.parse(web.json(repeatCount: 205))
    let target = try #require(items.last)
    let store = PreferenceStore(directory: fixture.root)
    store.update { $0.searchHome = false; $0.bookmarks = [.chrome: .direct] }
    let learning = Learning(store)
    let session = SearchSession(store: store)
    defer { session.close() }
    session.bookmarks = items
    session.ranking = learning.ranking
    func search() async throws {
        session.type("cqcx")
        while session.pending { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.results.rows.count == 200)
    }
    try await search()
    #expect(!session.results.rows.contains { $0.id == target.id })
    learning.recordOpen(target, query: Query("重庆"))
    try await search()
    #expect(session.results.selectedID == target.id)
}

@MainActor @Test func bookmarkSnapshotsAliasesAndRevocation() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let web = try WebFixture(fixture)
    try web.json().write(to: web.file)
    let store = PreferenceStore(directory: fixture.root)
    let session = SearchSession(store: store)
    let service = Bookmarks()
    defer { service.stop(); session.close() }
    #expect(store.update {
        $0.searchHome = false
        $0.bookmarkSources = [web.source]
        $0.bookmarks = [.chrome: .direct]
    })
    service.update(store.value)
    while service.loading { try await Task.sleep(for: .milliseconds(10)) }
    let item = try #require(service.items.first)
    #expect(await service.validate(item))
    session.applications = [try #require(AppCatalog.application(at: AppCatalog.finder))]
    session.bookmarks = service.items
    #expect(store.update { $0.editBinding(for: item) { $0.alias = "finder" } })
    session.type("finder")
    #expect(session.results.selectedID == item.id)
    try await Task.sleep(for: .milliseconds(75))
    #expect(session.results.selectedID == item.id && session.results.rows.count == 2)
    #expect(store.update { $0.bookmarks[.chrome] = .scope })
    session.type("finder")
    #expect(session.results.rows.map(\.item.kind) == [.app])
    session.enter(.category(.bookmarks), preserveText: true)
    #expect(session.results.selectedID == item.id)
    try web.json("https://example.org/replaced").write(to: web.file, options: .atomic)
    #expect(await service.validate(item) == false)
    #expect(store.update { $0.bookmarks[.chrome] = .off })
    service.update(store.value)
    #expect(service.items.isEmpty)
    #expect(store.value.aliases.isEmpty)
    try await Task.sleep(for: .milliseconds(80))
    #expect(service.items.isEmpty)
    #expect(await service.validate(item) == false)
}

@MainActor @Test func addingAProfileOrTemporaryFailureDoesNotEraseAnother() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let primary = try WebFixture(f)
    let second = BookmarkSource(id: UUID(), location: try f.file("more.json"), browser: .chrome, profile: "个人")
    try primary.json().write(to: primary.file)
    try primary.json().write(to: second.location)
    let service = Bookmarks()
    defer { service.stop() }
    var preferences = Preferences()
    preferences.bookmarks[.chrome] = .direct
    preferences.bookmarkSources = [primary.source]
    var removed = Set<String>()
    service.onRemoved = { removed.formUnion($0) }
    func refresh() async throws {
        service.update(preferences)
        let until = ContinuousClock.now.advanced(by: .seconds(5))
        while service.loading && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!service.loading)
    }
    try await refresh()
    let original = try #require(service.items.first)
    preferences.bookmarkSources.append(second)
    try await refresh()
    #expect(removed.isEmpty && service.items.count == 2)
    let other = try #require(service.items.last)
    try #require(original.id != other.id)
    try Data("bad".utf8).write(to: primary.file, options: .atomic)
    try await refresh()
    #expect(service.failures.contains(primary.source.id))
    #expect(service.items.map(\.id) == [other.id] && removed.isEmpty)
    try primary.json().write(to: primary.file, options: .atomic)
    try await refresh()
    #expect(service.items.first?.id == original.id && removed.isEmpty)
    try primary.json("https://example.org/new").write(to: primary.file, options: .atomic)
    try await refresh()
    #expect(removed == [original.id])
    preferences.bookmarkSources.removeLast()
    try await refresh()
    #expect(removed == [original.id, other.id])
}

@MainActor @Test func incompleteBookmarkExportsCannotProveRemoval() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let web = try WebFixture(f)
    let service = Bookmarks()
    defer { service.stop() }
    var prefs = Preferences()
    prefs.bookmarkSources = [web.source]
    prefs.bookmarks[.chrome] = .direct
    var removed = Set<String>()
    service.onRemoved = { removed.formUnion($0) }
    func reload(_ content: String) async throws {
        try Data(content.utf8).write(to: web.file, options: .atomic)
        service.update(prefs)
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while service.loading && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!service.loading)
    }
    let header = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n"
    let link = #"<DT><A HREF="https://example.org/test">项目</A>"#
    let complete = header + "<DL><p>\n" + link + "\n</DL><p>"
    try await reload(complete)
    let original = try #require(service.items.first)
    for partial in [header, header + "<DL><p>\n" + link, #"{"roots":{"bookmark_bar":{"children":"broken"}}}"#] {
        try await reload(partial)
        #expect(service.verifiedSources.isEmpty && service.items.isEmpty && removed.isEmpty)
        #expect(await service.validate(original) == false)
    }
    try await reload(complete)
    #expect(service.items.first?.id == original.id && removed.isEmpty)
    try await reload(header + "<DL><p>\n</DL><p>")
    #expect(service.verifiedSources == [web.source.id] && removed == [original.id])
}

@MainActor @Test func multipleExactURLsRequireSelectionAndRevocationRemovesTargets() throws {
    let f = try Fixture()
    defer { f.remove() }
    let prefs = PreferenceStore(directory: f.root)
    prefs.update { $0.tabs = [.chrome: .direct, .edge: .scope] }
    let session = SearchSession(store: prefs)
    let url = try #require(WebAddress("https://example.org/page#section"))
    func tab(_ id: Int, browser: Browser = .chrome) -> Item {
        let tab = Tab(browser: browser, session: UUID(), profile: "fixture", window: id, number: id, address: url)
        return Item(.tab(tab), title: "Site", subtitle: browser.rawValue)
    }
    let first = tab(2)
    let second = tab(3)
    session.tabs = [first, second, tab(4, browser: .edge)]
    session.type("https://EXAMPLE.ORG:443/page#section")
    #expect(session.results.rows.count == 2 && session.results.selectedID == nil && session.results.numberSelectsOnly)
    session.results.select(first.id, user: true)
    session.updateTabs([second], pending: false, refresh: true)
    #expect(session.results.selectedID == nil && session.results.rows.map(\.id) == [second.id])
    session.type("https://example.org/page#Section")
    #expect(session.results.rows.isEmpty)
    session.type(url.original)
    #expect(session.results.selectedID == second.id)
    session.updateTabs([], pending: false, refresh: true)
    #expect(session.results.selectedID == nil && session.results.rows.isEmpty)
    session.close()
}

@MainActor @Test func newAddressFollowsSettingsUntilTheUserChoosesABrowser() throws {
    let f = try Fixture()
    defer { f.remove() }
    let prefs = PreferenceStore(directory: f.root)
    prefs.update { $0.searchHome = false; $0.tabs = [.chrome: .direct] }
    let session = SearchSession(store: prefs)
    defer { session.close() }
    let address = try #require(WebAddress("https://example.org/new"))
    let apps = try ["One", "Two"].map { name in
        let folder = try f.folder(name + ".app")
        return try #require(DiskObject.read(folder.url, appID: "test." + name, name: name))
    }
    session.browserApps = apps
    session.type(address.original)
    session.refresh()
    #expect(session.results.selected?.title == "One")
    let automatic = session.savePosition()
    session.suspend()
    prefs.update { $0.webBrowserID = apps[1].bundleID }
    session.resume(automatic, previousMode: .mixed, previousStyle: false)
    #expect(session.results.selected?.title == "Two")
    session.results.move(1)
    let explicit = session.savePosition()
    session.updateTabs([], pending: false, partial: true, refresh: true)
    #expect(session.results.selected?.title == "One")
    session.suspend()
    session.resume(explicit, previousMode: .mixed, previousStyle: false)
    #expect(session.results.selected?.title == "One")
    session.suspend()
    session.resume(automatic, previousMode: .mixed, previousStyle: false)
    session.updateTabs([], pending: false, partial: true, refresh: true)
    #expect(session.results.selected == nil && session.results.numberSelectsOnly)
    session.suspend()
    session.demandTabs = { $0 != nil }
    session.resume(automatic, previousMode: .mixed, previousStyle: false)
    let tab = Tab(browser: .chrome, session: UUID(), profile: "个人", window: 9, number: 77, address: address)
    session.updateTabs([Item(.tab(tab), title: "New", subtitle: "")], pending: false, refresh: true)
    #expect(session.results.selected == nil && session.results.rows.count == 1)
    session.suspend()
    session.resume(automatic, previousMode: .mixed, previousStyle: false)
    session.updateTabs([], pending: false, partial: true, refresh: true)
    #expect(session.results.selected == nil && session.results.numberSelectsOnly)
}

@MainActor @Test func incompleteTabSnapshotCannotEstablishAUniqueAddress() throws {
    let f = try Fixture()
    defer { f.remove() }
    let prefs = PreferenceStore(directory: f.root)
    prefs.update { $0.searchHome = false; $0.tabs = [.chrome: .direct] }
    let session = SearchSession(store: prefs)
    let address = try #require(WebAddress("https://example.org/work"))
    let tab = Tab(browser: .chrome, session: UUID(), profile: "个人", window: 9, number: 77, address: address)
    let item = Item(.tab(tab), title: "Review", subtitle: tab.profile)
    session.demandTabs = { $0 != nil }
    session.type(address.original)
    #expect(session.tabScope == .root && session.pending)
    session.updateTabs([item], pending: false, partial: true, refresh: true)
    #expect(session.results.rows.map(\.id) == [item.id] && session.tabPartial)
    #expect(session.results.selectedID == nil && session.results.numberSelectsOnly)
    session.results.select(item.id, user: true)
    let saved = session.savePosition()
    session.suspend()
    #expect(session.tabScope == nil && !session.tabPartial && session.tabs.isEmpty)
    session.resume(saved, previousMode: .mixed, previousStyle: false)
    session.updateTabs([item], pending: false, partial: true, refresh: true)
    #expect(session.results.selectedID == item.id && session.results.numberSelectsOnly)
    for input in ["", "~/sample", "pdf", ",folder", "'text"] {
        session.type(input)
        #expect(session.tabScope == nil && !session.tabPartial)
    }
    session.type(address.original)
    session.updateTabs([item], pending: false, refresh: true)
    #expect(session.results.selectedID == item.id && !session.results.numberSelectsOnly)
    session.close()
}

@MainActor @Test func resumingWithPendingTabsRestoresOnlyExplicitSelection() throws {
    let f = try Fixture()
    defer { f.remove() }
    let prefs = PreferenceStore(directory: f.root)
    prefs.update { $0.searchHome = false; $0.tabs = [.chrome: .direct] }
    let session = SearchSession(store: prefs)
    let address = try #require(WebAddress("https://example.org/work"))
    func page(_ name: String) -> Item {
        let tab = Tab(browser: .chrome, session: UUID(), profile: name, window: 8, number: 22, address: address)
        return Item(.tab(tab), title: "Review", subtitle: name)
    }
    let work = page("工作"), personal = page("个人")
    var pending = true
    session.demandTabs = { $0 != nil && pending }
    session.type(address.original)
    #expect(session.pending && session.results.rows.isEmpty)
    pending = false
    session.updateTabs([personal, work], pending: false, refresh: true)
    #expect(session.results.numberSelectsOnly && session.results.selected == nil)
    session.results.select(work.id, user: true)
    let saved = session.savePosition()
    session.suspend()
    #expect(session.tabs.isEmpty && session.results.rows.isEmpty)
    pending = true
    session.resume(saved, previousMode: .mixed, previousStyle: false)
    let generation = session.results.generation
    session.updateTabs([personal], pending: true, refresh: true)
    #expect(session.results.selected == nil && session.pending)
    pending = false
    session.updateTabs([work, personal], pending: false, refresh: true)
    #expect(session.results.selectedID == work.id && session.results.numberSelectsOnly)
    #expect(session.results.generation == generation)
    session.results.chooseAction(1)
    session.updateTabs([personal, work], pending: false, refresh: true)
    #expect(session.results.selectedID == work.id && session.results.action == 1)
    session.suspend()
    pending = true
    session.resume(saved, previousMode: .mixed, previousStyle: false)
    pending = false
    session.updateTabs([personal], pending: false, refresh: true)
    #expect(session.results.selectedID == nil && session.results.rows.count == 1)
    session.close()
}
