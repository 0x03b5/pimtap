import AppKit
import SwiftUI

struct LanguageDraft {
    let id = UUID()
    let conversation: UUID
    let text: String
}

@MainActor
final class LanguageSession: ObservableObject {
    enum Page { case ocr, translate, chat, settings, history, image }
    struct Review {
        let title: String
        let body: String
        let action: String
        var attachment: ChatImage? = nil
        let accept: () -> Void
    }
    let store: PreferenceStore
    let archive: DialogueArchive
    let now: () -> Date
    let transport: () -> URLSessionConfiguration
    var isComposing: () -> Bool = { false }
    var translationKey: (String?) throws -> String? = LanguageVault.current.key
    var editProfile: ModelProfile?
    var servicesChanged: (() -> Void)?
    var pageChanged: (() -> Void)?
    @Published var page: Page {
        didSet {
            if page != .translate { stopSpeech() }
            pageChanged?()
        }
    }
    var speaker: any TranslationSpeaking = TranslationSpeech.shared
    @Published private(set) var speaking: SpeechTarget?
    @Published var review: Review?
    @Published var note = ""
    @Published var config: LanguageServices
    @Published var image: CGImage?
    @Published var reading = false
    @Published var lines: [RecognizedLine] = []
    @Published var original = ""
    @Published var from = ""
    @Published var to = ""
    @Published var input: TranslationInput?
    @Published var results: [TranslationSource: String] = [:]
    @Published var problems: [TranslationSource: String] = [:]
    @Published var selected = TranslationSource.apple
    @Published var needsPack = false
    @Published var sent = false
    @Published var selectionNeedsPermission = false
    @Published var selectionError = false
    @Published var jobs: [TranslationSource: Task<Void, Never>] = [:]
    var recognition: Task<Void, Never>?
    var readToken = UUID()
    @Published var chat: Dialogue
    @Published var history: [Dialogue] = []
    @Published var question = ""
    @Published var attachment: ChatImage?
    @Published var pendingImage: ChatImage?
    var chooseImage: (() -> Void)?
    var questionFocused: () -> Bool = { false }
    @Published var quote = ""
    @Published var include = true
    @Published var temporary = false
    @Published var reply = ""
    @Published var pending = ""
    @Published var generating = false
    @Published var searching = false
    var searchTask: Task<Void, Never>?
    var settingsSection = ServiceSection.models
    @Published var failed = false
    @Published var targetID: UUID?
    var chatTask: Task<Void, Never>?
    var generation = UUID()
    var historyUnavailable = false
    var external = false
    var chatOrigin: Page?
    var settingsOrigin: Page?
    var close: () -> Void = {}
    var captureOnly = false
    private(set) var translateOnRetry = false
    var recapture: () -> Void = {}
    var closed = false
    var focusEditor: (() -> Void)?
    var selectedText: String { lines.filter { $0.selected && !$0.text.cleaned.isEmpty }.map(\.text).joined(separator: "\n") }
    var sources: [TranslationSource] { config.sources }
    var activeProfile: ModelProfile? { config.profiles.first { $0.id == targetID && $0.configured } }

    init(store: PreferenceStore, command: LanguageCommand?, draft: LanguageDraft? = nil,
         archive: DialogueArchive? = nil, transport: @escaping () -> URLSessionConfiguration = { .ephemeral },
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
        self.archive = archive ?? store.dialogues
        self.transport = transport
        let config = store.services
        self.config = config
        targetID = config.chatID
        chat = Dialogue(target: config.chat?.identity ?? "")
        switch command {
        case .scan: page = .ocr
        case .chat: page = .chat
        case nil: page = .settings
        default: page = .translate
        }
        selected = config.sources.first ?? .apple
        if command == .chat {
            loadHistory()
            if let last = history.first, last.target == chat.target, last.canResume(at: now()) {
                chat = last
                if let draft, draft.conversation == last.id { question = draft.text }
            }
        }
    }

    var acceptsSelection: Bool {
        !closed && page == .translate && review == nil && image == nil && !reading && !isComposing()
    }

