import AppKit
import Quartz
import UniformTypeIdentifiers

final class DialogBadge: Canvas {
    init(image: NSImage?) {
        super.init(frame: .zero)
        let icon = NSImageView()
        icon.image = image
        icon.contentTintColor = .white
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        install(icon)
        icon.place(9, 9, 25, 25)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        Self.drawBackground(in: bounds, radius: 13)
    }

    static func drawBackground(in bounds: NSRect, radius: CGFloat) {
        let base = NSColor.systemBlue
        let top = base.blended(withFraction: 0.24, of: .white) ?? base
        let bottom = base.blended(withFraction: 0.2, of: .black) ?? base
        NSGradient(starting: top, ending: bottom)?.draw(in: NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius), angle: 65)
    }
}

final class DialogButton: Button {
    var framed = false
    var prominenceFollowsFocus = false { didSet { updateStyle() } }
    override var title: String { didSet { setAccessibilityLabel(title) } }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        currentlySelected = true
        return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        currentlySelected = false
        return true
    }
    override func updateStyle() {
        super.updateStyle()
        if prominenceFollowsFocus { prominent = currentlySelected }
        if !framed { font = .systemFont(ofSize: 13, weight: currentlySelected ? .bold : .medium) }
    }

    // Plain dialogs already move the entire highlight with the responder.
    override var showsFocusMark: Bool { framed && currentlySelected }
    override func drawButton(_ dirtyRect: NSRect) {
        guard framed else { super.drawButton(dirtyRect); return }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let primary = prominent && (isEnabled || !contrast)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        let accent = isEnabled ? Style.selected : Style.selected.withAlphaComponent(0.5)
        let fill: NSColor = primary ? accent : .controlBackgroundColor
        let text: NSColor = primary ? Style.selectedText : isEnabled ? .labelColor : .disabledControlTextColor
        fill.setFill()
        shape.fill()
        if isEnabled && (hover || isHighlighted) {
            text.withAlphaComponent(isHighlighted ? 0.18 : 0.08).setFill()
            shape.fill()
        }
        if !primary || contrast {
            (contrast ? NSColor.labelColor : Style.line).setStroke()
            shape.stroke()
        }
        let label = NSAttributedString(string: title, attributes: [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: text])
        label.draw(at: NSPoint(x: floor(bounds.midX - label.size().width / 2), y: floor(bounds.midY - label.size().height / 2)))
    }
}

class Dialog: KeyPanel, NSWindowDelegate {
    let surface: Canvas
    let ok = DialogButton(L.text("dialogs.ok"))
    let cancel = DialogButton(L.text("dialogs.cancel"))
    var completion: ((Bool) -> Void)?
    var handleKey: ((NSEvent) -> Bool)?
    var validate: (() -> Bool)?
    var defaultOK = false
    var onResignKey: (() -> Void)?
    func windowDidResignKey(_ notification: Notification) { onResignKey?() }

