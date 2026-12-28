import Foundation
import Testing
@testable import PimTapKit

@Test func websiteEncodesJustOneValue() throws {
    let site = WebsiteShortcut.github
    let query = " 中文 C++ & #?%/ "
    let address = try #require(site.search(query))
    #expect(address.url.absoluteString == "https://github.com/search?q=%E4%B8%AD%E6%96%87%20C%2B%2B%20%26%20%23%3F%25%2F&type=repositories")
    #expect(site.search("%20")?.original.contains("q=%2520&") == true)
    #expect(site.search("A  b-._~")?.original.contains("q=A%20%20b-._~&") == true)
    for term in ["", "    ", "x\ny", "a\u{202e}", String(repeating: "中", count: 2000)] {
        #expect(site.search(term) == nil)
    }
    var custom = site
    custom.template = "https://search.example.org:8443/find?a=%2f&b=+&text={{query}}#results"
    #expect(custom.search("x&b=2")?.original == "https://search.example.org:8443/find?a=%2f&b=+&text=x%26b%3D2#results")
    for invalid in ["http://example.org/?q={{query}}", "https://{{query}}.example.org/", "https://example.org/{{query}}",
                    "https://example.org/?{{query}}=x", "https://example.org/?={{query}}", "https://example.org/?q=x#?q={{query}}",
                    "https://example.org/?q=x{{query}}", "https://example.org/?q={{query}}x", "https://example.org/?q={{query}}&q={{query}}",
                    "https://example.org/?q={{Query}}", "https://example.org/?q=%7B%7Bquery%7D%7D", "https://user@example.org/?q={{query}}"] {
        custom.template = invalid
        #expect(!custom.hasSearch, "Accepted invalid template \(invalid)")
    }
    for invalid in ["http://example.org/", "https://example.org/?q={{query}}", "https://u:p@example.org/", "file:///tmp", "https://example.org/%"] {
        custom.home = invalid
        #expect(custom.homepage == nil)
    }
}

@Test @MainActor func websiteAliasesAndLocalPersistence() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let bound = Item(try f.folder("owned"))
    #expect(store.update { prefs in
        prefs.searchHome = false
        prefs.fileRoots = [f.root]
        prefs.editBinding(for: bound) { $0.alias = "ＧＨ" }
    })
    let session = SearchSession(store: store)
    defer { session.close() }
    session.type("gh")
    #expect(session.results.selectedID == bound.id)
    #expect(!session.results.rows.contains { $0.item.kind == .website })
    session.type("GitHub")
    #expect(session.results.selectedID == WebsiteShortcut.github.resultID)
    var site = WebsiteShortcut(id: UUID(), name: "文档", alias: "wd", home: "https://docs.example.org/", template: "")
    for alias in ["gh", "GH", "prj", "clip", "wake", "CMD", "two words", ">", ""] {
        site.alias = alias
        #expect(site.problem(in: store.value, pluginTerms: ["cmd"])?.0 == .alias)
    }
    site.alias = "wd"
    #expect(site.problem(in: store.value, pluginTerms: []) == nil)
    #expect(store.update { $0.websites = [site]; $0.fileRoots = [] })
    #expect(PreferenceStore(directory: f.root).value.websites == [site])
    #expect(AliasEditor.problem("WD", for: bound, in: store.value) != nil)
    for term in ["wd", "文档", "wendang", "docs.example"] {
        session.type(term)
        let item = try #require(session.results.selected, "No result for \(term)")
        #expect(item.id == site.resultID && item.object.destination == nil)
        #expect(Action.available(for: item, in: .root, running: false, isPath: false, canSave: false) == [.openWebsite, .editWebsite])
    }
    #expect(store.update { $0.websites = [] })
    #expect(PreferenceStore(directory: f.root).value.websites.isEmpty)
}