    func applySelection(_ result: SelectionResult) {
        guard acceptsSelection else { return }
        selectionNeedsPermission = result == .permission
        selectionError = true
        switch result {
        case .text(let text):
            from = ""; to = ""; original = text
            selected = sources.first ?? .apple
            refreshTranslation()
        case .permission: note = L.text("language.selectionPermission", AppLocations.current.name, SelectionPermission.name)
        case .clipboard: note = L.text("language.selectionClipboard")
        case .secure: note = L.text("language.selectionSecure")
        case .target: note = L.text("language.selectionTarget")
        case .empty: note = L.text("language.selectionEmpty")
        case .unavailable: note = L.text("language.selectionUnavailable")
        case .tooLong: note = L.text("language.error.tooLong")
        case .cancelled: note = L.text("language.selectionChanged")
        }
    }

    func confirmReplacement(_ action: @escaping () -> Void) {
        if !lines.isEmpty || sent {
            confirm(L.text("language.replaceImage"), action: L.text("language.replaceButton"), accept: action)
        } else { action() }
    }
    func redactUnchecked() {
        guard let image else { return }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let marks = lines.filter { !$0.selected && !$0.bounds.isEmpty }.map { line in
            let box = line.bounds
            return CaptureMark(action: .block, color: .black, points: [
                CGPoint(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height),
                CGPoint(x: box.maxX * bounds.width, y: (1 - box.minY) * bounds.height)])
        }
        guard !marks.isEmpty, let picture = CaptureRender.flatten(image, bounds: bounds, selection: bounds, marks: marks) else { return }
        confirmReplacement { [weak self] in self?.recognize(picture, translate: false) }
    }
    func recognize(_ picture: CGImage, translate: Bool) {
        recognition?.cancel()
        invalidate()
        translateOnRetry = translate
        lines = []; original = ""; note = ""; image = picture; reading = true; page = .ocr
        let token = UUID()
        readToken = token
        recognition = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { try LocalRecognition.read(picture) }
            let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, token == readToken else { return }
            reading = false
            switch result {
            case .success(let rows):
                lines = rows
                if translate { translateLines() }
            case .failure: note = L.text("language.error.noText")
            }
        }
    }
    func translateLines() {
        guard !selectedText.cleaned.isEmpty, store.value.enabled(.translation) else { return }
        page = .translate
        original = selectedText
        refreshTranslation()
    }
    func stopTranslations() {
        for (source, task) in jobs { task.cancel(); problems[source] = L.text("language.stopped") }
        jobs.removeAll()
    }
    func invalidate() {
        stopSpeech()
        stopTranslations(); input = nil; needsPack = false
        results.removeAll(); problems.removeAll(); review = nil
    }
    func retryApple(download: Bool = false) {
        guard let current = input, jobs.isEmpty else { return }
        needsPack = false; problems[.apple] = nil
        input = TranslationInput(text: current.text, source: current.source, target: current.target, download: download)
        if #unavailable(macOS 15) { problems[.apple] = L.text("language.requires15") }
    }
    func editOriginal(_ text: String) {
        guard original != text else { return }
        original = text
        if input != nil { invalidate() }
        else if speaking != nil { stopSpeech() }
        if selectionError { selectionError = false; selectionNeedsPermission = false }
        if !note.isEmpty { note = "" }
    }

    func submitTranslation() {
        guard !closed, page == .translate, review == nil, !isComposing(),
              input == nil, !original.cleaned.isEmpty else { return }
        refreshTranslation()
    }

    func refreshTranslation() {
        selectionError = false; selectionNeedsPermission = false
        invalidate()
        note = ""
        guard page == .translate, !original.cleaned.isEmpty else { return }
        let source = from.isEmpty ? TranslationInput.detect(String(original.prefix(1000))) : from
        guard !source.isEmpty else { note = L.text("language.pickSource"); return }
        let target = to.isEmpty ? (source.hasPrefix("zh") ? "en" : "zh-Hans") : to
        guard source != target else { note = L.text("language.same"); return }
        guard !sources.isEmpty else { note = L.text("language.noSources"); return }
        let current = TranslationInput(text: original, source: source, target: target)
        input = current
        if #unavailable(macOS 15), sources.contains(.apple) { problems[.apple] = L.text("language.requires15") }
        for provider in sources where provider != .apple { translate(provider, input: current) }
    }
    func switchLanguages() {
        guard let input else { return }
        from = input.target; to = input.source
        if let text = results[selected] { original = text }
        refreshTranslation()
    }
    func sourceLabel(_ source: TranslationSource) -> String {
        switch source {
        case .apple: source.title
        case .google: source.title + " · translation.googleapis.com"
        case .model: config.translator?.displayName ?? source.title
        }
    }
    func retry(_ source: TranslationSource) {
        guard let input, sources.contains(source), jobs[source] == nil else { return }
        if source == .apple { retryApple() }
        else { translate(source, input: input) }
    }
    private func translate(_ source: TranslationSource, input: TranslationInput) {
        problems[source] = nil
        jobs[source] = Task { [weak self] in
            guard let self, !Task.isCancelled, self.input?.id == input.id, page == .translate, !closed else { return }
            defer { if !Task.isCancelled && self.input?.id == input.id { jobs[source] = nil } }
            do {
                let request: LanguageRequest
                switch source {
                case .apple: return
                case .google:
                    request = try LanguageRequest(googleKey: translationKey(config.googleAccount) ?? "", original: input.text,
                                                  source: TranslationInput.google(input.source), target: TranslationInput.google(input.target))
                case .model:
                    guard let profile = config.translator else { throw LanguageIssue.noService }
                    let prompt = L.text("language.prompt", TranslationInput.name(input.source), TranslationInput.name(input.target), config.instruction, input.text)
                    request = try LanguageRequest(profile: profile, key: translationKey(profile.keyAccount), question: prompt)
                }
                guard !Task.isCancelled, !closed, page == .translate, self.input?.id == input.id else { return }
                sent = true
                let text = try await request.run(configuration: transport())
                guard !Task.isCancelled, self.input?.id == input.id else { return }
                results[source] = text
            } catch {
                guard !Task.isCancelled, self.input?.id == input.id else { return }
                problems[source] = LanguageIssue.describe(error)
            }
        }
    }
    func toggleSpeech(_ target: SpeechTarget) {
        guard page == .translate, !closed, review == nil else { return }
        if speaking == target { stopSpeech(); return }
        guard !isComposing() else { return }
        let text: String, language: String
        switch target {
        case .original:
            text = original.cleaned
            language = !from.isEmpty ? from : input?.source ?? TranslationInput.detect(String(text.prefix(1000)))
        case .result(let source):
            guard let input, let result = results[source], sources.contains(source) else { return }
            text = result.cleaned
            language = input.target
        }
        guard !text.isEmpty else { return }
        guard !language.isEmpty else { note = L.text("language.pickSource"); return }
        if speaker.speak(text, language: language, completion: { [weak self] in self?.speaking = nil }) {
            speaking = target
        } else {
            note = L.text("language.voiceUnavailable", TranslationInput.name(language))
        }
    }
    func stopSpeech() {
        if speaking != nil { speaker.stop() }
    }
    func copy(_ value: String) {
        guard !closed, !value.isEmpty else { return }
        note = L.text(ClipBoard.copy(value, to: .general) ? "language.copied" : "language.copyFailed")
    }
    func confirm(_ body: String, action: String, accept: @escaping () -> Void) {
        review = Review(title: L.text("language.confirm"), body: body, action: action, accept: accept)
    }
    func settings(_ section: ServiceSection = .models) {
        guard !generating, !searching else { return }
        settingsSection = section
        stopTranslations(); note = ""; settingsOrigin = page; page = .settings
    }
    func returnFromSettings() {
        guard let origin = settingsOrigin else { close(); return }
        settingsOrigin = nil; page = origin
        let old = config
        config = store.services
        if origin == .translate {
            guard old != config else { return }
            if !sources.contains(selected) { selected = sources.first ?? .apple }
            if input != nil { refreshTranslation() }
        }
        if origin == .chat {
            loadHistory()
            let expired = old.retention != config.retention && !chat.turns.isEmpty && !history.contains { $0.id == chat.id }
            if old.chatID != config.chatID || activeProfile?.identity != chat.target || expired {
                targetID = config.chatID; chat = Dialogue(target: activeProfile?.identity ?? "")
                reply = ""; pending = ""; pendingImage = nil; failed = false; include = true
            }
        }
    }
    func stopAll() {
        stopSpeech()
        closed = true; stopSearch(); stopTranslations(); recognition?.cancel(); chatTask?.cancel(); review = nil
        attachment = nil; pendingImage = nil; chooseImage = nil
        focusEditor = nil; image = nil; lines.removeAll(); input = nil; history.removeAll()
    }
}
