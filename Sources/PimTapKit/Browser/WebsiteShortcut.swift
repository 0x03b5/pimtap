import Foundation

struct WebsiteShortcut: Codable, Hashable, Sendable {
    static let token = "{{query}}"
    static let github = WebsiteShortcut(id: UUID(uuidString: "CF47ACF3-0954-49EB-BADE-2A000BB46095")!,
        name: "GitHub", alias: "gh", home: "https://github.com/",
        template: "https://github.com/search?q={{query}}&type=repositories")

    let id: UUID
    var name: String
    var alias: String
    var home: String
    var template: String

    var searchAction: Action { template == Self.github.template ? .searchRepositories : .searchWebsite }
    var normalizedAlias: String { Text.normalized(alias) }
    var resultID: String { "website/\(id)" }
    var homepage: WebAddress? { Self.address(home) }
    var hasSearch: Bool { sample != nil }
    var sample: WebAddress? { search("Swift UI") }

    private static func address(_ value: String) -> WebAddress? {
        guard !value.contains("{"), !value.contains("}"), !value.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
              let address = WebAddress(value), address.url.scheme?.lowercased() == "https",
              address.url.absoluteString.utf8.count <= 16384 else { return nil }
        return address
    }

    // Match a complete named value before substitution. Rebuilding with URLQueryItem
    // would change existing escapes and can make literal plus signs ambiguous.
    func search(_ input: String) -> WebAddress? {
        Self.search(input, template: template)
    }

    static func search(_ input: String, template: String) -> WebAddress? {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, input.utf8.count <= 16384, template.utf8.count <= 16384,
              !input.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }),
              let marker = template.range(of: Self.token),
              let question = template.firstIndex(of: "?"), question < marker.lowerBound,
              !template[..<marker.lowerBound].contains("#"),
              let parameter = template[template.index(after: question)..<marker.lowerBound].split(separator: "&", omittingEmptySubsequences: false).last,
              parameter.count > 1, parameter.firstIndex(of: "=") == parameter.index(before: parameter.endIndex),
              template[marker.upperBound...].first.map({ $0 == "&" || $0 == "#" }) ?? true,
              let encoded = term.addingPercentEncoding(withAllowedCharacters: Self.unreserved),
              let origin = Self.address(template.replacingCharacters(in: marker, with: "x")),
              let result = Self.address(template.replacingCharacters(in: marker, with: encoded)),
              origin.host == result.host, origin.url.port == result.url.port else { return nil }
        return result
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    enum Field { case name, alias, home, template }
    func problem(in preferences: Preferences, pluginTerms: Set<String>) -> (Field, String)? {
        if name.isEmpty || name.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }) {
            return (.name, L.text("website.invalidName"))
        }
        let key = normalizedAlias
        guard let first = key.first, first.isLetter || first.isNumber,
              key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return (.alias, L.text("website.invalidAlias"))
        }
        let query = Query(key)
        if query.entry != nil || !PowerCommand.matches(query).isEmpty || pluginTerms.contains(key) ||
            LanguageCommand.allCases.contains(where: { $0.terms.contains(key) }) {
            return (.alias, L.text("website.reserved"))
        }
        if preferences.aliases[key] != nil || preferences.websites.contains(where: { $0.id != id && $0.normalizedAlias == key }) {
            return (.alias, L.text("aliasEditor.thisAliasIsInUse"))
        }
        if homepage == nil { return (.home, L.text("website.invalidHome")) }
        if !template.isEmpty && !hasSearch { return (.template, L.text("website.invalidTemplate")) }
        return nil
    }

    func item(keyboardNavigation: Bool, aliasAvailable: Bool) -> Item? {
        guard let address = homepage else { return nil }
        let key = keyboardNavigation ? "⌃Tab" : "Tab"
        let detail = hasSearch ? L.text("website.hint", address.host, key) : address.host
        return Item(.website(self, address), title: name, subtitle: detail,
                    alternatives: aliasAvailable ? [alias] : [], keywords: [address.host])
    }
}

extension Preferences {
    // A missing key is the pre-shortcuts schema. An explicitly empty list stays empty.
    var websites: [WebsiteShortcut] {
        get { websiteShortcuts ?? [.github] }
        set { websiteShortcuts = newValue }
    }

    var claimedAliases: [String: String] {
        var result = aliases
        for site in websites where result[site.normalizedAlias] == nil { result[site.normalizedAlias] = site.resultID }
        return result
    }
}
