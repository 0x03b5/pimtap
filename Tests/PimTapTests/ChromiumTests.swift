import AppKit
import Testing
@testable import PimTapKit

@MainActor @Test func automaticBookmarksRespectScopeSelectionAndRevocation() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let web = try WebFixture(fixture)
    let data = try web.json("https://gitlab.example.org/")
    try data.write(to: web.file)
    for name in ["Google/Chrome/Default/Bookmarks", "Google/Chrome/Profile 2/AccountBookmarks",
                 "Google/Chrome/Guest Profile/Bookmarks", "Google/Chrome/System Profile/Bookmarks",
                 "Microsoft Edge/Default/Bookmarks"] {
        try data.write(to: fixture.file(name))
    }
    let linked = fixture.root.appendingPathComponent("Google/Chrome/Profile 3")
    try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: fixture.root)
    let store = PreferenceStore(directory: fixture.root)
    let service = Bookmarks(support: fixture.root)
    defer { service.stop() }
    func refresh() async throws {
        service.update(store.value)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while service.loading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!service.loading)
    }
    try await refresh()
    #expect(service.items.isEmpty)
    store.update { $0.searchHome = false; $0.bookmarks[.chrome] = .direct }
    try await refresh()
    #expect(service.items.count == 2 && service.sources.count == 2)
    let first = try #require(service.items.first)
    #expect(await service.validate(first))
    store.update { $0.editBinding(for: first) { $0.alias = "gl" } }
    let reloaded = PreferenceStore(directory: fixture.root)
    #expect(reloaded.value.aliases["gl"] == first.id && reloaded.value.bookmarkSources.isEmpty)
    try data.write(to: service.sources[0].location, options: .atomic)
    try await refresh()
    #expect(service.items.first?.id == first.id)
    let session = SearchSession(store: store)
    defer { session.close() }
    session.bookmarks = service.items
    session.type("gitlab.")
    while session.pending { try await Task.sleep(for: .milliseconds(5)) }
    #expect(session.results.rows.count == 2)
    store.update { $0.bookmarkSources = [web.source] }
    try await refresh()
    #expect(service.items.count == 1 && service.sources == [web.source])
    #expect(await service.validate(first) == false)
    store.update { $0.bookmarkSources = []; $0.bookmarks[.edge] = .scope }
    try await refresh()
    #expect(service.items.count == 3)
    store.update { $0.editBinding(for: first) { $0.alias = "gl" } }
    store.update { $0.bookmarks = [:] }
    service.update(store.value)
    #expect(store.value.aliases.isEmpty && service.items.isEmpty && service.sources.isEmpty)
}

private typealias AE = NSAppleEventDescriptor

