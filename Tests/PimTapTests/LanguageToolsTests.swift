import AppKit
import Testing
import CryptoKit
@testable import PimTapKit

@MainActor private final class SpeechRecorder: TranslationSpeaking {
    var requests: [String] = []
    var available = true
    private var finish: (() -> Void)?
    func speak(_ text: String, language: String, completion: @escaping () -> Void) -> Bool {
        stop()
        guard available else { return false }
        requests.append(language + ":" + text)
        finish = completion
        return true
    }
    func stop() { finish?(); finish = nil }
}

@MainActor @Test func pronunciationUsesEachRowsTextAndLanguage() throws {
    let f = try Fixture(); defer { f.remove() }
    let session = LanguageSession(store: PreferenceStore(directory: f.root), command: .translate)
    let audio = SpeechRecorder()
    session.speaker = audio
    session.original = "Hi"; session.refreshTranslation()
    let inputID = session.input?.id
    session.config.googleCredential = UUID(); session.config.googleEnabled = true
    session.results = [.apple: "嗨", .google: "你好"]
    #expect(audio.requests.isEmpty)
    session.toggleSpeech(.original)
    session.toggleSpeech(.result(.apple))
    session.toggleSpeech(.result(.google))
    #expect(audio.requests == ["en:Hi", "zh-Hans:嗨", "zh-Hans:你好"])
    #expect(session.speaking == .result(.google))
    session.toggleSpeech(.result(.google))
    #expect(session.speaking == nil && audio.requests.count == 3)
    #expect(session.input?.id == inputID && session.jobs.isEmpty && !session.sent)
    session.config.googleEnabled = false
    session.original = "您好"; session.refreshTranslation()
    session.results[.apple] = "Hello"
    session.toggleSpeech(.result(.apple))
    #expect(audio.requests.last == "en:Hello")
    session.original = "Salut"; session.from = "fr"; session.refreshTranslation()
    #expect(session.speaking == nil)
    session.toggleSpeech(.original)
    #expect(audio.requests.last == "fr:Salut")
    session.page = .settings
    #expect(session.speaking == nil)
    #expect(TranslationSpeech.locale(for: "en") == "en-US")
    #expect(TranslationSpeech.locale(for: "zh-Hans") == "zh-CN")
    #expect(TranslationSpeech.locale(for: "zh-Hant") == "zh-TW")
    #expect(TranslationSpeech.locale(for: "ja") == "ja")
}

@MainActor @Test func pronunciationHandlesUnavailableTextAndSharedPlayback() throws {
    let f = try Fixture(); defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let first = LanguageSession(store: store, command: .translate)
    let second = LanguageSession(store: store, command: .translate)
    let audio = SpeechRecorder()
    first.speaker = audio; second.speaker = audio
    first.toggleSpeech(.original)
    first.toggleSpeech(.result(.apple))
    first.original = "Hello"; first.isComposing = { true }
    first.toggleSpeech(.original)
    #expect(audio.requests.isEmpty)
    first.isComposing = { false }; first.config.appleEnabled = false
    first.refreshTranslation()
    first.toggleSpeech(.original)
    #expect(first.input == nil && audio.requests == ["en:Hello"])
    second.original = "你好"; second.toggleSpeech(.original)
    #expect(first.speaking == nil && second.speaking == .original)
    first.stopAll()
    #expect(second.speaking == .original)
    audio.stop()
    #expect(second.speaking == nil)
    audio.available = false; second.toggleSpeech(.original)
    #expect(second.note == L.text("language.voiceUnavailable", TranslationInput.name("zh-Hans")))
    #expect(second.speaking == nil)
    audio.available = true; second.toggleSpeech(.original); second.stopAll()
    #expect(second.speaking == nil)
}