    init(_ title: String, size: NSSize, confirm: String? = nil, floating: Bool = false) {
        surface = floating ? FloatingSurface() : Canvas()
        super.init(title: title, size: size, floating: floating)
        delegate = self
        level = .floating
        surface.frame = NSRect(origin: .zero, size: size)
        if floating {
            installMaterial(behind: surface)
            isMovableByWindowBackground = true
            ok.framed = true
            cancel.framed = true
            ok.prominent = true
        } else {
            surface.fill = .windowBackgroundColor
            contentView = surface
        }
        if let confirm {
            ok.title = confirm
            cancel.plainColor = .labelColor
            cancel.soft = true
            ok.useTint = true
            ok.soft = true
            surface.install(cancel, ok)
            if floating {
                let line = Line()
                surface.addSubview(line)
                line.place(22, size.height - 70, size.width - 44, 1)
                layoutFloatingActions()
            } else {
                let width = min(max(108, ceil(ok.intrinsicContentSize.width) + 22), size.width - 134)
                cancel.place(size.width - width - 113, size.height - 51, 82, 32)
                ok.place(size.width - width - 21, size.height - 51, width, 32)
            }
            cancel.handler = { [weak self] in self?.end(false) }
            ok.handler = { [weak self] in self?.end(true) }
        }
        intercept = { [weak self] event in
            guard let self, (firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            if handleKey?(event) == true { return true }
            guard event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else { return false }
            if event.keyCode == 53 { end(false); return true }
            if event.keyCode == 36 || event.keyCode == 76 {
                if !event.isARepeat { end(firstResponder === ok || (defaultOK && firstResponder !== cancel)) }
                return true
            }
            return false
        }
    }
    func layoutFloatingActions() {
        let y = surface.bounds.height - 54
        let width = max(58, ceil(ok.intrinsicContentSize.width) + 28)
        let cancelWidth = max(59, ceil(cancel.intrinsicContentSize.width) + 24)
        ok.place(surface.bounds.width - 22 - width, y, width, 32)
        cancel.place(ok.frame.minX - 9 - cancelWidth, y, cancelWidth, 32)
    }

    func addHeading(image: NSImage?, detail: String, height: CGFloat = 20) {
        let badge = DialogBadge(image: image)
        let heading = Style.label(title, size: 18, weight: .semibold)
        let subtitle = Style.paragraph(detail, color: Style.panelNote)
        surface.install(badge, heading, subtitle)
        badge.place(22, 25, 43, 43)
        heading.place(75, 22, surface.bounds.width - 97, 25)
        subtitle.place(75, 51, surface.bounds.width - 97, height)
    }

    /// These sheets are navigable even if full keyboard access is disabled
    /// in System Settings. Return on a checkbox never closes the sheet.
    func routeReview(_ choices: [Check] = []) {
        handleKey = { [weak self] event in
            guard let self else { return false }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.keyCode
            guard flags.isEmpty || (key == 48 && flags == .shift) else { return false }
            if let choice = firstResponder as? Check, [36, 76, 49].contains(key) {
                if !event.isARepeat { choice.performClick(nil) }
                return true
            }
            if key == 123 || key == 124 {
                makeFirstResponder(key == 124 && ok.isEnabled ? ok : cancel)
                return true
            }
            guard [48, 125, 126].contains(key) else { return false }
            let buttons: [NSButton] = [cancel] + choices + (ok.isEnabled ? [ok] : [])
            let index = buttons.firstIndex { $0 === firstResponder } ?? 0
            let delta = key == 126 || flags == .shift ? -1 : 1
            let next = buttons[(index + delta + buttons.count) % buttons.count]
            makeFirstResponder(next)
            next.scrollToVisible(next.bounds)
            return true
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { end(false); return false }
    func end(_ accepted: Bool) {
        if accepted, validate?() == false { return }
        let callback = completion
        completion = nil
        parent?.removeChildWindow(self)
        orderOut(nil)
        callback?(accepted)
    }

    func note(_ text: String, y: CGFloat, height: CGFloat, size: CGFloat = 13, title: Bool = false) -> NSTextField {
        let label = Style.paragraph(text, size: size, weight: title ? .semibold : .regular, color: title ? .labelColor : .secondaryLabelColor)
        surface.addSubview(label)
        label.place(22, y, surface.bounds.width - 44, height)
        label.toolTip = text
        return label
    }
}

#if !PIMTAP_PLUGIN
final class FileOpenDialog: Dialog, NSMenuDelegate {
    let makeDefault = Check(L.text("dialogs.makeDefault"), value: false) { _ in }
    private let fileType: UTType?
    var requestedDefault: UTType? { makeDefault.state == .on ? fileType : nil }
    private(set) weak var trackingMenu: NSMenu?
    private let onTracking: ((Bool) -> Void)?

    init(file: URL, chooser: NSPopUpButton, onTracking: ((Bool) -> Void)?) {
        self.onTracking = onTracking
        let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType
        fileType = type == .data || type == .item || type == .content ? nil : type
        let path = Style.paragraph(file.path)
        let measured = path.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 436, height: 1000))
        let pathHeight = min(80, max(20, ceil(measured?.height ?? 20)))
        let pickerY = 62 + pathHeight
        super.init(L.text("dialogs.openWith"), size: NSSize(width: 480, height: pickerY + 165), confirm: L.text("actions.open"))
        defaultOK = true
        path.toolTip = file.path
        path.place(22, 48, 436, pathHeight)
        chooser.place(20, pickerY, 440, 34)
        chooser.menu?.delegate = self
        makeDefault.isEnabled = fileType != nil
        makeDefault.place(22, pickerY + 46, 436, 23)
        let detail = fileType == nil ? L.text("dialogs.unknownFileType") : L.text("dialogs.defaultScope")
        makeDefault.setAccessibilityHelp(detail)
        let hint = Style.paragraph(detail, size: 12)
        hint.place(42, pickerY + 72, 416, 36)
        surface.install(path, makeDefault, hint)
    }

    func menuWillOpen(_ menu: NSMenu) {
        trackingMenu = menu
        onTracking?(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        trackingMenu = nil
        onTracking?(false)
    }

    func routeChoice(_ event: NSEvent, chooser: NSPopUpButton) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if firstResponder === makeDefault, flags.isEmpty, [36, 76, 49].contains(event.keyCode) {
            if !event.isARepeat { makeDefault.performClick(nil) }
            return true
        }
        guard event.keyCode == 48, flags.isEmpty || flags == .shift else { return false }
        let controls = [chooser, makeDefault, ok, cancel].filter { $0.isEnabled }
        let index = controls.firstIndex { $0 === firstResponder } ?? 0
        let offset = flags == .shift ? -1 : 1
        makeFirstResponder(controls[(index + offset + controls.count) % controls.count])
        return true
    }
}

extension PimTapController {
    func chooseProjectFolder(using picker: NSOpenPanel = NSOpenPanel()) {
        guard hasSession, !suspended, !executing, !field.isComposing, openDialog == nil,
              let editor = session.scope.projectEditor else { return }
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.canCreateDirectories = false
        picker.message = L.text("dialogs.chooseALocalProjectFolder", editor.title)
        picker.prompt = L.text("dialogs.openProject")
        suspended = true
        openDialog = picker
        let request = sessionID
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, hasSession, sessionID == request, openDialog === picker else { return }
            openDialog = nil
            suspended = false
            render()
            panel.focus()
            if response == .OK, let url = picker.url { openChosenProject(url, in: editor) }
        }
    }

