import AppKit

enum CaptureAction: String, CaseIterable {
    case recognize, translate, region, window, full, close, move, rect, ellipse, arrow, pen, text, block, color, undo
    case scroll, gif, pin, save, saveAs, airDrop, copy, minus, plus, done, back, record, pause, resume, stop, replay, retry

    var readsText: Bool { self == .recognize || self == .translate }
    static func textActions(in preferences: Preferences) -> [Self] {
        guard LanguageCommand.scan.allowed(preferences) else { return [] }
        return LanguageCommand.jtfy.allowed(preferences) ? [.recognize, .translate] : [.recognize]
    }

    var label: String { L.text("capture.\(rawValue)") }
    var symbol: String {
        switch self {
        case .recognize: "text.viewfinder"
        case .translate: "character.bubble"
        case .region: "viewfinder"
        case .window: "macwindow"
        case .full: "display"
        case .close: "xmark"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .rect: "rectangle"
        case .ellipse: "oval"
        case .arrow: "arrow.up.right"
        case .pen: "pencil"
        case .text: "textformat"
        case .block: "rectangle.slash"
        case .color: "circle.fill"
        case .undo: "arrow.uturn.backward"
        case .scroll: "arrow.up.and.down.square"
        case .gif: "video"
        case .pin: "pin"
        case .save: "square.and.arrow.down"
        case .saveAs: "square.and.arrow.down.on.square"
        case .airDrop: "square.and.arrow.up"
        case .copy: "doc.on.doc"
        case .minus: "minus"
        case .plus: "plus"
        case .done: "checkmark"
        case .back: "chevron.left"
        case .record: "record.circle"
        case .pause: "pause.fill"
        case .replay, .resume: "play.fill"
        case .stop: "stop.fill"
        case .retry: "arrow.clockwise"
        }
    }
    var hint: String {
        switch self {
        case .close: label + " · Esc"
        case .save: label + " · ⌘S"
        case .saveAs: label + " · ⇧⌘S"
        case .pin: label + " · ⌘P"
        case .undo: label + " · ⌘Z"
        case .copy: label + " · ⌘C"
        default: label
        }
    }
    static func shortcut(_ event: NSEvent) -> Self? {
        shortcut(character: event.charactersIgnoringModifiers?.lowercased(), flags: event.modifierFlags)
    }
    static func shortcut(character: String?, flags: NSEvent.ModifierFlags) -> Self? {
        let flags = flags.intersection([.command, .shift, .control, .option])
        if flags == [.command, .shift], character == "s" { return .saveAs }
        guard flags == .command, let character else { return nil }
        return ["s": .save, "c": .copy, "p": .pin, "z": .undo][character]
    }
}

final class CapturePanel: KeyPanel {
    var coversDisplay = false
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // The frozen display includes the menu bar and Dock. Moving the overlay
        // into the visible frame would offset the selection from its source.
        coversDisplay ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted { refreshTarget() }
        return accepted
    }
    override func becomeKey() { super.becomeKey(); refreshTarget() }
    override func resignKey() { super.resignKey(); refreshTarget() }
    func refreshTarget() {
        func update(_ view: NSView) {
            if let bar = view as? CaptureBar { bar.updateTarget(); return }
            view.subviews.forEach { update($0) }
        }
        if let contentView { update(contentView) }
    }
}

private final class CaptureButton: Button {
    var recordingAction = false
    override func updateStyle() {
        super.updateStyle()
        if prominent { contentTintColor = .white }
        else if currentlySelected { contentTintColor = .labelColor }
    }
    override func drawButton(_ dirtyRect: NSRect) {
        guard recordingAction else { super.drawButton(dirtyRect); return }
        (isEnabled ? NSColor.systemRed : NSColor.disabledControlTextColor).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Style.selectionRadius, yRadius: Style.selectionRadius).fill()
        cell?.drawInterior(withFrame: bounds, in: self)
    }
}