@MainActor @Test func languageRoutesAndFeatureSwitches() throws {
    let f = try Fixture(); defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let search = SearchSession(store: store)
    #expect(store.utilityCommands(Query("chat")).isEmpty)
    let profile = ModelProfile(name: "Local", model: "fixture")
    store.update { $0.searchHome = false; $0.languageServices = LanguageServices(profiles: [profile], chatID: profile.id) }
    for command in LanguageCommand.allCases {
        for term in command.terms {
            search.type(term)
            #expect(search.results.selected?.object == .utility(.language(command)))
            #expect(store.utilityCommands(Query(term, scope: .category(.files))).isEmpty)
            #expect(store.utilityCommands(Query(term + " notes")).isEmpty)
        }
        #expect(!command.title.hasPrefix("language."))
        #expect(!command.detail.hasPrefix("language."))
    }
    store.update { $0.setEnabled(false, for: .recognition) }
    for term in ["ocr", "jtocr", "jtfy"] { #expect(store.utilityCommands(Query(term)).isEmpty) }
    #expect(store.utilityCommands(Query("seltr")) == [.language(.selection)])
    store.update { $0.setEnabled(false, for: .conversation); $0.setEnabled(false, for: .translation) }
    #expect(store.utilityCommands(Query("ask")).isEmpty && store.utilityCommands(Query("fy")).isEmpty)
    #expect(store.utilityCommands(Query("shot")) == [.capture])
}

@Test func modelEndpointsAndSecrets() throws {
    var profile = ModelProfile(name: "Local", model: "qwen4")
    for base in ["http://127.0.0.1:8000/v1", "http://[::1]:8080/v1/"] {
        profile.base = base
        let request = try LanguageRequest(profile: profile, key: nil, question: "sample")
        #expect(request.request.url?.path == "/v1/chat/completions")
        #expect(request.request.value(forHTTPHeaderField: "Authorization") == nil)
    }
    for base in ["http://example.org", "http://127.0.0.1.example.org", "https://user:pass@example.org", "http://localhost:1234", "https://example.org/?token=test", "https://example.org/v1/responses", "https://example.org/#key", "https://example.org/v1/chat/completions"] {
        profile.base = base
        #expect(profile.endpoint == nil)
    }
    profile.base = "https://example.org/v1"
    #expect(throws: LanguageIssue.credential) { try profile.validate(key: nil) }
    #expect(throws: LanguageIssue.credential) { try profile.validate(key: "a\r\nb") }
    profile.credential = UUID()
    let original = profile.keyAccount
    profile.base = "https://example.net/v1"
    #expect(profile.keyAccount != original)
    let request = try LanguageRequest(profile: profile, key: "fixture-only", question: "hello")
    #expect(!request.review.contains("fixture-only"))
    #expect(request.request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only")
    let google = try LanguageRequest(googleKey: "fixture-only", original: "hello", source: "en", target: "zh-CN")
    #expect(google.request.url?.query == nil && !google.review.contains("fixture-only"))
    #expect(try LanguageStream(api: nil).answer(Data(#"{"data":{"translations":[{"translatedText":"你好"}]}}"#.utf8)) == "你好")
}

@Test func boundedContextIsIsolatedAndReviewed() throws {
    let profile = ModelProfile(name: "Local", model: "qwen4")
    var chat = Dialogue(target: profile.identity)
    chat.turns = (0..<10).map { DialogueTurn(question: "Question \($0)", answer: "Answer \($0)") }
    let turns = try chat.context(for: profile, question: "next", include: true)
    #expect(turns == Array(chat.turns.suffix(8)))
    #expect(try chat.context(for: profile, question: "next", include: false).isEmpty)
    var other = profile
    other.model = "other"
    #expect(throws: LanguageIssue.noService) { try chat.context(for: other, question: "next", include: true) }
    for api in ModelProfile.API.allCases {
        var target = profile; target.api = api
        let request = try LanguageRequest(profile: target, key: nil, question: "next", context: turns)
        let data = try #require(request.request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let messages = try #require(body[api == .responses ? "input" : "messages"] as? [[String: String]])
        #expect(messages.count == 17 && messages.first?["content"] == "Question 2" && messages.last?["content"] == "next")
        #expect(messages.allSatisfy { request.review.contains($0["content"]!) })
        #expect(body["previous_response_id"] == nil)
        if api == .responses { #expect(body["store"] as? Bool == false) }
    }
    #expect(throws: LanguageIssue.tooLong) { try chat.context(for: profile, question: String(repeating:"字", count: 24001), include: true) }
}

@Test func historyMaintenanceDefersWhenTheKeyIsUnavailable() async throws {
    let f = try Fixture(); defer { f.remove() }
    let url = f.root.appendingPathComponent("maintenance.sealed")
    let vault = LanguageVault(service: "org.pimtap.tests." + UUID().uuidString)
    let unavailable = DialogueArchive(url: url, vault: vault)
    #expect(await unavailable.forMaintenance() == nil)
    let archive = DialogueArchive(url: url, vault: vault, suppliedKey: SymmetricKey(size: .bits256))
    let recent = Dialogue(target: "new"), old = Dialogue(target: "old", updated: Date().addingTimeInterval(-864000))
    try archive.save([recent, old])
    let before = try Data(contentsOf: url)
    #expect(await unavailable.forMaintenance() == nil)
    #expect(try Data(contentsOf: url) == before)
    let cleanup = await archive.forMaintenance()
    #expect(try cleanup?.load(days: 7) == [recent])
    #expect(try archive.load(days: 30) == [recent])
}

@Test func localConversationArchiveExpiresAndCannotLeakIntoSettings() throws {
    let f = try Fixture(); defer { f.remove() }
    let profile = ModelProfile(name: "Local", model: "qwen4")
    let exchange = DialogueTurn(question: "Do not export this example", answer: "private answer")
    let record = Dialogue(target: profile.identity, turns: [exchange])
    let url = f.root.appendingPathComponent("fixture.sealed")
    let archive = DialogueArchive(url: url, suppliedKey: SymmetricKey(size: .bits256))
    try archive.save([record])
    #expect(try !String(decoding: Data(contentsOf: url), as: UTF8.self).contains(exchange.question))
    #expect(try archive.load(days: 7) == [record])
    #expect(throws: (any Error).self) { try DialogueArchive(url: url, suppliedKey: SymmetricKey(size: .bits256)).load(days: 7) }
    #expect(try archive.load(days: 7, now: record.updated.addingTimeInterval(604800)).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    var prefs = Preferences()
    prefs.languageServices = LanguageServices(profiles: [profile], chatID: profile.id, instruction: "private instruction")
    let export = SharedPreferences.Export(prefs, applications: [], includeConfiguration: true)
    let text = String(decoding: try export.file(including: []).encoded(), as: UTF8.self)
    #expect(!text.contains("private instruction") && !text.contains("qwen4"))
}

private final class FixtureTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let streaming = url.path.hasPrefix("/stream/")
        let responses = url.path.hasSuffix("responses")
        let type = streaming ? "text/event-stream" : "application/json"
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        let event: String
        if url.host == "translation.googleapis.com" {
            event = #"{"data":{"translations":[{"translatedText":"Google fixture"}]}}"#
        } else if url.path == "/search" {
            event = #"{"results":[{"title":"Example page","url":"https://example.org/test","content":"A search snippet"}]}"#
        } else if streaming && responses {
            event = #"data: {"type":"response.output_text.delta","delta":"你好"}"# + "\n\n" + #"data: {"type":"response.completed","response":{"status":"completed"}}"# + "\n\n"
        } else if streaming {
            event = #"data: {"choices":[{"delta":{"content":"你好"}}]}"# + "\r\n\r\ndata: [DONE]\r\n\r\n"
        } else if responses {
            event = #"{"status":"completed","output":[{"role":"assistant","content":[{"type":"output_text","text":"你好"}]}]}"#
        } else {
            event = #"{"choices":[{"message":{"role":"assistant","content":"你好"}}]}"#
        }
        for chunk in [event.utf8.prefix(7), event.utf8.dropFirst(7)] { client?.urlProtocol(self, didLoad: Data(chunk)) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func bothAPIsReturnPlainAndStreamedReplies() async throws {
    for api in ModelProfile.API.allCases {
        for streaming in [true, false] {
            let profile = ModelProfile(name: "local", api: api, base: streaming ? "http://127.0.0.1/stream" : "http://127.0.0.1/v1", model: "fixture", streaming: streaming)
            let request = try LanguageRequest(profile: profile, key: nil, question: "hello")
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [FixtureTransport.self]
            let result = try await request.run(configuration: configuration)
            #expect(result == "你好")
        }
    }
    var parser = LanguageStream(api: .responses)
    try parser.consume(#"data: {"type":"response.output_text.delta","delta":"partial"}"#)
    #expect(!parser.finished)
    #expect(throws: LanguageIssue.incomplete) { try parser.consume(#"data: {"type":"response.incomplete"}"#) }
    #expect(!parser.finished)
}

@MainActor @Test func conversationsResumeWithoutCrossingBoundaries() async throws {
    let fixture = try Fixture(); defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let archive = DialogueArchive(url: fixture.root.appendingPathComponent("test.sealed"), suppliedKey: SymmetricKey(size: .bits256))
    func open() -> LanguageSession {
        LanguageSession(store: store, command: .chat, archive: archive) {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [FixtureTransport.self]
            return configuration
        }
    }
    func finish(_ session: LanguageSession) async throws {
        let review = session.review
        session.review = nil
        review?.accept()
        let task = try #require(session.chatTask)
        await task.value
        #expect(!session.generating && !session.failed)
    }
    for api in ModelProfile.API.allCases {
        let profile = ModelProfile(name: "Test", api: api, base: "http://127.0.0.1/stream", model: "fixture")
        let services = LanguageServices(profiles: [profile], chatID: profile.id, translatorID: profile.id, retention: 7)
        #expect(store.update { $0.languageServices = services })
        let first = open()
        #expect(first.chat.turns.isEmpty)
        for number in 1...3 {
            first.question = "round \(number)"
            first.send()
            #expect(first.review == nil && first.generating)
            try await finish(first)
            #expect(first.chat.turns.count == number)
        }
        let restored = open()
        #expect(restored.chat == first.chat)
        restored.question = "follow-up"
        restored.send()
        #expect(restored.review == nil && restored.generating && restored.context.count == 3)
        try await finish(restored)
        restored.question = "cancelled"
        restored.send()
        restored.stopChat()
        #expect(restored.chat.turns.count == 4 && restored.failed && restored.pending == "cancelled")
        restored.resetChat()
        #expect(restored.context.isEmpty && restored.quote.isEmpty)
        restored.ask("checked line")
        restored.question = "translate"
        restored.send()
        #expect(restored.review?.body.contains("round 1") == false)
        restored.stopAll()
        #expect(restored.review == nil && !restored.generating)
        var older = first.chat
        older.updated = Date().addingTimeInterval(-86400)
        try archive.save([older])
        let nextDay = open()
        #expect(nextDay.history.first == older && nextDay.context.isEmpty)
        nextDay.openChat(older)
        #expect(nextDay.chat.turns.count == 3 && nextDay.context.isEmpty)
        nextDay.newChat(profile: profile.id, temporary: true)
        nextDay.question = "do not save"
        nextDay.send()
        try await finish(nextDay)
        #expect(try archive.load(days: 7) == [older])
        nextDay.remove(nil)
        nextDay.review?.accept()
        #expect(try archive.load(days: 7).isEmpty)
    }
}

@MainActor @Test func idleConversationsSplitOnlyWhenSending() async throws {
    let fixture = try Fixture(); defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let archive = DialogueArchive(url: fixture.root.appendingPathComponent("idle.sealed"), suppliedKey: SymmetricKey(size: .bits256))
    let profile = ModelProfile(name: "Test", base: "http://127.0.0.1/stream", model: "fixture")
    #expect(store.update { $0.languageServices = LanguageServices(profiles: [profile], chatID: profile.id, retention: 7) })
    let old = Dialogue(target: profile.identity, turns: [DialogueTurn(question: "old question", answer: "old answer")])
    try archive.save([old])
    var clock = old.updated.addingTimeInterval(1800)
    func open() -> LanguageSession {
        LanguageSession(store: store, command: .chat, archive: archive, transport: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [FixtureTransport.self]
            return configuration
        }, now: { clock })
    }
    let session = open()
    #expect(session.chat == old && session.context == old.turns)
    session.question = "new question"
    let hits = [WebResult(source: WebSource(title: "Example", address: "https://example.com"), snippet: "fixture")]
    session.send(results: hits)
    let before = try #require(session.review)
    #expect(before.body.contains("old answer"))
    clock.addTimeInterval(0.1)
    let reopened = open()
    #expect(reopened.chat.id != old.id && reopened.history == [old])
    #expect(session.context.isEmpty)
    session.review = nil
    before.accept()
    #expect(session.chatTask == nil && session.review?.body.contains("old answer") == false)
    session.review = nil
    #expect(session.chat == old && session.question == "new question")
    session.send()
    #expect(session.review == nil && session.generating && session.context.isEmpty)
    let task = try #require(session.chatTask)
    await task.value
    #expect(session.chat.id != old.id && session.chat.turns.map(\.question) == ["new question"])
    #expect(session.chat.updated == clock && open().chat == session.chat)
    #expect(try archive.load(days: 7, now: clock) == [session.chat, old])
    clock.addTimeInterval(1799)
    session.question = "follow up"
    session.send()
    let followUp = try #require(session.chatTask)
    await followUp.value
    clock.addTimeInterval(2)
    #expect(!session.needsNewChat && session.context.count == 2)
    #expect(open().history.count == 2)
}

@MainActor @Test func translationEditsWaitForExplicitSubmission() throws {
    let f = try Fixture(); defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let session = LanguageSession(store: store, command: .translate)
    session.editOriginal("  \n")
    session.submitTranslation()
    #expect(session.input == nil && session.note.isEmpty)
    session.editOriginal("Hello")
    session.isComposing = { true }
    session.submitTranslation()
    #expect(session.input == nil)
    session.isComposing = { false }
    session.settings(.translation)
    store.update { $0.languageServices = LanguageServices(googleCredential: UUID(), googleEnabled: true) }
    session.returnFromSettings()
    #expect(session.input == nil && session.jobs.isEmpty && !session.sent)
    session.submitTranslation()
    let old = try #require(session.jobs[.google])
    let id = try #require(session.input?.id)
    session.submitTranslation()
    #expect(session.input?.id == id && !old.isCancelled)
    session.results[.apple] = "你好"
    session.editOriginal("Hello again")
    #expect(old.isCancelled && session.results.isEmpty && session.jobs.isEmpty && session.input == nil)
}

@MainActor @Test func translationRunsAllEnabledSourcesAndRejectsStaleRequests() async throws {
    let f = try Fixture(); defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let profile = ModelProfile(name: "Test", base: "http://127.0.0.1/stream", model: "fixture")
    store.update { $0.languageServices = LanguageServices(profiles: [profile], translatorID: profile.id, googleCredential: UUID(), googleEnabled: true) }
    let session = LanguageSession(store: store, command: .translate) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureTransport.self]
        return configuration
    }
    session.from = "en"; session.to = "zh-Hans"
    session.translationKey = { $0 == nil ? nil : "fixture-key" }
    session.original = "original"; session.refreshTranslation()
    let stale = try #require(session.jobs[.model])
    session.original = "corrected"; session.refreshTranslation()
    #expect(stale.isCancelled && !session.sent && session.review == nil)
    #expect(Set(session.jobs.keys) == [.google, .model] && session.sources == [.apple, .google, .model])
    for task in session.jobs.values { await task.value }
    #expect(session.selected == .apple && session.results[.model] == "你好" && session.results[.google] == "Google fixture")
    let requestID = session.input?.id
    session.selected = .model
    session.settings(.translation); session.returnFromSettings()
    #expect(session.input?.id == requestID && session.jobs.isEmpty && session.selected == .model)
    session.config.appleEnabled = false; session.config.modelEnabled = false
    session.original = "changed"; session.refreshTranslation()
    #expect(session.sources == [.google] && session.results.isEmpty && Set(session.jobs.keys) == [.google])
    session.invalidate()
    session.config.googleEnabled = false; session.refreshTranslation()
    #expect(session.input == nil && session.jobs.isEmpty && !session.note.isEmpty)
}

@MainActor @Test func languageMenuDispatchesWithoutShortcutAndHonorsSwitches() throws {
    _ = NSApplication.shared
    var opened: [LanguageCommand] = []
    func menu(_ prefs: Preferences) -> NSMenu {
        PimTapDelegate.buildStatusMenu(title: "Test", launcherHint: "", missingShortcut: false, preferences: prefs,
            clipHint: "", clipState: "", utilities: PowerController(), updateTitle: "Update",
            languageHint: { $0 == .chat ? "⌃⌥I" : nil }, language: { opened.append($0) })
    }
    var prefs = Preferences()
    let profile = ModelProfile(name: "Local", model: "fixture")
    prefs.languageServices = LanguageServices(profiles: [profile], chatID: profile.id)
    let initial = menu(prefs)
    for command in LanguageCommand.allCases {
        let item = try #require(initial.item(withTitle: command.actionTitle))
        #expect(item.badge?.stringValue == (command == .chat ? "⌃⌥I" : command.keyword))
        #expect(item.keyEquivalent.isEmpty)
        initial.performActionForItem(at: initial.index(of: item))
    }
    #expect(opened == LanguageCommand.allCases)
    prefs.setEnabled(false, for: .capture)
    prefs.setEnabled(false, for: .conversation)
    let reduced = menu(prefs)
    #expect(LanguageCommand.allCases.filter { reduced.item(withTitle: $0.actionTitle) != nil } == [.translate, .selection])
    prefs.setEnabled(false, for: .translation)
    prefs.setEnabled(false, for: .recognition)
    let empty = menu(prefs)
    #expect(!zip(empty.items, empty.items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem })
}

@Test func tavilySearchUsesIsolatedKeyAndOnlyTheQuery() throws {
    let id = UUID()
    var service = WebSearchConfig(provider: .tavily, braveCredential: id, tavilyCredential: id)
    #expect(service.account == service.tavilyAccount && service.account != service.braveAccount)
    #expect(throws: LanguageIssue.credential) { try service.request(query: "Hi", key: nil) }
    let req = try service.request(query: "C++ 与 Swift", key: "fixture-key")
    #expect(req.url?.absoluteString == "https://api.tavily.com/search" && req.httpMethod == "POST")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
    #expect(req.value(forHTTPHeaderField: "X-Subscription-Token") == nil)
    let data = try #require(req.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(!String(decoding: data, as: UTF8.self).contains("fixture-key"))
    #expect(body["query"] as? String == "C++ 与 Swift" && body["max_results"] as? Int == 5)
    let json = Data(#"{"results":[{"title":"Test","url":"https://example.org/item","content":"a useful summary"}]}"#.utf8)
    #expect(try service.parse(json).first?.snippet == "a useful summary")
    #expect(try JSONDecoder().decode(WebSearchConfig.self, from: JSONEncoder().encode(service)) == service)
    service.provider = .brave
    #expect(service.account == service.braveAccount)
    service.provider = .searxng
    #expect(service.account == nil)
    let previous = try JSONDecoder().decode(WebSearchConfig.self, from: Data(#"{"provider":"brave","searxURL":""}"#.utf8))
    #expect(previous.tavilyCredential == nil)
}

@MainActor @Test func shortTranslationInputChoosesChineseAndEnglish() throws {
    let f = try Fixture(); defer { f.remove() }
    let session = LanguageSession(store: PreferenceStore(directory: f.root), command: .translate)
    for text in ["Hi", "HI!", "OK", "A", "Hello World 123", "SwiftUI", "MacBook Pro", "C++", "if (session.isExpired()) { refreshAccessToken(); }"] {
        session.original = text; session.refreshTranslation()
        #expect(session.input?.source == "en" && session.input?.target == "zh-Hans")
    }
    for text in ["中", "嗨！", "你好", "中文 123", "请打开 SwiftUI"] {
        session.original = text; session.refreshTranslation()
        #expect(session.input?.source == "zh-Hans" && session.input?.target == "en")
    }
    #expect(TranslationInput.detect("繁體中文翻譯") == "zh-Hant")
    #expect(TranslationInput.detect("123 !") == "")
    #expect(TranslationInput.detect("こんにちは世界") == "ja")
    session.from = "fr"; session.original = "Salut"; session.refreshTranslation()
    #expect(session.input?.source == "fr")
    let profile = ModelProfile(name: "Local", model: "qwen4")
    session.config = LanguageServices(profiles: [profile], translatorID: profile.id)
    #expect(session.sourceLabel(.model) == "Local · qwen4")
}

@Test func chatSearchSeparatesCredentialsAndBoundsWebResults() throws {
    let brave = WebSearchConfig(provider: .brave, braveCredential: UUID())
    #expect(throws: LanguageIssue.credential) { try brave.request(query: "query", key: nil) }
    let request = try brave.request(query: "C++ & 语言", key: "fixture-key")
    #expect(request.url?.host == "api.search.brave.com")
    #expect(request.value(forHTTPHeaderField: "X-Subscription-Token") == "fixture-key")
    #expect(request.url?.absoluteString.contains("fixture-key") == false)
    #expect(request.url?.absoluteString.contains("C%2B%2B") == true)
    let rows = (0..<9).map { ["title": "Test", "url": "https://example.org/" + String($0), "description": "<b>Title</b>"] }
    let payload = try JSONSerialization.data(withJSONObject: ["web":["results":rows]])
    let results = try brave.parse(payload)
    #expect(results.count == 5 && results.first?.snippet == "Title")
    var custom = WebSearchConfig(provider: .searxng, searxURL: "http://127.0.0.1:8888/search")
    let local = try custom.request(query: "test", key: "never-use")
    #expect(local.url?.path == "/search" && local.url?.query?.contains("format=json") == true)
    #expect(local.value(forHTTPHeaderField: "X-Subscription-Token") == nil)
    for url in ["http://example.com", "https://test@example.org/", "https://example.org/search?x=y", "https://example.org#url", "file:///tmp/a"] {
        custom.searxURL = url
        #expect(custom.endpoint == nil)
    }
    #expect(throws: LanguageIssue.searchFormat) { try custom.parse(Data("<html>".utf8)) }
    let unsafe = Data(#"{"results":[{"title":"ignored","url":"file:///tmp/x"}]}"#.utf8)
    #expect(throws: LanguageIssue.searchEmpty) { try custom.parse(unsafe) }
}

@MainActor @Test func chatSearchRequiresSeparateReviewAndKeepsSourcesOutOfContext() async throws {
    let fixture = try Fixture(); defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let profile = ModelProfile(name: "Test", base: "http://127.0.0.1/stream", model: "fixture", multimodal: true)
    let web = WebSearchConfig(provider: .searxng, searxURL: "http://127.0.0.1:8080")
    #expect(store.update { $0.languageServices = LanguageServices(profiles: [profile], chatID: profile.id, webSearch: web) })
    let session = LanguageSession(store: store, command: .chat) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureTransport.self]
        return config
    }
    session.chat.turns = [DialogueTurn(question: "previous", answer: "history-only")]
    session.question = "current question"
    session.quote = "private quote"
    session.attach(try chatFixtureImage().png)
    session.searchWeb()
    let first = try #require(session.review)
    #expect(first.attachment == nil && !first.body.contains("base64"))
    #expect(first.body.contains("current question") && !first.body.contains("private quote") && !first.body.contains("history-only"))
    #expect(session.searchTask == nil && session.chatTask == nil)
    session.review = nil
    first.accept()
    let search = try #require(session.searchTask)
    await search.value
    let second = try #require(session.review)
    #expect(second.attachment != nil && second.attachment?.id == session.attachment?.id)
    #expect(second.body.contains("private quote") && second.body.contains("history-only") && second.body.contains("A search snippet"))
    #expect(session.chatTask == nil && !session.searching)
    session.review = nil
    second.accept()
    let task = try #require(session.chatTask)
    await task.value
    #expect(session.chat.turns.last?.sources?.first?.address == "https://example.org/test")
    session.question = "follow up"
    session.send()
    #expect(session.searchTask == nil && session.review == nil)
    if let next = session.chatTask { await next.value }
    #expect(!session.context.contains { $0.question.contains("A search snippet") })
    session.question = "cancel me"
    session.searchWeb()
    let pending = try #require(session.review)
    session.review = nil
    pending.accept()
    let cancelled = try #require(session.searchTask)
    session.stopAll()
    await cancelled.value
    #expect(!session.searching && session.review == nil && session.chatTask == nil && session.question == "cancel me")
}

@Test func missingModelsDisableOnlyDependentFeatures() {
    var prefs = Preferences()
    prefs.setEnabled(true, for: .conversation)
    #expect(!LanguageCommand.chat.allowed(prefs) && LanguageCommand.translate.allowed(prefs))
    #expect(LanguageCommand.scan.terms.contains("ocr") && LanguageCommand.scan.terms.contains("jtocr"))
    #expect(!LanguageCommand.allCases.flatMap(\.terms).contains("图片识字"))
    prefs.languageKeys = ["ocr": .alternate]
    #expect(LanguageCommand.scan.shortcut(in: prefs) == .alternate)
    let profile = ModelProfile(name: "Test", model: "qwen4")
    var services = LanguageServices(profiles: [profile], chatID: profile.id, translatorID: profile.id)
    prefs.languageServices = services
    #expect(LanguageCommand.chat.allowed(prefs) && services.sources == [.apple, .model])
    services.profiles = []
    prefs.languageServices = services
    #expect(!LanguageCommand.chat.allowed(prefs) && services.sources == [.apple])
    #expect(LanguageCommand.scan.allowed(prefs))
}

@Test @MainActor func selectionUsesOnlyTheSelectedRange() {
    let code = "    // Retry when the connection times out.\n    retry();"
    #expect(SelectionReader.resolve(text: code, range: nil) { "unrelated" } == .text(code))
    #expect(SelectionReader.resolve(text: "", range: CFRange(location: 7, length: code.utf16.count)) { code } == .text(code))
    #expect(SelectionReader.resolve(text: nil, range: CFRange(location: 7, length: 0)) { "current line" } == .empty)
    #expect(SelectionReader.resolve(text: nil, range: CFRange(location: 7, length: 300000)) { nil } == .tooLong)
    #expect(SelectionReader.resolve(text: nil, range: nil) { nil } == nil)
    #expect(SelectionReader.resolve(text: nil, range: CFRange(location: 7, length: 1)) { nil } == nil)
    #expect(SelectionResult.checked(" \n  ") == .empty)
}

@Test @MainActor func selectionCopyRestoresAllFormatsAndIgnoresStaleText() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let item = NSPasteboardItem(), extra = NSPasteboardItem(), rich = Data("{\\rtf1 example}".utf8)
    item.setString("previous", forType: .string); item.setData(rich, forType: .rtf)
    extra.setString("second", forType: .string)
    #expect(board.writeObjects([item, extra]))
    let code = "// Invalid request.\nreturn false;"
    let result = await SelectionReader.copy(from: "editor", board: board, matches: { true }) {
        board.clearContents()
        return board.setString(code, forType: .string)
    }
    #expect(result == .text(code))
    #expect(board.pasteboardItems?.count == 2)
    #expect(board.pasteboardItems?.first?.data(forType: .rtf) == rich)
    #expect(board.pasteboardItems?.last?.string(forType: .string) == "second")
    let unchanged = await SelectionReader.copy(from: "editor", board: board, matches: { true }) { true }
    #expect(unchanged == .empty)
    #expect(board.pasteboardItems?.compactMap { $0.string(forType: .string) } == ["previous", "second"])
    board.clearContents()
    let fresh = await SelectionReader.copy(from: "editor", board: board, matches: { true }) {
        let item = NSPasteboardItem(); item.setString(code, forType: .string)
        board.clearContents(); return board.writeObjects([item])
    }
    #expect(fresh == .text(code))
    #expect(board.pasteboardItems?.isEmpty == true)
}

@Test @MainActor func selectionCopyRejectsPrivateChangedOrUnrelatedClipboard() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents(); board.setString("original", forType: .string)
    var same = true
    let changed = await SelectionReader.copy(from: "editor", board: board, matches: { same }) {
        same = false; board.clearContents(); return board.setString("another window", forType: .string)
    }
    #expect(changed == .cancelled && board.string(forType: .string) == "another window")
    let racing = await SelectionReader.copy(from: "editor", board: board, matches: { true }) {
        board.clearContents(); board.setString("first", forType: .string)
        board.clearContents(); return board.setString("second", forType: .string)
    }
    #expect(racing == .cancelled && board.string(forType: .string) == "second")
    let foreign = await SelectionReader.copy(from: "editor", board: board, matches: { true }) {
        let other = NSPasteboardItem(); other.setString("unrelated", forType: .string)
        other.setString("another.app", forType: .init("org.nspasteboard.source"))
        board.clearContents(); return board.writeObjects([other])
    }
    #expect(foreign == .unavailable && board.string(forType: .string) == "unrelated")
    board.clearContents(); board.setString("1", forType: .init("org.nspasteboard.ConcealedType"))
    var invoked = false
    let secret = await SelectionReader.copy(from: "editor", board: board, matches: { true }) { invoked = true; return true }
    #expect(secret == .clipboard && !invoked)
}

@Test @MainActor func successiveSelectionsReplaceOldResultsAndResetLanguageDirection() async throws {
    let f = try Fixture(); defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let profile = ModelProfile(name: "Test", base: "http://127.0.0.1/stream", model: "fixture")
    store.update { $0.languageServices = LanguageServices(profiles: [profile], translatorID: profile.id) }
    let session = LanguageSession(store: store, command: .selection) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureTransport.self]
        return configuration
    }
    session.applySelection(.permission)
    #expect(session.selectionNeedsPermission && session.jobs.isEmpty)
    session.applySelection(.text("你好"))
    let old = try #require(session.jobs[.model])
    session.from = "fr"; session.to = "en"; session.results[.apple] = "previous"
    let code = "// Invalid request. Please try again.\nreturn false;"
    session.applySelection(.text(code))
    #expect(old.isCancelled && session.original == code && session.results.isEmpty)
    #expect(session.input?.source == "en" && session.input?.target == "zh-Hans")
    #expect(!session.selectionNeedsPermission && session.review == nil)
    await session.jobs[.model]?.value
    #expect(session.results[.model] == "你好")
    let id = session.input?.id
    session.applySelection(.empty)
    #expect(session.input?.id == id && session.jobs.isEmpty && !session.note.isEmpty)
    session.applySelection(.cancelled)
    #expect(session.selectionError && session.note == L.text("language.selectionChanged") && session.jobs.isEmpty)
    session.applySelection(.secure)
    #expect(session.selectionError && session.note == L.text("language.selectionSecure"))
    session.applySelection(.permission)
    #expect(session.note.contains(SelectionPermission.name))
    session.page = .chat; session.question = "draft"
    session.applySelection(.text("Do not overwrite"))
    #expect(session.original == code && session.question == "draft")
}