    func present(_ dialog: Dialog, responder: NSResponder? = nil, completion: @escaping (Bool) -> Void) {
        guard openDialog == nil else { return }
        suspended = true
        openDialog = dialog
        session.results.freeze()
        panel.addChildWindow(dialog, ordered: .above)
        let proposed = NSRect(x: panel.frame.midX - dialog.frame.width / 2, y: panel.frame.midY - dialog.frame.height / 2,
                              width: dialog.frame.width, height: dialog.frame.height)
        dialog.setFrameOrigin(dialog.constrainFrameRect(proposed, to: panel.screen).origin)
        dialog.completion = { [weak self] accepted in
            guard let self else { return }
            openDialog = nil
            suspended = false
            guard hasSession else { completion(false); return }
            panel.focus()
            completion(accepted)
            render()
        }
        dialog.makeKeyAndOrderFront(nil)
        dialog.makeFirstResponder(responder ?? dialog.cancel)
    }

    func editAlias(_ item: Item) {
        guard canSave(item) else { return }
        let editor = AliasEditor(item, store: store) { [weak self] in
            guard let self else { return false }
            if let disk = item.object.local { return isCurrent(disk) }
            return item.kind == .bookmark && session.bookmarks.contains { $0.object == item.object }
        }
        present(editor.dialog, responder: editor.input) { [weak self] saved in
            if saved { self?.view.notice(L.text("dialogs.aliasUpdated")) }
        }
        editor.input.selectText(nil)
    }

