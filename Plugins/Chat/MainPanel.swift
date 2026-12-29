import AppKit

final class MainPanel: PluginPanel, NSTextFieldDelegate {
    private let endpoint = NSTextField(), model = NSTextField(), key = NSSecureTextField()
    private let followUp = Check(L.text("mainPanel.includePreviousExchange"), value: false) { _ in }
    private lazy var multimodal = Check(L.text("chat.multimodal"), value: false) { [weak self] _ in self?.refreshImage() }
    private let thumbnail = NSImageView()
    private var attachment: ChatImage?
    private lazy var imageButton = button(L.text("chat.pasteImage"), x: 456, y: 87, width: 128) { [weak self] in
        guard let self else { return }
        if attachment != nil { attachment = nil; refreshImage() }
        else if !pasteImage(from: .general) { status.stringValue = L.text("chat.noImage") }
        makeFirstResponder(input)
    }
    private var previous: (String, String)?
    private var review: Dialog?
    private lazy var input = editor(L.text("mainPanel.question"), y: 334, height: 104)
    private lazy var output = editor(L.text("mainPanel.answer"), y: 158, height: 138, editable: false)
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
        surface.install(multimodal, thumbnail)
        multimodal.place(20, 94, 323, 26)
        thumbnail.place(358, 84, 84, 46)
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        refreshImage()
        label(L.text("mainPanel.answer"), y: 131)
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
        let standard = intercept
        intercept = { [weak self] event in
            guard let self, review == nil else { return true }
            if handleTextShortcut(event, pasteImage: { self.firstResponder === self.input && self.pasteImage(from: .general) }) { return true }
            return standard?(event) ?? false
        }
    }

    private func refreshImage() {
        thumbnail.image = attachment.map { NSImage(cgImage: $0.preview, size: .zero) }
        thumbnail.setAccessibilityLabel(attachment?.label)
        imageButton.isHidden = multimodal.state != .on && attachment == nil
        imageButton.title = attachment == nil ? L.text("chat.pasteImage") : L.text("chat.removeImage")
        status.stringValue = attachment == nil ? L.text("mainPanel.onlyThisQuestionByDefault") :
            (multimodal.state == .on ? L.text("chat.imagePrivacy") : L.text("language.error.imageUnsupported"))
    }

    override func pasteFromHistory(from board: NSPasteboard) {
        guard task == nil, review == nil, !input.hasMarkedText(), firstResponder === input else { return }
        if !pasteImage(from: board), let text = board.string(forType: .string) {
            input.insertText(text, replacementRange: input.selectedRange())
        }
    }

    func pasteImage(from board: NSPasteboard) -> Bool {
        guard task == nil, review == nil else { return false }
        return ChatImage.paste(from: board, enabled: multimodal.state == .on) { data in
            guard multimodal.state == .on else { status.stringValue = L.text("language.error.imageUnsupported"); return }
            guard attachment == nil else { status.stringValue = L.text("chat.removeFirst"); return }
            guard let data, let image = ChatImage(data) else { status.stringValue = L.text("chat.invalidImage"); return }
            attachment = image
            refreshImage()
        }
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
        if task != nil {
            stop()
            setBusy(false)
            status.stringValue = L.text("mainPanel.stoppedWaitingSentDataCan")
            return
        }
        guard review == nil else { return }
        do {
            let payload = try ChatRequest(endpoint: endpoint.stringValue, model: model.stringValue, key: key.stringValue,
                                          question: input.string, previous: followUp.state == .on ? previous : nil,
                                          multimodal: multimodal.state == .on, imagePNG: attachment?.png)
            let sheet = Dialog(L.text("mainPanel.reviewRequest"), size: NSSize(width: 548, height: 370), confirm: L.text("mainPanel.send"))
            let scroll = NSTextView.scrollableTextView()
            sheet.surface.addSubview(scroll)
            if let attachment {
                let preview = NSImageView()
                preview.image = thumbnail.image
                preview.imageScaling = .scaleProportionallyUpOrDown
                preview.setAccessibilityLabel(attachment.label)
                sheet.surface.addSubview(preview)
                preview.place(18, 12, 512, 108)
                scroll.place(18, 126, 512, 141)
            } else { scroll.place(18, 16, 512, 251) }
            if let text = scroll.documentView as? NSTextView {
                text.isEditable = false
                text.isRichText = false
                text.font = .systemFont(ofSize: 14)
                text.string = payload.review
            }
            _ = sheet.note(L.text("mainPanel.checkTheDestinationYourApi"), y: 279, height: 29, size: 12)
            sheet.routeReview()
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
        multimodal.isEnabled = !busy
        imageButton.isEnabled = !busy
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
                attachment = nil; refreshImage()
                previous = payload.question.isEmpty ? nil : (payload.question, answer)
                output.string = answer
                input.string = ""
                followUp.isEnabled = previous != nil
                copyAnswer.isEnabled = true
                status.stringValue = L.text("mainPanel.replyReceived")
                if isKeyWindow { makeFirstResponder(input) }
            } catch { status.stringValue = (error as? ChatRequest.Problem)?.displayName ?? L.text("mainPanel.requestFailedCheckNetworkUrl") }
        }
    }

    override func finish() {
        attachment = nil; thumbnail.image = nil
        review?.completion = nil
        review?.end(false)
        review = nil
        key.stringValue = ""
        input.string = ""
        resetAnswer()
        super.finish()
    }
}
