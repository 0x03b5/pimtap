import Foundation

struct SearchEngine: Equatable, Sendable {
    let id: String
    let name: String
    let template: String

    static let google = SearchEngine(id: "google", name: "Google", template: "https://www.google.com/search?q={{query}}")
    static let presets = [
        google,
        SearchEngine(id: "bing", name: "Bing", template: "https://www.bing.com/search?q={{query}}"),
        SearchEngine(id: "baidu", name: L.text("webSearch.baidu"), template: "https://www.baidu.com/s?wd={{query}}"),
        SearchEngine(id: "duckduckgo", name: "DuckDuckGo", template: "https://duckduckgo.com/?q={{query}}")
    ]
    static let disabledID = "off"

    static func custom(_ site: WebsiteShortcut) -> Self? {
        guard site.hasSearch else { return nil }
        return Self(id: site.resultID, name: site.name, template: site.template)
    }
}

extension Preferences {
    var searchEngine: SearchEngine? {
        // Only a missing preference means the default. Never redirect a removed
        // custom engine's queries to a different service.
        guard let id = searchEngineID else { return .google }
        if let preset = SearchEngine.presets.first(where: { $0.id == id }) { return preset }
        return websites.first { $0.resultID == id }.flatMap(SearchEngine.custom)
    }
}

struct WebSearch: Equatable, Sendable {
    let engine: SearchEngine
    let browserID: String?
    let address: WebAddress

    init?(_ query: Query, preferences: Preferences) {
        guard query.scope.category == .all, query.entry == nil, !query.isPath, !query.fullText, !query.folderOnly,
              let engine = preferences.searchEngine,
              let address = WebsiteShortcut.search(query.raw, template: engine.template) else { return nil }
        self.engine = engine
        browserID = preferences.webBrowserID
        self.address = address
    }
}
