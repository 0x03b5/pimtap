import AppKit

/// A panel owns one short-lived task. Closing or stopping invalidates its result,
/// including when the same command is immediately opened again.
class PluginPanel: KeyPanel, NSWindowDelegate {
    let surface = Canvas()
    let status = Style.label(size: 12, color: Style.muted)
    var onClose: (() -> Void)?
    private(set) var task: Task<Void, Never>?
    var submit: (() -> Void)?
    var concealed: Bool { contentView !== surface }
    private var closing = false

    init(height: CGFloat) {
        super.init(title: Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "PimTap", size: NSSize(width: 604, height: height))
        delegate = self
        sharingType = .none
        surface.fill = .windowBackgroundColor
        contentView = surface
        surface.addSubview(status)
        status.place(20, height - 42, 354, 23)
        intercept = { [weak self] event in
            guard let self, (firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if (flags.isEmpty && event.keyCode == 53) || (flags == .command && event.keyCode == 13) {
                finish()
            } else if flags.isEmpty, [36, 76].contains(event.keyCode), let button = firstResponder as? NSButton {
                if !event.isARepeat { button.performClick(nil) }
            } else if !concealed && flags == .command && [36, 76].contains(event.keyCode) {
                if !event.isARepeat { submit?() }
            } else { return false }
            return true
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }

    func windowDidResignKey(_ notification: Notification) {
        if childWindows?.isEmpty != false { conceal() }
    }

    // Detach the form from the key-view loop and accessibility tree as well as
    // hiding the text. Returning to the panel never repeats a pending action.
    func conceal() {
        guard !closing, !concealed else { return }
        makeFirstResponder(nil)
        let cover = Canvas(frame: surface.bounds)
        cover.fill = .windowBackgroundColor
        let resume = SettingsAction(L.text("pluginPanel.resume")) { [weak self] in
            guard let self else { return }
            contentView = surface
            makeFirstResponder(initialFirstResponder)
        }
        resume.soft = true
        resume.useTint = true
        cover.addSubview(resume)
        resume.place(cover.bounds.midX - 80, cover.bounds.midY - 20, 160, 40)
        contentView = cover
        makeFirstResponder(resume)
    }

    func finish() {
        closing = true
        stop()
        let callback = onClose
        onClose = nil
        orderOut(nil)
        callback?()
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func request(_ request: URLRequest, completion: @escaping (Result<Data, Error>) -> Void) {
        guard task == nil else { return }
        task = Task { [weak self] in
            let result: Result<Data, Error>
            do { result = .success(try await PluginHTTP.fetch(request)) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            task = nil
            completion(result)
        }
    }

    @discardableResult
    func label(_ text: String, y: CGFloat) -> NSTextField {
        let label = Style.label(text, size: 13, weight: .medium)
        surface.addSubview(label)
        label.place(20, y, 564, 21)
        return label
    }

    func editor(_ title: String, y: CGFloat, height: CGFloat, editable: Bool = true) -> NSTextView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        surface.addSubview(scroll)
        scroll.place(20, y, 564, height)
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.isEditable = editable
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.allowsUndo = editable
        text.font = .systemFont(ofSize: 14)
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.setAccessibilityLabel(title)
        return text
    }

    @discardableResult
    func button(_ title: String, x: CGFloat, y: CGFloat? = nil, width: CGFloat = 102, primary: Bool = false,
                action: @escaping () -> Void) -> Button {
        let button = SettingsAction(title, handler: action)
        button.soft = true
        button.primary = primary
        button.currentlySelected = primary
        surface.addSubview(button)
        button.place(x, y ?? surface.bounds.height - 46, width, 31)
        return button
    }

    func copy(_ text: String) {
        guard !text.isEmpty else { return }
        let item = NSPasteboardItem()
        guard item.setString("1", forType: .init("org.pimtap.selfWrite")), item.setString(text, forType: .string) else { return }
        NSPasteboard.general.clearContents()
        status.stringValue = NSPasteboard.general.writeObjects([item]) ? L.text("pluginPanel.copied") : L.text("pluginPanel.copyFailedTryAgain")
    }
}