    func confirm(_ title: String, detail: String, button: String, completion: @escaping () -> Void) {
        let dialog = Dialog(title, size: NSSize(width: 500, height: 282), confirm: button)
        let scroller = NSScrollView(frame: NSRect(x: 20, y: 15, width: 460, height: 198))
        scroller.hasVerticalScroller = true
        scroller.drawsBackground = false
        let text = Style.paragraph(detail, size: 14, color: .labelColor)
        let size = text.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 440, height: 50000)) ?? .zero
        text.place(0, 0, 440, max(196, size.height + 5))
        let document = Canvas(frame: text.frame)
        document.addSubview(text)
        scroller.documentView = document
        dialog.surface.addSubview(scroller)
        dialog.cancel.currentlySelected = true
        dialog.handleKey = { [weak dialog] event in
            guard let dialog, [48, 123, 124].contains(event.keyCode) else { return false }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            guard modifiers.isEmpty || (event.keyCode == 48 && modifiers == .shift) else { return true }
            let chooseOK = dialog.firstResponder !== dialog.ok
            dialog.ok.currentlySelected = chooseOK
            dialog.cancel.currentlySelected = !chooseOK
            dialog.makeFirstResponder(chooseOK ? dialog.ok : dialog.cancel)
            dialog.defaultOK = chooseOK
            return true
        }
        present(dialog) { if $0 { completion() } }
    }

    func inspect(_ file: DiskObject) {
        guard let current = session.filePolicy.verifiedFile(file), current.isSafeToOpen, current.kind == .file else {
            view.notice(L.text("dialogs.previewUnavailableForThisFile"))
            return
        }
        let area = panel.screen?.visibleFrame.size ?? Style.fullSize
        let size = NSSize(width: min(area.width - 40, 820), height: min(area.height - 70, 580))
        let dialog = Dialog(file.title, size: size)
        guard let quickLook = QLPreviewView(frame: NSRect(origin: .zero, size: size), style: .normal) else {
            view.notice(L.text("dialogs.quickLookUnavailable"))
            return
        }
        dialog.surface.addSubview(quickLook)
        quickLook.previewItem = current.url as NSURL
        dialog.handleKey = { [weak dialog] event in
            guard event.keyCode == 49 && event.modifierFlags.intersection([.command, .control, .shift, .option]).isEmpty else { return false }
            dialog?.end(false)
            return true
        }
        present(dialog, responder: quickLook) { _ in quickLook.close() }
    }

    // Never read additional histories to build this chooser. Only editors in
    // the current snapshot can receive the “recently used” hint.
    func alternateEditors(for folder: DiskObject, excluding original: DiskObject?) -> [DiskObject] {
        guard folder.kind == .folder else { return [] }
        let recent = session.projects.snapshot.items.compactMap(\.object.project)
            .filter { $0.target.id == folder.id }.map(\.editor.app.id)
        let policy = preferences.applicationPolicy.verified()
        return ProjectProvider.installedEditors(in: session.applications).filter {
            $0.id != original?.id && policy.allowed($0.url) && $0.refreshed() != nil
        }.sorted { lhs, rhs in
            let a = recent.firstIndex(of: lhs.id) ?? Int.max
            let b = recent.firstIndex(of: rhs.id) ?? Int.max
            return a == b ? lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending : a < b
        }
    }

    func editorDialog(for folder: DiskObject, editors: [DiskObject], switching: Bool,
                      select: @escaping (DiskObject) -> Void) -> Dialog {
        let recent = Set(session.projects.snapshot.items.compactMap(\.object.project)
            .filter { $0.target.id == folder.id }.map(\.editor.app.id))
        let title = switching ? L.text("dialogs.openInAnotherEditor") : L.text("dialogs.openFolderInEditor")
        let height = CGFloat(54 * min(6, editors.count))
        let dialog = Dialog(title, size: NSSize(width: 550, height: 145 + height))
        _ = dialog.note(title, y: 13, height: 28, size: 18, title: true)
        let path = Style.label((folder.url.path as NSString).abbreviatingWithTildeInPath, size: 13,
                               color: Style.muted, truncate: .byTruncatingMiddle)
        path.toolTip = folder.url.path
        dialog.surface.addSubview(path)
        path.place(22, 46, 506, 23)
        let scroll = NSScrollView(frame: NSRect(x: 12, y: 77, width: 526, height: height))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        let rows = Canvas(frame: NSRect(x: 0, y: 0, width: 526, height: CGFloat(54 * editors.count)))
        for (index, editor) in editors.enumerated() {
            let button = GuideButton(editor.title, detail: (editor.url.path as NSString).abbreviatingWithTildeInPath,
                                     trailing: recent.contains(editor.id) ? L.text("dialogs.recentlyUsed") : "", image: Icons.shared.image(for: editor))
            button.handler = { [weak dialog] in select(editor); dialog?.end(true) }
            rows.addSubview(button)
            button.place(0, CGFloat(index * 54), 518, 52)
        }
        scroll.documentView = rows
        dialog.surface.addSubview(scroll)
        _ = dialog.note(L.text("dialogs.selectReturnOpensOnceWith"), y: height + 97, height: 23)
        dialog.surface.addSubview(dialog.cancel)
        dialog.cancel.place(444, height + 93, 82, 32)
        dialog.cancel.soft = true
        dialog.cancel.handler = { [weak dialog] in dialog?.end(false) }
        dialog.routeChoices(in: rows, includeCancel: true)
        return dialog
    }

    func openWith(_ item: Item) {
        let project = item.object.project
        guard let url = project?.target.url ?? item.object.local?.url ?? item.object.webAddress?.url else { return }
        if let disk = item.object.local, !isCurrent(disk) { view.notice(L.text("dialogs.targetChangedSelectAgain")); return }
        let folder = project?.target ?? (item.kind == .folder ? item.object.local : nil)
        let list = folder.map { alternateEditors(for: $0, excluding: project?.editor.app) }
            ?? (item.object.webAddress == nil ? Self.handlers(url) : WebBrowsers.ordered(WebBrowsers.installed(), preferredID: preferences.webBrowserID))
        guard !list.isEmpty else { view.notice(folder == nil ? L.text("dialogs.noSuitableAppsFound") : L.text("dialogs.noOtherCompatibleEditorsFound")); return }
        if let folder {
            var chosen: DiskObject?
            let dialog = editorDialog(for: folder, editors: list, switching: project != nil) { chosen = $0 }
            present(dialog) { [weak self] accepted in
                if accepted, let chosen { self?.execute(item, action: .open, chosen: chosen) }
            }
            return
        }
        let chooser = NSPopUpButton(frame: NSRect(x: 20, y: 115, width: 440, height: 34))
        for handler in list {
            let entry = NSMenuItem(title: handler.title + "  ·  " + handler.url.path, action: nil, keyEquivalent: "")
            chooser.menu?.addItem(entry)
        }
        chooser.selectItem(at: 0)
        let dialog: Dialog
        if item.kind == .file {
            dialog = FileOpenDialog(file: url, chooser: chooser, onTracking: onAppMenuTracking)
        } else {
            dialog = Dialog(L.text("dialogs.openOnce"), size: NSSize(width: 480, height: 280), confirm: L.text("actions.open"))
            _ = dialog.note(item.object.webAddress?.original ?? "", y: 48, height: 62)
            _ = dialog.note(L.text("dialogs.appliesOnlyThisTimeYour"), y: 165, height: 44)
        }
        let name = dialog.note(item.title, y: 17, height: 25, size: 17, title: true)
        name.lineBreakMode = .byTruncatingMiddle
        chooser.setAccessibilityLabel(dialog.title)
        dialog.surface.addSubview(chooser)
        dialog.handleKey = { [weak dialog] event in
            if let file = dialog as? FileOpenDialog, file.routeChoice(event, chooser: chooser) { return true }
            guard event.keyCode == 125 || event.keyCode == 126 else { return false }
            guard event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else { return true }
            let next = chooser.indexOfSelectedItem + (event.keyCode == 125 ? 1 : -1)
            chooser.selectItem(at: min(max(0, next), list.count - 1))
            dialog?.defaultOK = true
            dialog?.makeFirstResponder(chooser)
            return true
        }
        present(dialog, responder: dialog.defaultOK ? chooser : dialog.cancel) { [weak self, weak dialog] ok in
            guard ok, let app = list[safe: chooser.indexOfSelectedItem] else { return }
            self?.execute(item, action: .open, chosen: app, defaultFor: (dialog as? FileOpenDialog)?.requestedDefault)
        }
    }

    static func handlers(_ url: URL) -> [DiskObject] {
        let workspace = NSWorkspace.shared
        let all = workspace.urlsForApplications(toOpen: url)
        let first = workspace.urlForApplication(toOpen: url)
        var seen = Set<String>()
        return ([first].compactMap { $0 } + all).compactMap { url in
            guard let app = AppCatalog.application(at: url)?.object.local, seen.insert(app.id).inserted else { return nil }
            return app
        }
    }
}
#endif