// Use actual Apple event descriptors. Check the property, container and write
// order without prompting for access to any installed browser.
private final class ChromiumFixture {
    enum Error: Swift.Error { case unexpected }
    var mode = "normal"
    var url = "https://gitlab.example.org/"
    var ids = [14, 21]
    var active = 1
    var writes = [String]()
    var reads = [String]()
    var reorder = false
    var denied = false
    var namedRoots = false
    var missingSibling = false
    var closedWindow = false
    func list(_ values: [String]) -> AE {
        let list = AE.list()
        for value in values { list.insert(AE(string: value), at: 0) }
        return list
    }
    func send(_ event: AE) throws -> AE {
        guard event.eventClass == kAECoreSuite, let spec = event.paramDescriptor(forKeyword: keyDirectObject),
              spec.descriptorType == typeObjectSpecifier,
              let code = spec.forKeyword(OSType(keyAEKeyData))?.typeCodeValue,
              let owner = spec.forKeyword(OSType(keyAEContainer)),
              let kind = owner.forKeyword(OSType(keyAEDesiredClass))?.typeCodeValue,
              let key = owner.forKeyword(OSType(keyAEKeyData)) else { throw Error.unexpected }
        let reply = AE(eventClass: kCoreEventClass, eventID: kAEAnswer, targetDescriptor: nil, returnID: 0, transactionID: 0)
        if denied { reply.setParam(AE(int32: Int32(errAEEventNotPermitted)), forKeyword: keyErrorNumber); return reply }
        func four(_ value: UInt32) -> String { String(decoding: withUnsafeBytes(of: value.bigEndian) { Array($0) }, as: UTF8.self) }
        let property = four(code)
        if let value = event.paramDescriptor(forKeyword: keyAEData) {
            guard event.eventID == kAESetData, key.stringValue == "7" else { throw Error.unexpected }
            writes.append(property)
            if property == "acTI" { active = Int(value.int32Value) }
            return reply
        }
        reads.append(property)
        let result: AE
        switch (four(kind), property) {
        case ("prop", "pnam"):
            result = AE(string: four(key.typeCodeValue) == "ChBB" ? "书签栏" : "其他书签")
        case ("CrBF", "pnam"):
            let parent = owner.forKeyword(OSType(keyAEContainer))
            if namedRoots {
                let parentKey = parent?.forKeyword(OSType(keyAEKeyData))
                result = list(parentKey?.descriptorType == typeType && parentKey.map({ four($0.typeCodeValue) }) == "ChBB" ? ["研发"] : [])
            } else { result = list(parent?.descriptorType == typeNull ? ["Bookmarks Bar", "Other"] : []) }
        case ("CrBI", _):
            let folder = owner.forKeyword(OSType(keyAEContainer))
            guard let folderKey = folder?.forKeyword(OSType(keyAEKeyData)) else { throw Error.unexpected }
            if folderKey.descriptorType == typeType {
                if missingSibling && four(folderKey.typeCodeValue) == "ChOB" { throw Error.unexpected }
                result = list([])
            }
            else if folderKey.int32Value == 2 { result = list([]) }
            else if key.descriptorType == typeAbsoluteOrdinal {
                switch property {
                case "ID  ": result = list(["5", "9"])
                case "URL ": result = list([url, "file:///private/test"])
                case "pnam": result = list(["工作", "file"])
                default: throw Error.unexpected
                }
            } else { result = AE(string: property == "ID  " ? "5" : url) }
        case ("cwin", "ID  "):
            guard key.descriptorType == typeAbsoluteOrdinal else { throw Error.unexpected }
            result = list(closedWindow ? ["6", "7", "8"] : ["6", "7"])
        case ("cwin", "mode"):
            if key.stringValue == "8" {
                reply.setParam(AE(int32: -1728), forKeyword: keyErrorNumber)
                return reply
            }
            result = AE(string: key.stringValue == "6" ? "incognito" : mode)
        case ("cwin", "acTI"): result = AE(int32: Int32(active))
        case ("cwin", "pmnd"): result = AE(boolean: true)
        case ("CrTb", _):
            let window = owner.forKeyword(OSType(keyAEContainer))
            guard window?.forKeyword(OSType(keyAEKeyData))?.stringValue == "7",
                  window?.forKeyword(OSType(keyAEKeyForm))?.enumCodeValue == OSType(formUniqueID) else { throw Error.unexpected }
            if key.descriptorType == typeAbsoluteOrdinal {
                switch property {
                case "ID  ": result = list(ids.map(String.init))
                case "URL ": result = list(["chrome://settings", url])
                case "pnam":
                    result = list(["Settings", "Review\n\"项目\""])
                    if reorder { ids.reverse() }
                default: throw Error.unexpected
                }
            } else {
                guard key.int32Value == 2 else { throw Error.unexpected }
                result = AE(string: property == "URL " ? url : String(ids[1]))
            }
        default: throw Error.unexpected
        }
        reply.setParam(result, forKeyword: keyDirectObject)
        return reply
    }
}

@Test func namedRootsTraverseNestedBookmarksAndIsolateFailures() throws {
    let fixture = ChromiumFixture()
    fixture.namedRoots = true
    let events = ChromiumEvents(pid: getpid(), transport: fixture.send)
    for missing in [false, true] {
        fixture.missingSibling = missing
        let snapshot = try events.bookmarks(browser: .chrome, session: UUID())
        try #require(snapshot.items.count == 1 && snapshot.partial == missing)
        guard case let .bookmark(mark) = snapshot.items[0].object else { throw ChromiumFixture.Error.unexpected }
        #expect(mark.folder == "书签栏 / 研发" && mark.automationPath?.root == .bar)
        #expect(try events.validate(mark))
    }
    fixture.denied = true
    #expect(throws: ChromiumEvents.Failure.denied) { try events.bookmarks(browser: .chrome, session: UUID()) }
}

@Test func closingOneWindowDoesNotDiscardOtherWindows() throws {
    let fixture = ChromiumFixture()
    fixture.closedWindow = true
    let events = ChromiumEvents(pid: getpid(), transport: fixture.send)
    let snapshot = try events.snapshot(browser: .chrome, session: UUID())
    #expect(snapshot.partial && snapshot.items.count == 1)
}

