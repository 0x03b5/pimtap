import Foundation

extension LanguageSession {
    var canSubmit: Bool {
        if attachment != nil { return activeProfile?.supportsImages == true }
        return activeProfile != nil && !question.cleaned.isEmpty
    }
    func attach(_ data: Data?) {
        guard !closed, page == .chat, review == nil, !searching else { return }
        guard activeProfile?.supportsImages == true else { note = L.text("language.error.imageUnsupported"); return }
        guard attachment == nil else { note = L.text("chat.removeFirst"); return }
        guard let data, let image = ChatImage(data) else { note = L.text("chat.invalidImage"); return }
        attachment = image; note = ""; focusEditor?()
    }
    var savesHistory: Bool { config.retention > 0 && !temporary }
    var needsNewChat: Bool { !chat.turns.isEmpty && !chat.canResume(at: now()) }
    var outgoing: String { quote.cleaned.isEmpty ? question : quote + "\n\n" + question }
    var context: [DialogueTurn] {
        guard let activeProfile, !needsNewChat else { return [] }
        return (try? chat.context(for: activeProfile, question: outgoing, include: include)) ?? []
    }
    func loadHistory() {
        guard config.retention > 0 else { history = []; return }
        do {
            history = try archive.load(days: config.retention, now: now())
            historyUnavailable = false
        } catch {
            history = []; historyUnavailable = true; note = L.text("language.error.storage")
        }
    }
    func persist() {
        guard !historyUnavailable else { note = L.text("language.error.storage"); return }
        do { try archive.save(history) }
        catch { note = L.text("language.error.storage"); historyUnavailable = true }
    }
    func remove(_ item: Dialogue?) {
        let message = item.map { L.text("language.removeBody", String($0.turns.first?.displayQuestion.prefix(48) ?? "")) }
            ?? L.text("language.removeAllBody")
        confirm(message, action: L.text("language.delete")) { [weak self] in
            guard let self else { return }
            let kept = history.filter { item != nil && $0.id != item?.id }
            do { try archive.save(kept) }
            catch { note = L.text("language.error.storage"); return }
            history = kept; historyUnavailable = false
            if item?.id == chat.id || (item == nil && savesHistory && !chat.turns.isEmpty) { resetChat() }
        }
    }
    func ask(_ text: String) {
        guard !text.cleaned.isEmpty, store.value.enabled(.conversation) else { return }
        stopTranslations()
        chatOrigin = page
        resetChat()
        quote = text; external = true
        loadHistory()
    }
    func resetChat(_ item: Dialogue? = nil) {
        stopSearch(); stopChat(); external = false; include = true; failed = false
        attachment = nil; pendingImage = nil
        question = ""; quote = ""; pending = ""; reply = ""; note = ""
        chat = item ?? Dialogue(target: activeProfile?.identity ?? "")
        page = .chat
        if let item {
            targetID = config.profiles.first { $0.identity == item.target && $0.configured }?.id
            temporary = false
            if targetID == nil { note = L.text("language.readOnly") }
        }
        focusEditor?()
    }
    func leaveChat(_ action: @escaping () -> Void) {
        if generating || attachment != nil || !question.isEmpty || !quote.isEmpty || (!savesHistory && !chat.turns.isEmpty) {
            confirm(L.text("language.discard"), action: L.text("language.discardButton"), accept: action)
        } else { action() }
    }
    func showHistory() {
        loadHistory()
        page = .history
    }
    func openChat(_ item: Dialogue) {
        leaveChat { [weak self] in self?.resetChat(item) }
    }
    func newChat(profile: UUID?, temporary: Bool) {
        leaveChat { [weak self] in
            guard let self else { return }
            targetID = profile; self.temporary = temporary; resetChat()
        }
    }
    func send(results: [WebResult] = []) {
        guard !searching, !closed, review == nil, (!question.cleaned.isEmpty || attachment != nil), !generating, page == .chat else { return }
        guard let profile = activeProfile else { note = L.text("language.error.noService"); return }
        do {
            let startNew = needsNewChat
            let prompt = results.isEmpty ? outgoing : WebResult.prompt(results, question: outgoing)
            let turns = try chat.context(for: profile, question: prompt, include: include && !startNew)
            let request = try LanguageRequest(profile: profile, key: LanguageVault.current.key(profile.keyAccount), question: prompt, context: turns, image: attachment)
            guard !closed else { return }
            if startNew != needsNewChat { send(results: results); return }
            if attachment != nil || !results.isEmpty || external || failed || !quote.cleaned.isEmpty {
                let submitted = outgoing, currentID = chat.id, imageID = attachment?.id
                let title = L.text(startNew ? "language.newAfterIdle" : "language.review")
                review = Review(title: title, body: request.review, action: L.text("language.send"), attachment: attachment) { [weak self] in
                    guard let self, !closed, !generating, page == .chat, chat.id == currentID, activeProfile == profile, attachment?.id == imageID, outgoing == submitted else { return }
                    // A review can stay open across the deadline. Rebuild it without the stale context.
                    if startNew != needsNewChat { send(results: results); return }
                    guard (try? chat.context(for: profile, question: prompt, include: include && !startNew)) == turns else { return }
                    begin(request, sources: results.map(\.source), startNew: startNew)
                }
            } else {
                begin(request, startNew: startNew)
            }
        } catch { note = LanguageIssue.describe(error) }
    }
    private func begin(_ request: LanguageRequest, sources: [WebSource] = [], startNew: Bool) {
        guard !generating, !closed else { return }
        if startNew { chat = Dialogue(target: chat.target); include = true }
        let token = UUID()
        generation = token
        pendingImage = attachment; attachment = nil
        pending = outgoing; question = ""; quote = ""; reply = ""; note = ""
        external = false; failed = false; generating = true
        focusEditor?()
        let configuration = transport()
        chatTask = Task { [weak self] in
            do {
                let response = try await request.run(configuration: configuration) { [weak self] text in
                    guard self?.generation == token else { return }
                    self?.reply = text
                }
                guard let self, !Task.isCancelled, generation == token else { return }
                chat.turns.append(DialogueTurn(question: pending, answer: response, sources: sources.isEmpty ? nil : sources, hadImage: pendingImage == nil ? nil : true))
                pendingImage = nil
                chat.updated = now()
                pending = ""; reply = ""; generating = false; chatTask = nil
                if savesHistory {
                    history.removeAll { $0.id == chat.id || chat.updated.timeIntervalSince($0.updated) >= Double(config.retention) * 86400 }
                    history.insert(chat, at: 0); persist()
                }
            } catch {
                guard let self, !Task.isCancelled, generation == token else { return }
                generating = false; failed = true; note = LanguageIssue.describe(error); chatTask = nil
            }
        }
    }
    func stopChat() {
        guard generating else { return }
        generation = UUID(); chatTask?.cancel(); chatTask = nil; generating = false; failed = true
        note = L.text("language.stopped")
    }
    func recover() {
        let recover = { [weak self] in
            guard let self else { return }
            attachment = pendingImage; pendingImage = nil
            question = pending; pending = ""; reply = ""; external = true; focusEditor?()
        }
        if question.isEmpty && attachment == nil { recover() }
        else { confirm(L.text("language.replace"), action: L.text("language.recover"), accept: recover) }
    }
}