@MainActor @Test func selectionUsesFirstNormalWindowOfTheSourceAppOnly() {
    func row(_ owner: Int, _ layer: Int, _ id: Int) -> [String: Any] {
        [kCGWindowOwnerPID as String: NSNumber(value: owner), kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowNumber as String: NSNumber(value: id)]
    }
    let windows = [row(45, 3, 12), row(34, 0, 61), row(45, 0, 65), row(45, 0, 66)]
    #expect(SelectionReader.windowID(for: 45, in: windows) == 65)
    #expect(SelectionReader.windowID(for: 66, in: windows) == nil)
}

private func chatFixtureImage() throws -> ChatImage {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("docs/PimTap.png")
    return try #require(ChatImage(try Data(contentsOf: file)))
}

@Test func chatImagesRequireExplicitModelSupportAndMatchBothProtocols() throws {
    let image = try chatFixtureImage()
    #expect(ChatImage(Data("not an image".utf8)) == nil)
    let original = ModelProfile(name: "Local", model: "vision-demo")
    var profile = try JSONDecoder().decode(ModelProfile.self, from: JSONEncoder().encode(original))
    #expect(!profile.supportsImages)
    #expect(throws: LanguageIssue.imageUnsupported) { try LanguageRequest(profile: original, key: nil, question: "test", image: image) }
    profile.multimodal = true
    #expect(try JSONDecoder().decode(ModelProfile.self, from: JSONEncoder().encode(profile)).supportsImages)
    typealias Object = [String: Any]
    for api in ModelProfile.API.allCases {
        profile.api = api
        let responses = api == .responses
        let context = [DialogueTurn(question: "previous", answer: "reply", hadImage: true)]
        for text in ["describe", ""] {
            let request = try LanguageRequest(profile: profile, key: nil, question: text, context: context, image: image)
            let data = try #require(request.request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? Object)
            let messages = try #require(body[responses ? "input" : "messages"] as? [Object])
            #expect(messages.count == 3 && messages[0]["content"] as? String == "previous")
            let parts = try #require(messages.last?["content"] as? [Object])
            #expect(parts.count == (text.isEmpty ? 1 : 2))
            if !text.isEmpty {
                #expect(parts[0]["type"] as? String == (responses ? "input_text" : "text"))
                #expect(parts[0]["text"] as? String == text)
            }
            #expect(parts.last?["type"] as? String == (responses ? "input_image" : "image_url"))
            let item = parts.last?["image_url"]
            let url = responses ? item as? String : (item as? Object)?["url"] as? String
            #expect(url == "data:image/png;base64," + image.png.base64EncodedString())
            #expect(request.review.contains(image.label) && !request.review.contains("base64"))
        }
    }
}