@Test func chromiumFiltersBeforeReadingAndSwitchesOnlyOriginalTab() throws {
    let fixture = ChromiumFixture()
    let events = ChromiumEvents(pid: getpid(), transport: fixture.send)
    let snapshot = try events.snapshot(browser: .chrome, session: UUID())
    try #require(snapshot.items.count == 1 && !snapshot.partial)
    let item = snapshot.items[0]
    #expect(item.title == "Review\n\"项目\"" && Query("gitlab.").match(item) != nil)
    guard case .tab(let tab) = item.object else { throw ChromiumFixture.Error.unexpected }
    try events.perform(tab, activate: false)
    #expect(fixture.writes.isEmpty)
    try events.perform(tab, activate: true)
    #expect(fixture.writes == ["acTI", "pmnd", "pidx"] && fixture.active == 2)
    fixture.writes = []
    fixture.url += "changed"
    #expect(throws: ChromiumEvents.Failure.changed) { try events.perform(tab, activate: true) }
    fixture.url = tab.address.original
    fixture.ids[1] += 1
    #expect(throws: ChromiumEvents.Failure.changed) { try events.perform(tab, activate: true) }
    #expect(fixture.writes.isEmpty)
    fixture.mode = "unknown"
    fixture.reads = []
    #expect(try events.snapshot(browser: .edge, session: UUID()).items.isEmpty)
    #expect(fixture.reads == ["ID  ", "mode", "mode"])
    fixture.mode = "normal"
    fixture.reorder = true
    let conflicted = try events.snapshot(browser: .chrome, session: UUID())
    #expect(conflicted.partial && conflicted.items.isEmpty)
    fixture.denied = true
    #expect(throws: ChromiumEvents.Failure.denied) { try events.snapshot(browser: .chrome, session: UUID()) }
}

@MainActor @Test func automaticBrowserBookmarksWorkWithoutFileOrTabs() throws {
    let f = try Fixture()
    defer { f.remove() }
    let fixture = ChromiumFixture()
    let events = ChromiumEvents(pid: getpid(), transport: fixture.send)
    let snapshot = try events.bookmarks(browser: .chrome, session: UUID())
    try #require(snapshot.items.count == 1 && !snapshot.partial)
    let item = snapshot.items[0]
    guard case .bookmark(let bookmark) = item.object else { throw ChromiumFixture.Error.unexpected }
    #expect(bookmark.folder == "Bookmarks Bar" && item.title == "工作" && !fixture.reads.contains("mode"))
    #expect(try events.validate(bookmark))
    fixture.url += "moved"
    #expect(try !events.validate(bookmark) && fixture.writes.isEmpty)
    let store = PreferenceStore(directory: f.root)
    store.update { $0.bookmarks = [.chrome: .direct]; $0.searchHome = false }
    let session = SearchSession(store: store)
    session.demandTabs = { $0 != nil }
    session.type("gitlab.")
    session.updateTabs([], liveBookmarks: snapshot.items, pending: false, refresh: true)
    #expect(session.results.selectedID == item.id && session.tabs.isEmpty)
    session.type("gitlab.example")
    #expect(session.results.selectedID == item.id)
    session.enter(.category(.tabs))
    #expect(session.results.rows.isEmpty)
    session.close()
    #expect(session.webItems(in: .root).isEmpty)
}

@MainActor @Test func aPreparedButDisconnectedBridgeStillUsesNativeSearch() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let setup = BrowserSetup(support: f.root, executable: f.root.appendingPathComponent("test"), resources: resources)
    try setup.install(.chrome)
    let legacy = TabBridge(location: f.root.appendingPathComponent("test.sock"))
    let automation = BrowserAutomation(legacy: legacy, setup: setup, running: { _ in .current }) { pid, browser, session, bookmarks in
        let events = ChromiumEvents(pid: pid, transport: ChromiumFixture().send)
        return try bookmarks ? events.bookmarks(browser: browser, session: session) : events.snapshot(browser: browser, session: session)
    }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.searchHome = false; $0.tabs[.chrome] = .direct; $0.bookmarks[.chrome] = .direct }
    let session = SearchSession(store: store)
    defer { session.close(); automation.stop() }
    automation.configure(store.value)
    #expect(legacy.connected && legacy.count(.chrome) == 0 && !automation.isRefreshing)
    session.demandTabs = { [weak automation] scope in
        automation?.request(scope == nil ? [] : [.chrome], bookmarks: scope == nil ? [] : [.chrome])
        return automation?.isRefreshing ?? false
    }
    automation.didChange = { [weak automation] tabs, marks in
        session.updateTabs(tabs, liveBookmarks: marks, pending: automation?.isRefreshing ?? false, refresh: true)
    }
    session.type("gitlab.")
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while session.pending && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    #expect(!session.pending && session.results.rows.map(\.item.kind) == [.tab, .bookmark])
    #expect(automation.summary(.chrome).contains(L.text("browserAutomation.accessGrantedToTabsIn")))
    session.type("")
    #expect(session.webItems(in: .root).isEmpty)
    session.type("gitlab.")
    automation.configure(Preferences())
    try await Task.sleep(for: .milliseconds(30))
    #expect(session.webItems(in: .root).isEmpty && !session.pending && !legacy.connected)
}