/// The bar uses the same button and keyboard highlight as the launcher.
final class CaptureBar: Canvas {
    // The service icon is a full-color app tile. Use a template matching the
    // other toolbar glyphs on systems without an AirDrop symbol.
    private static let airDropIcon: NSImage = {
        if let symbol = NSImage(systemSymbolName: "airdrop", accessibilityDescription: nil) {
            return symbol.withSymbolConfiguration(.init(pointSize: 16, weight: .medium)) ?? symbol
        }
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            for radius: CGFloat in [2.3, 5, 7.7] {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: CGPoint(x: 9, y: 9.5), radius: radius, startAngle: -42, endAngle: 222)
                arc.lineCapStyle = .round; arc.lineWidth = 1.35; arc.stroke()
            }
            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: 9, y: 8)); arrow.line(to: CGPoint(x: 5, y: 1))
            arrow.line(to: CGPoint(x: 13, y: 1)); arrow.close(); arrow.fill()
            return true
        }
        icon.isTemplate = true
        return icon
    }()

    private let content = Canvas()
    private(set) var buttons: [CaptureAction: Button] = [:]
    var perform: ((CaptureAction) -> Void)?
    private var offset: CGFloat = 6
    private var row: CGFloat = 6
    private var widest: CGFloat = 0
    private var pendingDivider = false
    private let limit: CGFloat
    var compact = false
    private var material: NSView?

    init(limit: CGFloat = .greatestFiniteMagnitude) {
        self.limit = limit
        super.init(frame: .zero)
        radius = 16
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: .zero)
            glass.cornerRadius = radius
            glass.style = .regular
            #if canImport(AppKit, _version: 2700)
            if #available(macOS 27, *) { glass.effectIsInteractive = true }
            #endif
            material = glass
        }
        #endif
        if material == nil {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.state = .active
            blur.blendingMode = .withinWindow
            material = blur
        }
        if let material { addSubview(material) }
        addSubview(content)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func refresh() {
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        material?.isHidden = solid
        // Supply a readable base even when AppKit suspends glass compositing.
        fill = solid ? .windowBackgroundColor : NSColor(name: nil) { _ in
            NSColor.windowBackgroundColor.withAlphaComponent(0.91)
        }
    }

    func add(_ view: NSView, width: CGFloat, height: CGFloat = 36) {
        let gap: CGFloat = limit < 440 ? 0 : 2
        let separator: CGFloat = pendingDivider ? 7 + gap : 0
        if offset > 6 && offset + separator + width + 6 > limit {
            offset = 6; row += 38
        } else if pendingDivider {
            let line = Line()
            content.addSubview(line)
            line.place(offset + 3, row + 8, 1, 20)
            offset += separator
        }
        pendingDivider = false
        content.addSubview(view)
        let height = view is NSTextField ? min(height, 20) : height
        view.place(offset, row + (36 - height) / 2, width, height)
        widest = max(widest, offset + width + 6)
        offset += width + gap
        setFrameSize(NSSize(width: widest, height: row + 42))
        material?.frame = bounds
        content.frame = bounds
    }
    // Wait for the next control's actual width. A row break replaces the divider.
    func divider() { pendingDivider = true }
    func updateTarget() {
        for (id, button) in buttons where button.prominent {
            let focus = window?.firstResponder
            let accepts = window?.isKeyWindow == true && button.isEnabled &&
                (focus === button || (!(focus is NSControl) && !(focus is NSTextView)))
            button.title = id.label + (accepts ? " ↩" : "")
        }
    }
    @discardableResult
    func action(_ id: CaptureAction, title: Bool = false, selected: Bool = false, primary: Bool = false) -> Button {
        let text = title ? id.label + (primary ? " ↩" : "") : ""
        let button = CaptureButton(text, icon: id.symbol, hint: id.hint, size: 16) { [weak self] in self?.perform?(id) }
        if id == .airDrop { button.image = Self.airDropIcon }
        button.recordingAction = id == .record || id == .stop
        button.plainColor = id == .record || id == .stop ? .systemRed : .labelColor
        button.currentlySelected = selected || primary
        button.prominent = primary
        if primary { button.contentTintColor = Style.selectedText }
        if selected { button.setAccessibilityValue(L.text("capture.selected")) }
        buttons[id] = button
        let width = (text as NSString).size(withAttributes: [.font: button.font!]).width
        add(button, width: title ? ceil(width) + (compact ? 32 : 42) : (compact ? 30 : 36))
        return button
    }
    func placeCentered(in parent: NSView, y: CGFloat) {
        parent.addSubview(self)
        setFrameOrigin(NSPoint(x: floor((parent.bounds.width - frame.width) / 2), y: y))
        if window != nil { updateTarget() }
    }
}

struct CaptureMark {
    var action: CaptureAction
    var color: NSColor
    var points: [CGPoint]
    var text = ""

    @MainActor func draw() {
        guard let a = points.first, let b = points.last else { return }
        let rect = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
        color.set()
        let path = NSBezierPath()
        path.lineWidth = 3
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        switch action {
        case .block:
            NSColor.black.setFill()
            rect.integral.fill()
        case .rect: path.appendRect(rect)
        case .ellipse: path.appendOval(in: rect)
        case .pen:
            path.move(to: a)
            for point in points.dropFirst() { path.line(to: point) }
        case .arrow:
            path.move(to: a); path.line(to: b)
            let angle = atan2(b.y - a.y, b.x - a.x)
            for direction in [angle - 0.5, angle + 0.5] {
                path.move(to: b)
                path.line(to: CGPoint(x: b.x - cos(direction) * 14, y: b.y - sin(direction) * 14))
            }
        case .text: (text as NSString).draw(at: a, withAttributes: [.foregroundColor: color, .font: NSFont.boldSystemFont(ofSize: 20)])
        default: break
        }
        path.stroke()
    }
}

/// Render into a fresh bitmap so no surrounding pixels, annotations or undo data survive export.
@MainActor enum CaptureRender {
    static func pixels(_ selection: CGRect, in bounds: CGRect, image: CGImage) -> CGRect {
        let scale = CGAffineTransform(scaleX: CGFloat(image.width) / bounds.width, y: CGFloat(image.height) / bounds.height)
        return selection.intersection(bounds).applying(scale).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    static func flatten(_ image: CGImage, bounds: CGRect, selection: CGRect, marks: [CaptureMark]) -> CGImage? {
        let rect = pixels(selection, in: bounds, image: image)
        guard !rect.isEmpty, let crop = image.cropping(to: rect),
              let cg = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        cg.draw(crop, in: CGRect(origin: .zero, size: rect.size))
        cg.translateBy(x: -rect.minX, y: rect.maxY)
        cg.scaleBy(x: CGFloat(image.width) / bounds.width, y: -CGFloat(image.height) / bounds.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        for mark in marks { mark.draw() }
        NSGraphicsContext.restoreGraphicsState()
        return cg.makeImage()
    }
}
