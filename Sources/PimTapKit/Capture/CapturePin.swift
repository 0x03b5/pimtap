import AppKit

final class CapturePin: Canvas {
    let panel: KeyPanel
    var perform: ((CaptureAction) -> Void)?
    private let image: NSImage
    private let initial: CGSize
    private var zoom: CGFloat = 1
    private let ratio = Style.label(size: 12)
    private let bar: CaptureBar
    private var toolbarSpace: CGFloat { bar.frame.height + 10 }
    private var imageCenter: CGPoint {
        CGPoint(x: panel.frame.midX, y: panel.frame.midY + toolbarSpace / 2)
    }
    private let slider = NSSlider()
    private var imageRect = CGRect.zero

    init(image: CGImage, frame: CGRect) {
        let visible = NSScreen.screens.first(where: { $0.frame.intersects(frame) })?.visibleFrame ?? frame
        bar = CaptureBar(limit: visible.width)
        let scale = min(frame.width / CGFloat(image.width), (visible.width - 32) / CGFloat(image.width),
                        max(100, visible.height - 58 - 40) / CGFloat(image.height))
        initial = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        self.image = NSImage(cgImage: image, size: initial)
        panel = KeyPanel(title: CaptureAction.pin.label, size: initial, floating: true)
        super.init(frame: CGRect(origin: .zero, size: initial))
        panel.contentView = self
        panel.level = .floating
        panel.intercept = { [weak self] event in self?.key(event) ?? false }
        bar.perform = { [weak self] in self?.choose($0) }
        bar.action(.minus); ratio.alignment = .center; bar.add(ratio, width: 50); bar.action(.plus)
        bar.divider()
        bar.add(Style.label(L.text("capture.opacity"), size: 12), width: 62)
        slider.minValue = 0.25; slider.maxValue = 1; slider.doubleValue = 1
        slider.setAccessibilityLabel(L.text("capture.opacity")); slider.target = self; slider.action = #selector(opacity)
        bar.add(slider, width: 86)
        bar.divider(); bar.action(.save); bar.action(.saveAs); bar.action(.airDrop); bar.action(.copy, title: true)
        bar.divider(); bar.action(.close)
        update(center: CGPoint(x:frame.midX, y:frame.midY), visible: visible)
        setAccessibilityLabel(L.text("capture.pinHint"))
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show() { panel.makeKeyAndOrderFront(nil) }
    func close() { panel.orderOut(nil); panel.contentView = nil }
    @objc private func opacity() { needsDisplay = true }
    static func maximumZoom(initial: CGSize, visible: CGSize, toolbarSpace: CGFloat = 58) -> CGFloat {
        min(3, max(1, visible.width) / initial.width, max(1, visible.height - toolbarSpace) / initial.height)
    }
    private func update(center: CGPoint, visible: CGRect) {
        let maximum = Self.maximumZoom(initial: initial, visible: visible.size, toolbarSpace: toolbarSpace)
        zoom = min(maximum, zoom)
        bar.buttons[.plus]?.isEnabled = zoom < maximum
        bar.buttons[.minus]?.isEnabled = zoom > 0.25
        let size = CGSize(width: initial.width * zoom, height: initial.height * zoom)
        let w = max(bar.frame.width, size.width), h = size.height + toolbarSpace
        let origin = CGPoint(x: max(visible.minX,min(center.x-w/2,visible.maxX-w)),
                             y: max(visible.minY, min(center.y - size.height / 2 - toolbarSpace, visible.maxY - h)))
        panel.setFrame(CGRect(origin: origin, size: CGSize(width:w,height:h)), display: true)
        imageRect = CGRect(x:(w-size.width)/2,y:0,width:size.width,height:size.height)
        ratio.stringValue = Double(zoom).formatted(.percent.precision(.fractionLength(0)).locale(L.locale))
        bar.placeCentered(in: self, y: h - bar.frame.height)
        needsDisplay = true
    }
    private func choose(_ action: CaptureAction) {
        switch action {
        case .minus, .plus, .retry:
            guard let screen = panel.screen else { return }
            zoom = action == .retry ? 1 : min(3,max(0.25,zoom + (action == .plus ? 0.1 : -0.1)))
            update(center: imageCenter, visible: screen.visibleFrame)
        default: perform?(action)
        }
    }
    private func key(_ e: NSEvent) -> Bool {
        if e.keyCode == 53 { choose(.close); return true }
        if [36,76].contains(e.keyCode), let button = panel.firstResponder as? NSButton { button.performClick(nil); return true }
        if e.modifierFlags.intersection([.command,.option,.control]) == .command {
            switch e.charactersIgnoringModifiers {
            case "=", "+": choose(.plus); return true
            case "-": choose(.minus); return true
            case "0": choose(.retry); return true
            default: break
            }
        }
        if (123...126).contains(e.keyCode), !(panel.firstResponder is NSSlider), let screen = panel.screen {
            let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            let dx = e.keyCode == 123 ? -step : e.keyCode == 124 ? step : 0
            let dy = e.keyCode == 125 ? -step : e.keyCode == 126 ? step : 0
            update(center: CGPoint(x: imageCenter.x + dx, y: imageCenter.y + dy), visible: screen.visibleFrame)
            return true
        }
        if let action = CaptureAction.shortcut(e), bar.buttons[action] != nil {
            choose(action); return true
        }
        return false
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { choose(.retry) } else { panel.performDrag(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        if event.scrollingDeltaY != 0 { choose(event.scrollingDeltaY > 0 ? .plus : .minus) }
    }
    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: slider.doubleValue,
                   respectFlipped: true, hints: nil)
    }
}