@Test @MainActor func websiteIsolatedScopeAndReturn() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.searchHome = false; $0.directCalculation = true }
    let session = SearchSession(store: store)
    defer { session.close() }
    session.start()
    session.type("ＧＨ")
    let first = try #require(session.results.selected)
    #expect(first.object.webAddress?.original == WebsiteShortcut.github.home)
    let next = try #require(first.object.destination)
    var ranked = false
    session.ranking = { _ in ranked = true; return nil }
    session.enter(next)
    #expect(session.text.isEmpty && session.results.selected == nil)
    for term in ["https://example.org/?q=private", "~/private", "2+2", "> pwd", "clip", "prj", "kill Test", "tabs"] {
        session.type(term)
        session.updateTabs([], pending: true, refresh: true)
        #expect(session.query.isSensitive && !session.calculating && !session.inTerminal)
        #expect(session.address == nil && !session.pending && session.tabScope == nil)
        #expect(session.results.selected?.object.webAddress == WebsiteShortcut.github.search(term))
    }
    #expect(!ranked)
    #expect(session.back())
    #expect(session.text == "ＧＨ" && session.results.selectedID == first.id && session.results.action == 0)
    session.enter(next)
    session.type("private")
    store.update { $0.websites[0].template = "https://example.org/?q={{query}}" }
    session.refresh()
    #expect(session.results.rows.isEmpty && session.issue == L.text("website.changed"))
    #expect(session.text == "private" && session.scope == next)
    session.start()
    session.enter(.category(.files))
    session.type("gh")
    #expect(session.results.rows.isEmpty)
}

@Test @MainActor func webSearchUsesLocalEngineAndPreservesOrdinaryResults() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    store.update { $0.searchHome = false; $0.directCalculation = true }
    let session = SearchSession(store: store)
    defer { session.close() }
    session.start()
    session.type("tela studio")
    #expect(session.results.rows.isEmpty && session.results.selected == nil)
    #expect(session.webSearch?.address.original == "https://www.google.com/search?q=tela%20studio")
    session.type("gh")
    #expect(session.results.selectedID == WebsiteShortcut.github.resultID && session.webSearch != nil)
    for input in ["", "  ", "https://example.org/", "https://user@example.org/", "file:///tmp",
                  "~/private", ",folder", "'contents", "> pwd", "kill Test", "calc", "2+2", "clip", "tabs", "wake"] {
        session.type(input)
        #expect(session.webSearch == nil, "Unexpected web action for \(input)")
    }
    for scope in [Scope.category(.files), .category(.bookmarks), .browser(.safari), .website(.github)] {
        session.enter(scope)
        session.type("private")
        #expect(session.webSearch == nil)
        _ = session.back()
    }
    session.enter(.category(.all))
    session.type("C++ & 中文")
    for (id, prefix) in [("google", "https://www.google.com/search?q="), ("baidu", "https://www.baidu.com/s?wd="),
                         ("bing", "https://www.bing.com/search?q="), ("duckduckgo", "https://duckduckgo.com/?q=")] {
        #expect(store.update { $0.searchEngineID = id; $0.webBrowserID = Browser.safari.bundleID })
        session.refresh()
        #expect(session.webSearch?.address.original == prefix + "C%2B%2B%20%26%20%E4%B8%AD%E6%96%87")
        #expect(session.webSearch?.browserID == Browser.safari.bundleID)
        #expect(PreferenceStore(directory: fixture.root).value.searchEngine?.id == id)
    }
    store.update { $0.searchEngineID = WebsiteShortcut.github.resultID }
    session.refresh()
    #expect(session.webSearch?.address == WebsiteShortcut.github.search(session.text))
    store.update { $0.websites = [] }
    session.refresh()
    #expect(session.webSearch == nil)
    store.update { $0.searchEngineID = SearchEngine.disabledID }
    session.type("tela studio")
    #expect(session.webSearch == nil && PreferenceStore(directory: fixture.root).value.searchEngine == nil)
}
