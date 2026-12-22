import AppKit

final class MainPanel: PluginPanel, NSTextFieldDelegate {
    private let endpoint = NSTextField(), model = NSTextField(), key = NSSecureTextField()
    private let followUp = Check(L.text("mainPanel.includePreviousExchange"), value: false) { _ in }
    private var previous: (String, String)?
    private var review: Dialog?
    private lazy var input = editor(L.text("mainPanel.question"), y: 334, height: 104)
    private lazy var output = editor(L.text("mainPanel.answer"), y: 139, height: 157, editable: false)
    private lazy var send = button(L.text("mainPanel.review"), x: 456, width: 128, primary: true) { [weak self] in self?.prepare() }
    private lazy var copyAnswer = button(L.text("mainPanel.copyReply"), x: 342, width: 106) { [weak self] in
        guard let self else { return }
        copy(output.string)
    }

    init() {
        super.init(height: 507)
        title = L.text("plugin.chat.title")
        surface.install(endpoint, model, key, followUp)
        endpoint.placeholderString = L.text("mainPanel.fullChatCompletionsUrlE")
        model.placeholderString = L.text("mainPanel.modelName")
        key.placeholderString = L.text("mainPanel.apiKeyClearedOnClose")
        for field in [endpoint, model, key] {
            field.setAccessibilityLabel(field.placeholderString)
            field.delegate = self
        }
        endpoint.place(20, 17, 564, 26)
        model.place(20, 55, 231, 26)
        key.place(261, 55, 323, 26)
        label(L.text("mainPanel.answer"), y: 108)
        output.string = ""
        label(L.text("mainPanel.currentQuestion"), y: 306)
        followUp.place(356, 302, 228, 26)
        followUp.isEnabled = false
        initialFirstResponder = input
        status.usesSingleLineMode = false
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 2
        status.place(20, 458, 314, 40)
        status.stringValue = L.text("mainPanel.onlyThisQuestionByDefault")
        copyAnswer.isEnabled = false
        submit = send.handler
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === endpoint { key.stringValue = "" }
        resetAnswer()
    }

    private func resetAnswer() {
        previous = nil
        output.string = ""
        copyAnswer.isEnabled = false
        followUp.state = .off
        followUp.isEnabled = false
    }

    private func prepare() {
        guard !concealed else { return }
        if task != nil {
            stop()
            setBusy(false)
            status.stringValue = L.text("mainPanel.stoppedWaitingSentDataCan")
            return
        }
        guard review == nil else { return }
        do {
            let payload = try ChatRequest(endpoint: endpoint.stringValue, model: model.stringValue, key: key.stringValue,
                                          question: input.string, previous: followUp.state == .on ? previous : nil)
            let sheet = Dialog(L.text("mainPanel.reviewRequest"), size: NSSize(width: 548, height: 370), confirm: L.text("mainPanel.send"))
            sheet.sharingType = .none
            let scroll = NSTextView.scrollableTextView()
            sheet.surface.addSubview(scroll)
            scroll.place(18, 16, 512, 251)
            if let text = scroll.documentView as? NSTextView {
                text.isEditable = false
                text.isRichText = false
                text.font = .systemFont(ofSize: 14)
                text.string = payload.review
            }
            _ = sheet.note(L.text("mainPanel.checkTheDestinationYourApi"), y: 279, height: 29, size: 12)
            sheet.routeReview()
            sheet.onResignKey = { [weak self, weak sheet] in
                guard let self, let sheet, review === sheet, sheet.completion != nil else { return }
                sheet.completion = nil
                sheet.end(false)
                review = nil
                ignoresMouseEvents = false
                conceal()
            }
            sheet.completion = { [weak self] accepted in
                guard let self else { return }
                review = nil
                ignoresMouseEvents = false
                makeKeyAndOrderFront(nil)
                if accepted { start(payload) }
            }
            // Do not let edits underneath the review change the destination or draft.
            ignoresMouseEvents = true
            review = sheet
            addChildWindow(sheet, ordered: .above)
            sheet.setFrameOrigin(NSPoint(x: frame.midX - sheet.frame.width / 2, y: frame.midY - sheet.frame.height / 2))
            sheet.makeKeyAndOrderFront(nil)
            sheet.makeFirstResponder(sheet.cancel)
        } catch { status.stringValue = (error as? ChatRequest.Problem)?.displayName ?? L.text("mainPanel.checkTheQuestionAndEndpoint") }
    }

    private func setBusy(_ busy: Bool) {
        send.title = busy ? L.text("mainPanel.stop") : L.text("mainPanel.review")
        send.setAccessibilityLabel(send.title)
        for field in [endpoint, model, key] { field.isEnabled = !busy }
        input.isEditable = !busy
    }

    private func start(_ payload: ChatRequest) {
        resetAnswer()
        setBusy(true)
        status.stringValue = L.text("mainPanel.waitingForReply")
        request(payload.request) { [weak self] response in
            guard let self else { return }
            setBusy(false)
            do {
                let answer = try ChatRequest.answer(response.get())
                previous = (payload.question, answer)
                output.string = answer
                input.string = ""
                followUp.isEnabled = true
                copyAnswer.isEnabled = true
                status.stringValue = L.text("mainPanel.replyReceived")
                if !concealed { makeFirstResponder(input) }
            } catch { status.stringValue = (error as? ChatRequest.Problem)?.displayName ?? L.text("mainPanel.requestFailedCheckNetworkUrl") }
        }
    }

    override func finish() {
        review?.completion = nil
        review?.end(false)
        review = nil
        key.stringValue = ""
        input.string = ""
        resetAnswer()
        super.finish()
    }
}
