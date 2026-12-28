import AppKit
import SwiftUI

@MainActor
final class LanguagePanel: NSObject, NSWindowDelegate {
    let panel: KeyPanel
    let session: LanguageSession
    var finished: ((LanguageDraft?) -> Void)?

    init(store: PreferenceStore, command: LanguageCommand?, image: CGImage? = nil, draft: LanguageDraft? = nil,
         section: ServiceSection = .models, profile: ModelProfile? = nil, captureOnly: Bool = false) {
        session = LanguageSession(store: store, command: command, draft: draft)
        session.captureOnly = captureOnly
        session.settingsSection = section
        session.editProfile = profile
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1000, height: 700)
        panel = KeyPanel(title: command?.title ?? section.title,
                         size: NSSize(width: min(854, available.width - 28), height: min(550, available.height - 68)))
        super.init()
        session.isComposing = { [weak self] in (self?.panel.firstResponder as? NSTextView)?.hasMarkedText() == true }
        session.pageChanged = { [weak self] in self?.updateTitle() }
        updateTitle()
        panel.delegate = self
        // Window pickers in other processes normally skip floating utility panels.
        panel.isFloatingPanel = false
        panel.level = .normal
        panel.styleMask.insert(.resizable)
        panel.minSize = NSSize(width: 530, height: 405)
        let host = NSHostingView(rootView: LanguageSurface(model: session))
        host.sizingOptions = []
        host.frame = panel.contentView!.bounds
        panel.contentView = host
        panel.center()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(lock),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(lock),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        panel.intercept = { [weak self] event in self?.handle(event) ?? false }
        session.close = { [weak self] in self?.terminate() }
        if let image { session.recognize(image, translate: command == .translate) }
    }
    private func updateTitle() {
        panel.title = switch session.page {
        case .chat: LanguageCommand.chat.title
        case .history: L.text("language.history")
        case .translate: LanguageCommand.translate.title
        case .ocr: LanguageCommand.scan.title
        case .image: L.text("language.image")
        case .settings: session.settingsSection.editorTitle
        }
    }
    @objc private func lock() {
        session.question = ""
        terminate()
    }
    func focus() {
        // Nonactivating windows may otherwise stay behind the source editor.
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { requestClose(); return false }
    func requestClose() {
        if session.review != nil { session.review = nil; return }
        if session.page == .chat || session.page == .history || session.settingsOrigin == .chat || session.chatTask != nil {
            if !session.generating && canKeepDraft { terminate(); return }
            session.leaveChat { [weak self] in self?.terminate() }
        } else { terminate() }
    }
    private var canKeepDraft: Bool {
        session.config.keepDraft && session.savesHistory && !session.question.isEmpty && session.quote.isEmpty &&
            session.history.first?.id == session.chat.id && !session.external
    }
    func terminate() {
        guard !session.closed else { return }
        let draft = canKeepDraft ? LanguageDraft(conversation: session.chat.id, text: session.question) : nil
        session.stopAll(); panel.delegate = nil; panel.orderOut(nil)
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        finished?(draft); finished = nil
    }
    func handle(_ event: NSEvent) -> Bool {
        let editor = panel.firstResponder as? NSTextView
        guard editor?.hasMarkedText() != true else { return false }
        let flags = event.modifierFlags.intersection([.command,.control,.option,.shift])
        let enter = [36,76].contains(event.keyCode)
        let escape = event.keyCode == 53 && flags.isEmpty
        if session.review != nil {
            if escape || enter { session.review = nil; return true }
            return false
        }
        if flags == .command && event.keyCode == 13 { requestClose(); return true }
        if escape {
            if session.speaking != nil { session.stopSpeech() }
            else if session.searching { session.stopSearch() }
            else if session.generating { session.stopChat() }
            else if !session.jobs.isEmpty { session.stopTranslations() }
            else if editor != nil && session.page != .chat { panel.makeFirstResponder(nil) }
            else if session.page == .history { session.page = .chat }
            else if session.page == .settings { session.returnFromSettings() }
            else if session.page == .chat, let origin = session.chatOrigin {
                session.leaveChat { [weak self] in
                    guard let self else { return }
                    session.resetChat(); session.chatOrigin = nil; session.page = origin
                }
            } else if session.page == .translate, !session.lines.isEmpty { session.invalidate(); session.page = .ocr }
            else if session.page == .ocr, session.image != nil { session.page = .image }
            else { requestClose() }
            return true
        }
        if session.searching && flags == .command && (enter || event.keyCode == 45) { return true }
        if flags == .command && event.keyCode == 45 && session.page == .chat {
            if !event.isARepeat { session.newChat(profile: session.targetID, temporary: session.temporary) }
            return true
        }
        if flags == .command && enter {
            if !event.isARepeat {
                if session.page == .chat { session.send() }
            }
            return true
        }
        guard editor == nil, flags.isEmpty, !(panel.firstResponder is NSControl) else { return false }
        if session.page == .translate {
            if [125,126].contains(event.keyCode), let index = session.sources.firstIndex(of: session.selected) {
                let next = index + (event.keyCode == 125 ? 1 : -1)
                if session.sources.indices.contains(next) { session.selected = session.sources[next] }
                return true
            }
            if enter { session.copy(session.results[session.selected] ?? ""); return true }
        }
        if session.page == .ocr && enter { session.copy(session.selectedText); return true }
        return false
    }
}
