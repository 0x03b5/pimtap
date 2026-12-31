import AppKit

@MainActor
final class ClipController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let panel = KeyPanel(title: L.text("clipController.clipboardSnippets"), size: ClipSurface.size, floating: true)
    let view = ClipSurface(frame: .init(origin: .zero, size: ClipSurface.size))
    let store: PreferenceStore
    let monitor: ClipMonitor
    var library: ClipLibrary { monitor.library }
    var options: ClipOptions { store.value.clips }
    var historyEnabled: Bool { store.value.enabled(.clipboard) }
    var snippetsEnabled: Bool { store.value.enabled(.snippets) }
    var groups: [ClipGroup] { snippetsEnabled ? library.saved.groups : [] }
    var scopes: [ClipScope] {
        (historyEnabled && snippetsEnabled ? [.all, .history, .snippets] : [.all]) + groups.map { .group($0.id) }
    }
    private var recordingBlocked: Bool { historyEnabled && options.recording && monitor.needsPermission }
    private var permissionHint: String { L.text("clipController.inSystemSettingsPasteFrom") }
    private var historyPrompt: Bool {
        historyEnabled && (scope == .history || (scope == .all && (!snippetsEnabled || !options.recording || recordingBlocked)))
    }
    var scope = ClipScope.all
    var rows = [Clip]()
    var selected: Int?
    var current: Clip? { selected.flatMap { rows[safe: $0] } }
    var currentGroup: ClipGroup? { groups.first { .group($0.id) == scope } }
    var dialog: Dialog?
    var presentedHistory: UUID?
    var onClose: ((Bool) -> Void)?
    var onChange: (() -> Void)?
    enum Destination {
        case copyOnly, needsAccess, paste(PasteTarget), invalidated
        case chat((Clip) -> Bool)

        @MainActor static func capture(_ options: ClipOptions) -> Self {
            if let target = PasteTarget(options) { return .paste(target) }
            return PasteTarget.hasAccess ? .copyOnly : .needsAccess
        }
    }
    private var destination = Destination.copyOnly
    private(set) var pendingPaste: Task<Void, Never>?
    private var outside: Any?
    private var closing = false
    private var pending = false
    private var resetNotice: Task<Void, Never>?
    private var input: QueryField { view.input }
    private var query: String { input.editor?.string ?? input.stringValue }

    convenience init(store: PreferenceStore, board: NSPasteboard = .general) {
        self.init(store: store, monitor: ClipMonitor(store: store, board: board))
    }

    init(store: PreferenceStore, monitor: ClipMonitor) {
        self.store = store
        self.monitor = monitor
        super.init()
        panel.contentView = view
        panel.delegate = self
        panel.initialFirstResponder = input
        panel.isExcludedFromWindowsMenu = true
        input.delegate = self
        panel.intercept = { [weak self] in self?.handle($0) ?? false }
        monitor.changed = { [weak self] in self?.changed() }
        monitor.permissionChanged = { [weak self] in
            guard let self, panel.isVisible else { return }
            updateEmptyState()
            footer()
        }
        view.add.handler = { [weak self] in self?.editGroup(nil) }
        view.new.handler = { [weak self] in self?.edit(nil) }
        view.more.handler = { [weak self] in self?.menu() }
        view.selectScope = { [weak self] in self?.changeScope($0) }
        view.moveGroup = { [weak self] id, to in
            guard let self else { return }
            if library.edit({ $0.move(id, to: to) }) { changeScope(.group(id)) }
            else { notice(library.problem) }
        }
        view.groupMenu = { [weak self] in self?.groupMenu($0) ?? NSMenu() }
        view.choose = { [weak self] row, run in
            self?.select(row)
            if run { self?.perform(paste: true) }
        }
        view.context = { [weak self] row, event in self?.select(row); self?.menu(event) }
        view.start.handler = { [weak self] in
            guard let self else { return }
            if !query.isEmpty { clearQuery(); reload() }
            else if historyPrompt { configure() }
            else { edit(nil) }
        }
        view.status.handler = { [weak self] in
            guard let self else { return }
            if pending && !recordingBlocked { reload(keeping: current?.id) } else { configure() }
        }
        view.preview.handler = { [weak self] in self?.preview() }
        view.edit.handler = { [weak self] in self?.edit(self?.current) }
        view.copy.handler = { [weak self] in self?.perform(paste: false) }
        view.paste.handler = { [weak self] in self?.perform(paste: true) }
        view.enablePaste.handler = { [weak self] in self?.explainAutoPaste() }
    }

    func position() {
        let screen = store.value.mouseScreen ? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } : NSScreen.screens.first
        guard let rect = (screen ?? NSScreen.main)?.visibleFrame.insetBy(dx: 10, dy: 10) else { return }
        let w = min(ClipSurface.size.width, rect.width), h = min(ClipSurface.size.height, rect.height)
        panel.setFrame(NSRect(x: rect.midX - w/2, y: rect.minY + (rect.height - h) * 0.62, width: w, height: h).integral, display: false)
        view.layoutSubtreeIfNeeded()
    }

    func show(allowPaste: Bool, initial: ClipScope = .all) {
        show(destination: allowPaste ? .capture(options) : .copyOnly, initial: initial)
    }

    func cancelPendingPaste() {
        pendingPaste?.cancel()
        pendingPaste = nil
    }

    func show(destination: Destination, initial: ClipScope = .all) {
        guard store.value.hasClips else { return }
        if let dialog { dialog.makeKeyAndOrderFront(nil); return }
        cancelPendingPaste()
        self.destination = destination
        monitor.tick()
        position()
        library.refresh(options)
        scope = scopes.contains(initial) ? initial : .all
        panel.title = store.value.clipTitle
        input.placeholderString = L.text("clipController.search", panel.title)
        input.setAccessibilityLabel(input.placeholderString)
        view.new.isHidden = !snippetsEnabled
        view.add.isHidden = !snippetsEnabled
        view.showTabs(groups, scope, history: historyEnabled)
        reload()
        panel.makeKeyAndOrderFront(nil)
        focus()
        if let problem = library.problem { notice(problem) }
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.blur()
        }
    }

    func focus() {
        panel.makeFirstResponder(input)
        input.editor?.isAutomaticTextReplacementEnabled = false
        input.editor?.isAutomaticSpellingCorrectionEnabled = false
        input.editor?.insertionPointColor = Style.blue
    }

    func windowDidResignKey(_ notification: Notification) {
        guard dialog == nil, panel.attachedSheet == nil else { return }
        invalidatePasteTarget()
    }

    func invalidatePasteTarget() {
        guard panel.isVisible else { return }
        switch destination {
        case .paste, .chat: break
        default: return
        }
        destination = .invalidated
        footer()
    }

    private func blur() {
        guard panel.isVisible else { return }
        destination = .invalidated
        if dialog == nil && panel.attachedSheet == nil { close(resume: false) }
        else { footer() }
    }

    func close(resume: Bool) {
        guard !closing else { return }
        cancelPendingPaste()
        closing = true
        defer { closing = false }
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        destination = .copyOnly
        dialog?.onResignKey = nil
        dialog?.completion = nil
        dialog?.end(false)
        dialog = nil
        presentedHistory = nil
        (panel.attachedSheet as? NSSavePanel)?.cancel(nil)
        panel.orderOut(nil)
        panel.makeFirstResponder(nil)
        input.stringValue = ""
        rows = []
        selected = nil
        view.show([], selected: nil)
        resetNotice?.cancel()
        view.notice.isHidden = true
        onClose?(resume)
    }

    func controlTextDidChange(_ notification: Notification) {
        if !input.isComposing { reload() }
    }

    func clearQuery() {
        input.stringValue = ""
        input.editor?.string = ""
    }

    func changeScope(_ value: ClipScope) {
        guard !input.isComposing else { return }
        guard scopes.contains(value) else { return }
        scope = value
        view.showTabs(groups, scope, history: historyEnabled)
        reload()
        focus()
    }

    private func changed() {
        guard panel.isVisible else { return }
        if let problem = library.problem { notice(problem); return }
        let live = Set(library.history.map(\.id))
        if let presentedHistory, !live.contains(presentedHistory) {
            dialog?.end(false)
            notice(L.text("clipController.thisItemExpiredOrWas"))
        }
        if rows.contains(where: { !$0.isSnippet && !live.contains($0.id) }) {
            reload(keeping: current?.id, selectFirst: false)
        } else {
            pending = true
            footer()
        }
    }

    func reload(keeping id: UUID? = nil, selectFirst: Bool = true) {
        pending = false
        rows = library.rows(scope, search: query)
        selected = rows.firstIndex { $0.id == id } ?? (selectFirst ? rows.indices.first : nil)
        view.show(rows, selected: selected)
        updateEmptyState()
        footer()
    }

    private func updateEmptyState() {
        let history = historyPrompt
        if !query.isEmpty {
            view.empty.stringValue = L.text("clipController.noMatches")
            view.hint.stringValue = L.text("clipController.tryAnotherSearchOrSwitch")
            view.start.title = L.text("clipController.clearSearch")
        } else if history {
            view.empty.stringValue = options.recording ? L.text("clipController.nothingCopiedYet") : L.text("clipController.clipboardHistoryIsOff")
            view.hint.stringValue = options.recording ? L.text("clipController.theNextTextLinkOr") : L.text("clipController.onlyNewCopiesAreRecorded")
            view.start.title = options.recording ? L.text("clipController.historySettings") : L.text("clipController.enableHistory")
            if recordingBlocked {
                view.empty.stringValue = L.text("clipController.backgroundClipboardAccessRequired")
                view.hint.stringValue = permissionHint
            }
        } else {
            view.empty.stringValue = L.text("clipController.noSnippetsYet")
            view.hint.stringValue = historyEnabled ? L.text("clipController.createASnippetOrPress") : L.text("clipController.pressNToCreateA")
            view.start.title = L.text("clipController.newSnippetN")
        }
        view.start.setAccessibilityLabel(view.start.title)
    }

    func select(_ index: Int) {
        guard rows.indices.contains(index), !input.isComposing else { return }
        selected = index
        view.select(index)
        focus()
        footer()
    }

    func notice(_ text: String?) {
        guard let text else { return }
        resetNotice?.cancel()
        view.notice.stringValue = text
        view.notice.isHidden = false
        footer()
        resetNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            view.notice.isHidden = true
            footer()
        }
    }

    private func footer() {
        let blocked = recordingBlocked
        let recording = L.text(options.filtersCopies ? "clipController.recording" : "clipController.unfiltered")
        let state = options.recording ? (blocked ? L.text("clipController.needsAccess") : recording) : L.text("clipController.paused")
        view.status.title = pending && !blocked ? L.text("clipController.updatesR") :
            L.text("clipController.items", rows.count, historyEnabled ? state : L.text("clipController.snippets"))
        view.status.image = blocked ? Style.icon("exclamationmark.triangle", size: 12) : nil
        view.status.imagePosition = blocked ? .imageLeading : .noImage
        view.status.useTint = blocked
        view.status.isEnabled = historyEnabled
        view.status.setAccessibilityLabel(view.status.title)
        view.status.toolTip = blocked ? permissionHint : (historyEnabled ? L.text("clipController.historySettingsLabel") : nil)
        view.status.setAccessibilityHelp(view.status.toolTip)
        view.edit.title = current?.isSnippet == true ? L.text("clipController.editE") : L.text("clipController.saveSnippetS")
        view.edit.setAccessibilityLabel(view.edit.title)
        let copyDefault: Bool
        switch destination {
        case .copyOnly: copyDefault = true
        case .needsAccess, .paste, .chat, .invalidated: copyDefault = false
        }
        view.copy.title = copyDefault ? L.text("clipController.copy") : L.text("clipController.copyC")
        view.copy.currentlySelected = copyDefault
        view.copy.setAccessibilityLabel(view.copy.title)
        view.needsLayout = true
        view.copy.toolTip = copyDefault ? L.text("clipController.copyOnlyAutoPasteRequires") : L.text("clipController.copyOnly")
        view.status.isHidden = !view.notice.isHidden
        let hideActions = current == nil || !view.notice.isHidden
        view.preview.isHidden = hideActions
        view.edit.isHidden = hideActions || !snippetsEnabled
        view.copy.isHidden = hideActions
        view.paste.isHidden = true
        view.enablePaste.isHidden = true
        if case .paste(let target) = destination {
            view.paste.isHidden = hideActions
            view.paste.toolTip = target.isWeChat ? L.text("clipController.weChatWindowHelp") : nil
        } else {
            view.paste.toolTip = nil
        }
        view.paste.setAccessibilityLabel(view.paste.title)
        view.paste.setAccessibilityHelp(view.paste.toolTip)
        if case .chat = destination { view.paste.isHidden = hideActions }
        if case .needsAccess = destination { view.enablePaste.isHidden = hideActions }
    }

    func perform(paste: Bool, rich: Bool = false) {
        guard let clip = current, !input.isComposing, dialog == nil, panel.attachedSheet == nil else { return }
        if library.refresh(options) { reload(keeping: clip.id, selectFirst: false) }
        guard current?.id == clip.id else { notice(L.text("clipController.itemExpiredSelectAnother")); return }
        let target: PasteTarget?
        var inputStamp: PasteTarget.InputStamp?
        switch paste ? destination : .copyOnly {
        case .copyOnly: target = nil
        case .needsAccess:
            explainAutoPaste()
            return
        case .chat(let insert):
            guard panel.isKeyWindow, insert(clip) else {
                notice(L.text("clipController.focusChangedClipboardUnchangedPress"))
                return
            }
            close(resume: true)
            return
        case .paste(let original):
            if original.isWeChat { inputStamp = PasteTarget.InputStamp() }
            if (!original.isWeChat || panel.isKeyWindow) && original.matches(options, panelIsKey: panel.isKeyWindow) {
                target = original
                break
            }
            fallthrough
        case .invalidated:
            destination = .invalidated
            notice(L.text("clipController.focusChangedClipboardUnchangedPress"))
            return
        }
        let board = monitor.board
        guard ClipBoard.write(clip, to: board, rich: rich) else { notice(L.text("clipController.canTWriteToThe")); return }
        let count = board.changeCount
        if case .chat = destination { close(resume: true) }
        else { close(resume: false) }
        guard let target else { return }
        // orderOut returns before the external app necessarily has keyboard focus.
        // Allow the triggering event to finish, then validate and send exactly once.
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        pendingPaste = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            while target.isWeChat && !target.readyForPaste() && ContinuousClock.now < deadline {
                guard target.stillCurrent(board: board, count: count, input: inputStamp) else { break }
                do { try await Task.sleep(for: .milliseconds(15)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            pendingPaste = nil
            let ready = ContinuousClock.now < deadline && target.readyForPaste() &&
                target.stillCurrent(board: board, count: count, input: inputStamp)
            let result = ready ? target.paste(options, board: board, count: count, input: inputStamp, deadline: deadline) : .cancelled
            switch result {
            case .requested: break
            case .cancelled: ActionReceipt.show(L.text("clipController.copiedTheTargetOrContent"))
            case .unconfirmed: ActionReceipt.show(L.text("clipController.pasteUnconfirmed"))
            }
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard dialog == nil, panel.attachedSheet == nil, !input.isComposing else { return false }
        let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let key = event.keyCode
        if event.isARepeat && [36, 76, 53, 49].contains(key) { return true }
        if mods == .command {
            switch key {
            case 8:
                if input.selection.length > 0 {
                    _ = ClipBoard.copy((query as NSString).substring(with: input.selection), to: monitor.board)
                } else { perform(paste: false) }
            case 45: edit(nil)
            case 1: if let current, !current.isSnippet { edit(current) }
            case 14: if let current, current.isSnippet { edit(current) }
            case 16: preview()
            case 15: reload(keeping: current?.id)
            case 51: if query.isEmpty { delete() } else { return false }
            case 13: close(resume: true)
            default: return false
            }
            return true
        }
        if key == 48, mods.subtracting(.shift) == (store.value.keyboardNavigation ? .control : []) {
            let position = (scopes.firstIndex(of: scope) ?? 0) + (mods.contains(.shift) ? -1 : 1)
            changeScope(scopes[(position + scopes.count) % scopes.count])
            return true
        }
        guard mods.isEmpty else { return false }
        if let button = panel.firstResponder as? NSButton, [36, 76, 49].contains(key) { button.performClick(nil); return true }
        switch key {
        case 53: if !query.isEmpty { clearQuery(); reload() } else { close(resume: true) }
        case 125, 126: select(min(rows.count - 1, max(0, (selected ?? (key == 125 ? -1 : rows.count)) + (key == 125 ? 1 : -1))))
        case 36, 76: perform(paste: true)
        case 49 where query.isEmpty: preview()
        default: return false
        }
        return true
    }
}
