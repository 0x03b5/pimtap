import AppKit

final class CaptureCanvas: Canvas, NSTextFieldDelegate {
    private let image: CGImage
    private let background: NSImage
    var windows: [CGRect] = []
    var mode: CaptureAction = .region
    var selection = CGRect.zero { didSet { needsDisplay = true } }
    var perform: ((CaptureAction) -> Void)?
    var activate: (() -> Void)?
    private var tool: CaptureAction = .move
    private var marks: [CaptureMark] = []
    private var draft: CaptureMark?
    private var anchor = CGPoint.zero
    private var original = CGRect.zero
    private var resizeHandle: Int?
    private var windowIndex = 0
    private var moving = false
    private var editing: NSTextField?
    private var palette: CaptureBar?
    private let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
    private var ink = NSColor.systemRed
    private var top = CaptureBar()
    private var bottom = CaptureBar()
    private let sizeLabel = Style.label(size: 12, weight: .medium, color: .white)
    private let badge = Canvas()
    private var tracking: NSTrackingArea?
    var active = true { didSet { refresh() } }
    var gifSetup = false
    var fps = 15
    override var acceptsFirstResponder: Bool { true }

    init(image: CGImage, size: CGSize) {
        self.image = image
        background = NSImage(cgImage: image, size: size)
        super.init(frame: CGRect(origin: .zero, size: size))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L.text("capture.hint"))
        badge.fill = .black.withAlphaComponent(0.84)
        badge.radius = 7
        badge.addSubview(sizeLabel)
        addSubview(badge)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        let focused = (top.buttons.merging(bottom.buttons) { a,_ in a }).first { $0.value === window?.firstResponder && $0.value.showsFocusMark }?.key
        top.removeFromSuperview(); bottom.removeFromSuperview(); palette?.removeFromSuperview(); palette = nil
        top = CaptureBar(limit: bounds.width - 16)
        bottom = CaptureBar(limit: bounds.width - 16)
        top.perform = { [weak self] in self?.choose($0) }
        bottom.perform = top.perform
        let inset = max(16, (window?.screen?.safeAreaInsets.top ?? 0) + 6)
        if gifSetup {
            top.add(Style.label("GIF", size: 13, weight: .semibold), width: 36)
            let rates = NSPopUpButton()
            rates.addItems(withTitles: [10, 15, 24].map { L.text("capture.fps", $0) })
            rates.selectItem(at: [10,15,24].firstIndex(of: fps) ?? 1)
            rates.target = self; rates.action = #selector(rateChanged)
            rates.setAccessibilityLabel(L.text("capture.rate"))
            top.add(rates, width: 108)
            bottom.action(.record, title: true, primary: true)
        } else {
            for id: CaptureAction in [.region, .window, .full] { top.action(id, title: true, selected: mode == id) }
            for id: CaptureAction in [.move, .rect, .ellipse, .arrow, .pen, .text, .block] { bottom.action(id, selected: tool == id) }
            bottom.action(.color).plainColor = ink
            bottom.action(.undo).isEnabled = !marks.isEmpty
            bottom.divider()
            bottom.action(.scroll).isEnabled = marks.isEmpty
            bottom.action(.gif).isEnabled = marks.isEmpty
            bottom.divider()
            bottom.action(.pin, title: true)
            bottom.action(.save); bottom.action(.saveAs)
            bottom.divider()
            bottom.action(.copy, title: true, primary: true)
        }
        top.divider(); top.action(.close)
        top.placeCentered(in: self, y: inset)
        bottom.placeCentered(in: self, y: bounds.height - bottom.frame.height - 20)
        top.isHidden = !active
        bottom.isHidden = !active || selection.isEmpty
        if let focused, let target = top.buttons[focused] ?? bottom.buttons[focused], !target.isHiddenOrHasHiddenAncestor, target.isEnabled {
            window?.makeFirstResponder(target); target.indicateKeyboardFocus()
        }
        badge.isHidden = !active || selection.isEmpty
        updateBadge()
        needsDisplay = true
    }
    @objc private func rateChanged(_ sender: NSPopUpButton) { fps = [10,15,24][sender.indexOfSelectedItem] }

    func choose(_ id: CaptureAction) {
        if editing != nil { endText(commit: true) }
        palette?.removeFromSuperview(); palette = nil
        switch id {
        case .region, .window, .full:
            guard marks.isEmpty else { NSSound.beep(); return }
            mode = id; tool = .move
            windowIndex = 0
            selection = id == .full ? bounds : id == .window ? windows.first ?? .zero : .zero
        case .move, .rect, .ellipse, .arrow, .pen, .text, .block:
            tool = id == tool ? .move : id
        case .undo: _ = marks.popLast()
        case .color:
            let bar = CaptureBar()
            for (index, color) in colors.enumerated() {
                let button = Button(icon: "circle.fill", hint: L.text("capture.ink\(index)"), size: 17) { [weak self] in
                    guard let self else { return }; ink = color
                    if tool == .move || tool == .block { tool = .arrow }
                    refresh()
                }
                button.plainColor = color
                button.currentlySelected = color == ink
                if button.currentlySelected { button.setAccessibilityValue(L.text("capture.selected")) }
                button.image = Style.icon(color == ink ? "checkmark.circle.fill" : "circle.fill", size: 17)?
                    .withSymbolConfiguration(.init(paletteColors:[color]))
                button.contentTintColor = color
                bar.add(button, width: 30)
            }
            bar.placeCentered(in: self, y: bottom.frame.minY - 56); palette = bar
            return
        case .gif: gifSetup = true; mode = .region; tool = .move
        default: perform?(id); return
        }
        refresh()
    }

    func flattened() -> CGImage? { CaptureRender.flatten(image, bounds: bounds, selection: selection, marks: marks) }
    func key(_ event: NSEvent) -> Bool {
        if editing != nil { return false }
        if event.keyCode == 53 {
            if let palette { palette.removeFromSuperview(); self.palette = nil }
            else if gifSetup { gifSetup = false; refresh() }
            else if tool != .move { tool = .move; refresh() }
            else { choose(.close) }
            return true
        }
        if let id = CaptureAction.shortcut(event),
           !bottom.isHidden, bottom.buttons[id]?.isEnabled == true { choose(id); return true }
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return false }
        if [36,76].contains(event.keyCode) {
            if let button = window?.firstResponder as? NSButton { button.performClick(nil) }
            else if mode == .window && selection.isEmpty { NSSound.beep() }
            else if selection.isEmpty { selection = bounds.insetBy(dx: bounds.width * 0.16, dy: bounds.height * 0.2); mode = .region; refresh() }
            else { choose(gifSetup ? .record : .copy) }
            return true
        }
        if mode == .window, !windows.isEmpty, marks.isEmpty, (123...126).contains(event.keyCode) {
            let step = [123,126].contains(event.keyCode) ? -1 : 1
            windowIndex = (windowIndex + windows.count + step) % windows.count
            selection = windows[windowIndex]; updateBadge(); return true
        }
        if (123...126).contains(event.keyCode), mode == .region, !selection.isEmpty, marks.isEmpty {
            let d: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let next = selection.offsetBy(dx: event.keyCode == 123 ? -d : event.keyCode == 124 ? d : 0,
                                          dy: event.keyCode == 125 ? d : event.keyCode == 126 ? -d : 0)
            selection.origin = CGPoint(x: max(0, min(bounds.width-next.width,next.minX)),
                                       y: max(0, min(bounds.height-next.height,next.minY)))
            updateBadge()
            return true
        }
        return false
    }

    private var handles: [CGPoint] {
        let r = selection
        return [CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.midX,y:r.minY),CGPoint(x:r.maxX,y:r.minY),CGPoint(x:r.maxX,y:r.midY),
                CGPoint(x:r.maxX,y:r.maxY),CGPoint(x:r.midX,y:r.maxY),CGPoint(x:r.minX,y:r.maxY),CGPoint(x:r.minX,y:r.midY)]
    }
    private func updateBadge() {
        badge.isHidden = selection.isEmpty || !active
        guard !badge.isHidden else { return }
        let pixels = CaptureRender.pixels(selection, in: bounds, image: image)
        sizeLabel.stringValue = L.text("capture.dimensions", Int(pixels.width), Int(pixels.height))
        let width = ceil(sizeLabel.intrinsicContentSize.width) + 26
        badge.place(min(selection.minX, bounds.width-width-5), selection.minY > 90 ? selection.minY - 31 : max(70, selection.minY + 6), width, 24)
        sizeLabel.place(8, 3, width - 14, 18)
        setAccessibilityValue(sizeLabel.stringValue)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect,.mouseMoved,.activeAlways], owner: self)
        tracking = area; addTrackingArea(area)
    }
    override func mouseMoved(with event: NSEvent) {
        guard active, mode == .window, tool == .move, marks.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard !top.frame.contains(point), !bottom.frame.contains(point) else { return }
        guard let index = windows.firstIndex(where: { $0.contains(point) }) else { return }
        windowIndex = index
        let rect = windows[index]
        if rect != selection { selection = rect; bottom.isHidden = false; updateBadge() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        activate?()
        if editing != nil { endText(commit: true); return }
        window?.makeFirstResponder(self)
        palette?.removeFromSuperview(); palette = nil
        anchor = convert(event.locationInWindow, from: nil)
        original = selection; moving = false; resizeHandle = nil
        if tool != .move && selection.contains(anchor) {
            draft = CaptureMark(action: tool, color: ink, points: [anchor])
            if tool == .text {
                let field = NSTextField()
                field.placeholderString = CaptureAction.text.label
                field.font = .boldSystemFont(ofSize: 20)
                field.setAccessibilityLabel(CaptureAction.text.label)
                field.delegate = self
                let width = min(200, selection.width)
                anchor = CGPoint(x: min(anchor.x,selection.maxX-width),y:max(selection.minY,min(anchor.y,selection.maxY-28)))
                draft?.points = [anchor]
                field.place(anchor.x, anchor.y, width, 28)
                addSubview(field); editing = field; window?.makeFirstResponder(field)
            }
            return
        }
        guard marks.isEmpty else { NSSound.beep(); return }
        if mode == .window {
            selection = windows.first(where: { $0.contains(anchor) }) ?? .zero
            if !selection.isEmpty { mode = .region }
            refresh(); return
        }
        guard mode == .region else { return }
        if !selection.isEmpty { resizeHandle = handles.firstIndex { hypot(anchor.x-$0.x,anchor.y-$0.y) <= 9 } }
        moving = resizeHandle == nil && selection.contains(anchor)
        if !moving && resizeHandle == nil { selection = .zero }
        top.isHidden = true; bottom.isHidden = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard editing == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        if draft != nil {
            draft?.points.append(CGPoint(x: min(selection.maxX,max(selection.minX,p.x)), y: min(selection.maxY,max(selection.minY,p.y))))
            needsDisplay = true; return
        }
        guard mode == .region, marks.isEmpty, top.isHidden else { return }
        if moving {
            selection.origin = CGPoint(x: min(bounds.width-original.width,max(0,original.minX+p.x-anchor.x)),
                                       y: min(bounds.height-original.height,max(0,original.minY+p.y-anchor.y)))
        } else if let i = resizeHandle {
            let x1 = [0,6,7].contains(i) ? p.x : original.minX, x2 = [2,3,4].contains(i) ? p.x : original.maxX
            let y1 = i <= 2 ? p.y : original.minY, y2 = [4,5,6].contains(i) ? p.y : original.maxY
            selection = CGRect(x:x1,y:y1,width:x2-x1,height:y2-y1).standardized.intersection(bounds)
        } else {
            selection = CGRect(x:anchor.x,y:anchor.y,width:p.x-anchor.x,height:p.y-anchor.y).standardized.intersection(bounds)
        }
        updateBadge()
    }
    override func mouseUp(with event: NSEvent) {
        guard editing == nil else { return }
        if let draft, draft.points.count > 1 { marks.append(draft) }
        draft = nil
        if selection.width < 4 || selection.height < 4 { selection = original }
        refresh()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if command == #selector(cancelOperation(_:)) { endText(commit: false); return true }
        if command == #selector(insertNewline(_:)) { endText(commit: true); return true }
        return false
    }
    private func endText(commit: Bool) {
        if let value = editing?.stringValue, commit, !value.isEmpty, var mark = draft {
            mark.text = value; marks.append(mark)
        }
        editing?.removeFromSuperview(); editing = nil; draft = nil; window?.makeFirstResponder(self); refresh()
    }
    override func draw(_ dirtyRect: NSRect) {
        background.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        let mask = NSBezierPath(rect: bounds)
        if active, !selection.isEmpty { mask.appendRect(selection) }
        mask.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.48).setFill(); mask.fill()
        guard active, !selection.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        selection.clip()
        marks.forEach { $0.draw() }; draft?.draw()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.5).setStroke()
        NSBezierPath(rect: selection.insetBy(dx:-1,dy:-1)).stroke()
        NSColor.white.setStroke(); NSBezierPath(rect: selection).stroke()
        if mode == .region && marks.isEmpty {
            NSColor.white.setFill()
            NSColor.black.withAlphaComponent(0.5).setStroke()
            for point in handles {
                let grip = NSBezierPath(roundedRect: CGRect(x:point.x-4,y:point.y-4,width:8,height:8),xRadius:2,yRadius:2)
                grip.fill(); grip.stroke()
            }
        }
    }
}
