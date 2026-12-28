import Foundation

struct WebSource: Codable, Sendable, Equatable {
    let title: String
    let address: String
}

struct WebResult: Sendable, Equatable {
    let source: WebSource
    let snippet: String

    static func prompt(_ results: [Self], question: String) -> String {
        let references = results.enumerated().map { index, hit in
            "[\(index + 1)] "+hit.source.title+"\n"+hit.source.address+"\n"+hit.snippet
        }.joined(separator: "\n\n")
        return L.text("language.web.prompt", question, references)
    }
}

struct WebSearchConfig: Codable, Sendable, Equatable {
    enum Provider: String, Codable, Sendable { case off, brave, tavily, searxng }
    var provider = Provider.off
    var searxURL = ""
    var braveCredential: UUID?
    var tavilyCredential: UUID?
    var braveAccount: String? { braveCredential.map { "brave-" + $0.uuidString } }
    var tavilyAccount: String? { tavilyCredential.map { "tavily-" + $0.uuidString } }
    var account: String? {
        switch provider {
        case .brave: braveAccount
        case .tavily: tavilyAccount
        case .off, .searxng: nil
        }
    }
    var endpoint: URL? {
        switch provider {
        case .off: return nil
        case .tavily: return URL(string: "https://api.tavily.com/search")
        case .brave: return URL(string: "https://api.search.brave.com/res/v1/web/search")
        case .searxng:
            guard !searxURL.contains("%"), !searxURL.contains("\\"), !searxURL.contains("@"),
                  let url = URL(string: searxURL, encodingInvalidCharacters: false), let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
                  url.port.map({ (1...65535).contains($0) }) ?? true,
                  url.scheme == "https" || (url.scheme == "http" && ModelProfile.loopback(host)) else { return nil }
            return url.lastPathComponent == "search" ? url : url.appendingPathComponent("search")
        }
    }

    func request(query: String, key: String?) throws -> URLRequest {
        guard let endpoint, var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { throw LanguageIssue.searchAddress }
        guard !query.cleaned.isEmpty, query.utf8.count <= 2000 else { throw LanguageIssue.tooLong }
        if provider == .tavily {
            guard let key, key.isValidServiceKey else { throw LanguageIssue.credential }
            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "max_results": 5, "search_depth": "basic",
                                                                            "include_answer": false, "include_raw_content": false])
            return request
        }
        var items = [URLQueryItem(name: "q", value: query)]
        if provider == .searxng { items.append(URLQueryItem(name: "format", value: "json")) }
        else { items.append(URLQueryItem(name: "count", value: "5")) }
        components.queryItems = items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw LanguageIssue.searchAddress }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if provider == .brave {
            guard let key, key.isValidServiceKey else { throw LanguageIssue.credential }
            request.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        }
        return request
    }

    func search(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> [WebResult] {
        let session = LanguageTransport.session(configuration, timeout: 30)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw LanguageIssue.connection }
        if [401, 403].contains(http.statusCode), provider == .brave || provider == .tavily { throw LanguageIssue.credential }
        guard http.statusCode == 200 else { throw LanguageIssue.connection }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_000_000 else { throw LanguageIssue.tooLong }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try parse(data)
    }

    func parse(_ data: Data) throws -> [WebResult] {
        typealias Object = [String: Any]
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else { throw LanguageIssue.searchFormat }
        let payload = provider == .brave ? root["web"] as? Object : root
        guard let rows = payload?["results"] as? [Object] else { throw LanguageIssue.searchFormat }
        var hits: [WebResult] = []
        for row in rows {
            guard let address = row["url"] as? String, address.utf8.count <= 768,
                  let url = URL(string: address, encodingInvalidCharacters: false), ["https", "http"].contains(url.scheme),
                  url.host?.isEmpty == false, url.user == nil, url.password == nil,
                  !hits.contains(where: { $0.source.address == address }),
                  let title = row["title"] as? String, !title.cleaned.isEmpty else { continue }
            let snippet = (row[provider == .brave ? "description" : "content"] as? String) ?? ""
            let source = WebSource(title: Self.plain(title, limit: 150), address: address)
            hits.append(WebResult(source: source, snippet: Self.plain(snippet, limit: 600)))
            if hits.count == 5 { break }
        }
        guard !hits.isEmpty else { throw LanguageIssue.searchEmpty }
        return hits
    }

    private static func plain(_ text: String, limit: Int) -> String {
        String(text.unicodeScalars.prefix(limit)).replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

extension LanguageSession {
    var webEnabled: Bool { (config.webSearch?.provider ?? .off) != .off }
    func searchWeb() {
        guard page == .chat, review == nil, !closed, !generating, !searching else { return }
        guard let web = config.webSearch, webEnabled else { settings(.search); return }
        guard let profile = activeProfile else { note = L.text("language.error.noService"); return }
        let query = question.cleaned, submitted = outgoing, id = chat.id
        guard !query.isEmpty else { return }
        do {
            let key = try LanguageVault.current.key(web.account)
            let request = try web.request(query: query, key: key)
            guard !closed, let endpoint = web.endpoint else { return }
            let body = L.text("language.web.reviewBody", endpoint.absoluteString, query)
            review = Review(title: L.text("language.web.review"), body: body, action: L.text("language.web.search")) { [weak self] in
                guard let self, page == .chat, !closed, !searching, !generating,
                      chat.id == id, activeProfile == profile, config.webSearch == web, submitted == outgoing, question.cleaned == query else { return }
                searching = true
                note = L.text("language.web.searching")
                let configuration = transport()
                searchTask = Task { [weak self] in
                    do {
                        let results = try await web.search(request, configuration: configuration)
                        guard let self, !Task.isCancelled else { return }
                        searching = false; searchTask = nil; note = ""
                        guard page == .chat, !closed, review == nil, id == chat.id, profile == activeProfile,
                              web == config.webSearch, submitted == outgoing, question.cleaned == query else { return }
                        send(results: results)
                    } catch {
                        guard let self, !Task.isCancelled else { return }
                        searching = false; searchTask = nil; note = LanguageIssue.describe(error)
                    }
                }
            }
        } catch { note = LanguageIssue.describe(error) }
    }
    func stopSearch() {
        guard searching else { return }
        searchTask?.cancel(); searchTask = nil; searching = false; note = L.text("language.stopped")
    }
}