@MainActor @Test func automaticBookmarkFallbackAndMixedArrivalOrder() async throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let web = try WebFixture(fixture)
    let file = try fixture.file("Google/Chrome/Default/Bookmarks")
    try web.json(repeatCount: 0).write(to: file)
    let service = Bookmarks(support: fixture.root)
    let store = PreferenceStore(directory: fixture.root)
    let session = SearchSession(store: store)
    defer { service.stop(); session.close() }
    let folder = try fixture.folder("gitlab.dir")
    let disk = try #require(DiskObject.read(fixture.file("gitlab.go")))
    let app = try #require(AppCatalog.application(at: AppCatalog.finder))
    store.update {
        $0.searchHome = false
        $0.fileRoots = [fixture.root]
        $0.pins = [disk, folder]
        $0.bookmarks[.chrome] = .direct
        $0.tabs[.chrome] = .direct
    }
    func reload() async throws {
        service.update(store.value)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while service.loading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!service.loading)
    }
    try await reload()
    #expect(service.needsAutomation(.chrome) && !service.needsAutomation(.edge))
    let chrome = ChromiumFixture()
    let events = ChromiumEvents(pid: getpid(), transport: chrome.send)
    let tabs = try events.snapshot(browser: .chrome, session: UUID()).items
    let marks = try events.bookmarks(browser: .chrome, session: UUID()).items
    session.demandTabs = { $0 != nil }
    session.type("gitlab.")
    session.updateTabs([], liveBookmarks: marks, pending: true, refresh: true)
    #expect(session.results.selected?.kind == .bookmark)
    session.updateTabs(tabs, liveBookmarks: marks, pending: false, refresh: true)
    #expect(session.results.selected?.kind == .tab)

    session.updateTabs([], pending: true, refresh: false)
    session.applications = [Item(app.object, title: "gitlab.", subtitle: "")]
    session.type("gitlab.")
    #expect(session.results.rows.map(\.item.kind) == [.app, .folder, .file])
    session.updateTabs([], liveBookmarks: marks, pending: true, refresh: true)
    #expect(session.results.rows.map(\.item.kind) == [.app, .bookmark, .folder, .file])
    #expect(session.results.selectedID == app.id)
    session.updateTabs(tabs, liveBookmarks: marks, pending: false, refresh: true)
    let order: [Kind] = [.app, .tab, .bookmark, .folder, .file]
    #expect(session.results.rows.map(\.item.kind) == order && session.results.selectedID == app.id)
    #expect(session.results.added.isEmpty)
    let hits = session.results.rows.map { Hit($0.item, rank: $0.item.kind == .tab ? 5 : 1) }
    #expect(session.query.ordered(hits.reversed()).map(\.item.kind) == order)
    let tab = try #require(hits.first { $0.item.kind == .tab })
    let mark = try #require(hits.first { $0.item.kind == .bookmark })
    let counts = [disk.id: 5, app.id: 4, mark.id: 3, tab.id: 2, folder.id: 2]
    let ranked: [Kind] = [.app, .file, .bookmark, .tab, .folder]
    #expect(session.query.ordered(hits.reversed(), counts: counts).map(\.item.kind) == ranked)
    let entry = Hit(Item(.entry(.tabs), title: "搜索标签", subtitle: ""), rank: 1)
    let alias = Hit(Item(folder), rank: 0)
    #expect(session.query.ordered([entry, alias] + hits, counts: counts).prefix(3).map(\.id) == [folder.id, entry.id, app.id])

    let learning = Learning(store)
    session.ranking = learning.ranking
    for item in [Item(disk), Item(disk), tab.item] {
        learning.recordOpen(item, query: Query("git"))
    }
    session.updateTabs([], pending: true, refresh: false)
    session.type("gitlab.")
    session.updateTabs(tabs, liveBookmarks: marks, pending: false, refresh: true)
    #expect(session.results.rows.map(\.item.kind) == [.app, .file, .tab, .bookmark, .folder])
    #expect(session.results.selectedID == app.id)
    #expect(learning.ranking(session.query)?.counts(in: hits) == [disk.id: 2, tab.id: 1])
    #expect(Learning(store).ranking(session.query)?.counts(in: hits) == [disk.id: 2])
    store.update { $0.tabs[.chrome] = .off }
    learning.removeDisabledTabs()
    store.update { $0.tabs[.chrome] = .direct }
    #expect(!learning.canUndo && learning.ranking(session.query)?.counts(in: hits) == [disk.id: 2])
    session.ranking = nil
    session.updateTabs([], pending: false, refresh: false)
    session.type("gitlab.")
    session.results.move(1)
    session.results.chooseAction(1)
    session.updateTabs(tabs, liveBookmarks: marks, pending: false, refresh: true)
    #expect(session.results.selectedID == folder.id && session.results.action == 1 && session.results.selectedIndex == 1)
    let account = try fixture.file("Google/Chrome/Default/AccountBookmarks")
    try web.json(chrome.url).write(to: account)
    let picked = BookmarkSource.profileFiles(.chrome, in: account.deletingLastPathComponent())
    #expect(picked.map(\.location) == [file, account] && picked.last?.displayProfile == "Default" + L.text("bookmarks.accountBookmarks"))
    try await reload()
    #expect(!service.needsAutomation(.chrome) && service.items.count == 1)
    let secondProfile = try fixture.file("Google/Chrome/Profile 2/Bookmarks")
    try web.json(repeatCount: 0).write(to: secondProfile)
    try await reload()
    #expect(service.needsAutomation(.chrome) && service.items.count == 1)
    try web.json(chrome.url).write(to: secondProfile)
    try Data("broken".utf8).write(to: file, options: .atomic)
    try await reload()
    #expect(service.needsAutomation(.chrome) && service.items.count == 2)
    let saved = try #require(service.items.first)
    session.bookmarks = [saved]
    let duplicate = Item(marks[0].object, title: saved.title, subtitle: saved.subtitle)
    session.updateTabs(tabs, liveBookmarks: [duplicate], pending: false, refresh: false)
    #expect(session.webItems(in: .root).map(\.id) == [tabs[0].id, saved.id])
    session.type(chrome.url)
    session.updateTabs(tabs, liveBookmarks: [duplicate], pending: false, refresh: true)
    #expect(session.results.rows.map(\.item.kind) == [.tab, .bookmark] && session.results.selected == nil)
    store.update { $0.bookmarkSources = [web.source] }
    try await reload()
    #expect(!service.needsAutomation(.chrome))
}