@MainActor @Test func chatImagesReviewRecoveryAndHistory() async throws {
    let fixture = try Fixture(); defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let profile = ModelProfile(name: "Local", model: "vision", multimodal: true)
    #expect(store.update { $0.languageServices = LanguageServices(profiles: [profile], chatID: profile.id) })
    let session = LanguageSession(store: store, command: .chat) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureTransport.self]
        return config
    }
    let image = try chatFixtureImage()
    session.attach(image.png)
    let id = try #require(session.attachment?.id)
    session.attach(image.png)
    #expect(session.attachment?.id == id && session.canSubmit)
    session.send()
    let stale = try #require(session.review)
    #expect(stale.attachment?.id == id && session.chatTask == nil)
    session.review = nil; session.attachment = nil; stale.accept()
    #expect(session.chatTask == nil && !session.canSubmit)
    session.attach(image.png); session.send()
    let attempt = try #require(session.review); session.review = nil; attempt.accept()
    session.stopChat()
    #expect(session.attachment == nil && session.pendingImage != nil)
    session.recover()
    #expect(session.attachment != nil && session.pendingImage == nil)
    session.send()
    let retry = try #require(session.review); session.review = nil; retry.accept()
    let task = try #require(session.chatTask); await task.value
    #expect(session.chat.turns.last?.hadImage == true && session.pendingImage == nil && session.context.isEmpty)
    let history = String(decoding: try JSONEncoder().encode(session.chat), as: UTF8.self)
    #expect(!history.contains("base64") && history.count < 1000)
    session.attach(image.png); session.newChat(profile: profile.id, temporary: true)
    #expect(session.review != nil && session.attachment != nil)
    session.stopAll()
    #expect(session.attachment == nil && session.review == nil)
}
