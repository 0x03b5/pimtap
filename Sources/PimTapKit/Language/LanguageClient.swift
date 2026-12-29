import Foundation

final class LanguageTransport: NSObject, URLSessionTaskDelegate {
    static func session(_ config: URLSessionConfiguration, timeout: TimeInterval = 180) -> URLSession {
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = timeout
        return URLSession(configuration: config, delegate: LanguageTransport(), delegateQueue: nil)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LanguageRequest: Sendable {
    let request: URLRequest
    let api: ModelProfile.API?
    let review: String
    let stream: Bool

    init(profile: ModelProfile, key: String?, question: String, context: [DialogueTurn] = [], image: ChatImage? = nil) throws {
        try profile.validate(key: key)
        guard image == nil || profile.supportsImages else { throw LanguageIssue.imageUnsupported }
        guard let url = profile.endpoint, !question.cleaned.isEmpty || image != nil else { throw LanguageIssue.invalid }
        var messages = context.flatMap { [["role":"user", "content":$0.question], ["role":"assistant", "content":$0.answer]] }
        messages.append(["role":"user", "content":question])
        guard messages.reduce(0, { $0 + ($1["content"]?.unicodeScalars.count ?? 0) }) <= profile.budget else { throw LanguageIssue.tooLong }
        var payload: [String: Any] = ["model": profile.model, "stream":profile.streaming]
        let responses = profile.api == .responses
        var wire: [[String: Any]] = messages
        if let image {
            let url = "data:image/png;base64," + image.png.base64EncodedString()
            var parts: [[String: Any]] = []
            if !question.cleaned.isEmpty { parts.append(["type": responses ? "input_text" : "text", "text": question]) }
            if responses { parts.append(["type": "input_image", "image_url": url]) }
            else { parts.append(["type": "image_url", "image_url": ["url": url]]) }
            wire[wire.count - 1]["content"] = parts
        }
        payload[responses ? "input" : "messages"] = wire
        if responses { payload["store"] = false }
        var post = try Self.post(url, payload)
        if let key { post.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        request = post
        api = profile.api
        stream = profile.streaming
        review = profile.destination + (image.map { "\n" + $0.label } ?? "") + "\n\n" + messages.map { message in
            L.text(message["role"] == "user" ? "language.user" : "language.assistant") + "\n" + (message["content"] ?? "")
        }.joined(separator: "\n\n")
    }

    init(googleKey: String, original: String, source: String, target: String) throws {
        guard googleKey.isValidServiceKey else { throw LanguageIssue.credential }
        guard !original.cleaned.isEmpty, original.unicodeScalars.count <= 30000 else { throw LanguageIssue.tooLong }
        var post = try Self.post(URL(string: "https://translation.googleapis.com/language/translate/v2")!,
                                 ["q": original, "source": source, "target": target, "format": "text"])
        post.setValue(googleKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request = post
        api = nil
        stream = false
        review = "translation.googleapis.com · \(source) → \(target)\n\n" + original
    }

    private static func post(_ url: URL, _ payload: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    func run(configuration: URLSessionConfiguration = .ephemeral, update: @escaping @MainActor @Sendable (String) -> Void = { _ in }) async throws -> String {
        try Task.checkCancellation()
        let session = LanguageTransport.session(configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw LanguageIssue.connection }
        if [401,403].contains(http.statusCode) { throw LanguageIssue.credential }
        guard (200..<300).contains(http.statusCode) else { throw LanguageIssue.connection }
        let streaming = stream && http.mimeType != "application/json"
        var parser = LanguageStream(api: api)
        var data = Data(), count = 0
        var last = ContinuousClock.now - .seconds(1)
        for try await byte in bytes {
            count += 1
            guard count <= 4_000_000 else { throw LanguageIssue.tooLong }
            if streaming && byte == 10 {
                try Task.checkCancellation()
                try parser.consume(String(decoding: data, as: UTF8.self))
                data.removeAll(keepingCapacity: true)
                if parser.finished { break }
                if !parser.output.isEmpty, ContinuousClock.now - last > .milliseconds(50) {
                    await update(parser.output); last = .now
                }
            } else { data.append(byte) }
        }
        try Task.checkCancellation()
        if !streaming { return try parser.answer(data) }
        if !data.isEmpty { try parser.consume(String(decoding: data, as: UTF8.self)) }
        guard parser.finished, !parser.output.cleaned.isEmpty else { throw LanguageIssue.incomplete }
        return parser.output
    }
}

struct LanguageStream {
    typealias Object = [String: Any]
    let api: ModelProfile.API?
    private(set) var output = ""
    private(set) var finished = false
    private func responseText(_ object: Object) throws -> String {
        guard object["status"] as? String == "completed" else { throw LanguageIssue.incomplete }
        let items = object["output"] as? [Object] ?? []
        return items.filter { $0["role"] as? String == "assistant" }.flatMap { $0["content"] as? [Object] ?? [] }
            .compactMap { $0["type"] as? String == "output_text" ? $0["text"] as? String : nil }.joined()
    }
    func answer(_ data: Data) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: data) as? Object else { throw LanguageIssue.invalid }
        let result: String?
        switch api {
        case nil:
            let payload = object["data"] as? Object
            result = (payload?["translations"] as? [Object])?.first?["translatedText"] as? String
        case .completions:
            let choice = (object["choices"] as? [Object])?.first
            if let finish = choice?["finish_reason"] as? String, finish != "stop" { throw LanguageIssue.incomplete }
            let message = choice?["message"] as? Object
            guard message?["role"] as? String == "assistant" else { throw LanguageIssue.invalid }
            result = message?["content"] as? String
        case .responses: result = try responseText(object)
        }
        guard let result, !result.cleaned.isEmpty else { throw LanguageIssue.invalid }
        return result
    }
    mutating func consume(_ line: String) throws {
        guard !finished, line.hasPrefix("data:") else { return }
        let value = String(line.dropFirst(5)).cleaned
        if value == "[DONE]" {
            guard api == .completions else { throw LanguageIssue.incomplete }
            finished = true; return
        }
        guard let object = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? Object, object["error"] == nil else { throw LanguageIssue.invalid }
        if api == .responses {
            switch object["type"] as? String {
            case "response.output_text.delta": output += object["delta"] as? String ?? ""
            case "response.completed":
                let full = try responseText(object["response"] as? Object ?? [:])
                if !full.isEmpty { output = full }
                finished = true
            case "response.incomplete", "response.failed", "error": throw LanguageIssue.incomplete
            default: break
            }
        } else if let choice = (object["choices"] as? [Object])?.first {
            if let reason = choice["finish_reason"] as? String, reason != "stop" { throw LanguageIssue.incomplete }
            output += (choice["delta"] as? Object)?["content"] as? String ?? ""
        }
    }
}