@MainActor @Test func browserFolderGrantRestoresOnlyTheChosenBrowser() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let web = try WebFixture(f)
    let root = try f.folder("Google/Chrome").url
    for path in ["Google/Chrome/Default/Bookmarks", "Google/Chrome/Profile 1/AccountBookmarks",
                 "Google/Chrome/Guest Profile/Bookmarks", "Microsoft Edge/Default/Bookmarks"] {
        try web.json("https://gitlab.example.org/").write(to: f.file(path))
    }
    let grant = try BrowserFolderAccess.grant(for: root, browser: .chrome, support: f.root)
    #expect(throws: BookmarkError.wrongSource) { try BrowserFolderAccess.grant(for: f.root, browser: .chrome, support: f.root) }
    #expect(BrowserFolderAccess(grant: grant, browser: .edge, support: f.root) == nil)
    #expect(BrowserFolderAccess(grant: grant, browser: .safari, support: f.root) == nil)
    let store = PreferenceStore(directory: f.root)
    try #require(store.update { prefs in
        prefs.bookmarks = [.chrome: .direct]
        prefs.browserFolderGrants = [.chrome: grant]
        prefs.searchHome = false
    })
    let restored = PreferenceStore(directory: f.root)
    let saved = try #require(restored.value.browserFolderGrants?[.chrome])
    #expect(BrowserFolderAccess(grant: saved, browser: .chrome, support: f.root) != nil)
    let service = Bookmarks(support: f.root)
    defer { service.stop() }
    service.update(restored.value)
    let limit = ContinuousClock.now.advanced(by: .seconds(3))
    while service.loading && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
    #expect(!service.loading && service.items.count == 2 && !service.needsAutomation(.chrome))
    #expect(service.items.allSatisfy { Query("gitlab.").match($0) != nil })
    #expect(restored.value.fileRoots.isEmpty && restored.value.bookmarkSources.isEmpty)
    restored.update { $0.bookmarks[.chrome] = .off }
    service.update(restored.value)
    #expect(service.items.isEmpty && PreferenceStore(directory: f.root).value.browserFolderGrants == nil)
    restored.update { $0.bookmarks[.chrome] = .direct; $0.browserFolderGrants = [.chrome: grant]; $0.bookmarkSources = [web.source] }
    #expect(restored.value.browserFolderGrants == nil)
}
