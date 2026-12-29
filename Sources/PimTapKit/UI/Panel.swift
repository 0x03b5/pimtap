import AppKit

class KeyPanel: NSPanel {
    var intercept: ((NSEvent) -> Bool)?
    var flags: ((NSEvent.ModifierFlags) -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown && event.modifierFlags.contains(.command), intercept?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { flags?(event.modifierFlags) }
        if event.type == .keyDown, intercept?(event) == true { return }
        super.sendEvent(event)
    }

    init(title: String, size: NSSize, floating: Bool = false) {
        let style: StyleMask = floating ? [.borderless, .nonactivatingPanel] : [.titled, .closable, .nonactivatingPanel]
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        level = .floating
        // Screenshots must preserve the visible page, including when the overlay takes focus.
        sharingType = .readOnly
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        worksWhenModal = true
        isFloatingPanel = true
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hasShadow = true
        if floating { isOpaque = false; backgroundColor = .clear }
    }

    // Nonactivating chat windows don't always receive the app's Edit menu actions.
    func handleTextShortcut(_ event: NSEvent, pasteImage: () -> Bool = { false }) -> Bool {
        guard let editor = firstResponder as? NSTextView, !editor.hasMarkedText() else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command, .shift], key == "z", editor.isEditable { editor.undoManager?.redo(); return true }
        guard flags == .command else { return false }
        switch key {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "x" where editor.isEditable: editor.cut(nil)
        case "v" where editor.isEditable: if !pasteImage() { editor.paste(nil) }
        case "z" where editor.isEditable: editor.undoManager?.undo()
        default: return false
        }
        return true
    }

    func installMaterial(behind view: NSView) {
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        glass.blendingMode = .behindWindow
        glass.material = .popover
        glass.state = .active
        glass.maskImage = Self.roundedMask()
        glass.wantsLayer = true
        glass.layer?.cornerRadius = Style.panelRadius
        glass.layer?.masksToBounds = true
        contentView = glass
        view.frame = glass.bounds
        view.autoresizingMask = [.width, .height]
        glass.addSubview(view)
    }

    private static func roundedMask() -> NSImage {
        // Only the rounded corners should cut through the effect.
        let radius = Style.panelRadius
        let side = 2 * radius + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        return mask
    }
}

#if !PIMTAP_PLUGIN
final class QueryField: NSTextField {
    var didClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { didClick?(); super.mouseDown(with: event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var editor: NSTextView? { currentEditor() as? NSTextView }
    var isComposing: Bool { editor?.hasMarkedText() == true }
    var selection: NSRange { editor?.selectedRange() ?? NSRange(location: 0, length: 0) }

    init() {
        super.init(frame: .zero)
        placeholderString = L.text("panel.searchAppsFilesOrThe")
        isBordered = false
        drawsBackground = false
        isEditable = true
        isSelectable = true
        usesSingleLineMode = true
        cell?.isScrollable = true
        font = .systemFont(ofSize: 25, weight: .regular)
        focusRingType = .none
        setAccessibilityLabel(L.text("panel.searchAppsFilesOrThe"))
        allowsEditingTextAttributes = false
        maximumNumberOfLines = 1
        lineBreakMode = .byClipping
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class SearchPanel: KeyPanel {
    let view = SearchSurface()
    private var visibleSpace = NSRect.zero
    private var anchor: CGFloat = 0
    private var origin: CGFloat = 0
    private var width: CGFloat = 0

    init() {
        super.init(title: "PimTap", size: Style.fullSize, floating: true)
        installMaterial(behind: view)
        initialFirstResponder = view.input
        isMovableByWindowBackground = false
        setAccessibilityLabel(L.text("panel.pimtapSearch"))
    }

    override func becomeKey() {
        super.becomeKey()
        view.updateActionFocus()
    }

    override func resignKey() {
        super.resignKey()
        view.updateActionFocus()
    }

    @discardableResult
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let changed = super.makeFirstResponder(responder)
        if changed { view.updateActionFocus() }
        return changed
    }

    func position(mouseScreen: Bool, expanded: Bool) {
        let screen = mouseScreen ? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } : NSScreen.screens.first
        guard let area = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        visibleSpace = area.insetBy(dx: 10, dy: 10)
        width = min(Style.fullSize.width, visibleSpace.width)
        origin = floor(visibleSpace.midX - width / 2)
        anchor = floor(visibleSpace.maxY - max(0, visibleSpace.height - Style.fullSize.height) * 0.36)
        expand(expanded)
    }

    func expand(_ show: Bool, calculating: Bool = false) {
        guard width > 0 else { return }
        let expandedHeight: CGFloat = calculating ? 346 : Style.fullSize.height
        let height = show ? min(expandedHeight, visibleSpace.height) : Style.headingHeight
        let rect = NSRect(x: origin, y: anchor - height, width: width, height: height)
        view.setExpanded(show)
        if frame != rect { setFrame(rect, display: false, animate: false) }
        contentView?.layoutSubtreeIfNeeded()
    }

    func focus(selectAll: Bool = false) {
        makeKeyAndOrderFront(nil)
        let field = view.input
        if field.editor == nil { makeFirstResponder(field) }
        guard let editor = field.editor else { return }
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.insertionPointColor = Style.blue
        if selectAll { editor.selectAll(nil) }
    }
}
#endif
