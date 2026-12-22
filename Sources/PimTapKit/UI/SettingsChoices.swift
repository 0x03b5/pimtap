import AppKit

/// A single tab stop per group. Arrow keys move the selection and focus together.
final class SettingsChoices: Canvas {
    enum Layout { case tabs, modes, previews }
    let layoutStyle: Layout
    private(set) var options: [Button] = []
    var change: ((Int) -> Bool)?
    var selectedSegment = 0 {
        didSet {
            for (index, button) in options.enumerated() {
                button.currentlySelected = index == selectedSegment
                button.setAccessibilitySelected(button.currentlySelected)
                button.setAccessibilityValue(button.currentlySelected ? "已选中" : "未选中")
            }
        }
    }

    init(_ labels: [String], layout: Layout, name: String) {
        layoutStyle = layout
        super.init(frame: .zero)
        setAccessibilityLabel(name)
        radius = 9
        if layout != .previews {
            fill = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? .white.withAlphaComponent(0.07) : .black.withAlphaComponent(0.05)
            }
        }
        for (index, label) in labels.enumerated() {
            let button = Choice(label)
            button.handler = { [weak self] in self?.choose(index) }
            if layout == .previews {
                button.detail = index == 0 ? "只显示输入框" : "展开快捷访问"
                button.setAccessibilityHelp(button.detail)
                button.expanded = index == 1
            }
            addSubview(button)
            options.append(button)
        }
        selectedSegment = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let inset: CGFloat = layoutStyle == .previews ? 0 : 3
        let gap: CGFloat = layoutStyle == .previews ? 10 : 2
        let base = layoutStyle == .tabs ? options.map { CGFloat($0.title.count) * 12 } : options.map { _ in CGFloat.zero }
        let extra = (bounds.width - inset * 2 - base.reduce(0, +) - gap * CGFloat(options.count - 1)) / CGFloat(options.count)
        var x = inset
        for (button, width) in zip(options, base) {
            let end = x + extra + width
            button.place(x, inset, end.rounded() - x.rounded(), bounds.height - 2 * inset)
            x = end + gap
        }
    }

    func move(_ delta: Int) {
        choose((selectedSegment + delta + options.count) % options.count)
        window?.makeFirstResponder(options[selectedSegment])
    }

    private func choose(_ index: Int) {
        guard index != selectedSegment, change?(index) != false else { return }
        let focused = (window?.firstResponder as? NSView)?.superview === self
        selectedSegment = index
        if focused { window?.makeFirstResponder(options[index]) }
    }

    private final class Choice: Button {
        var detail: String?
        var expanded = false
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { currentlySelected && isEnabled }

        override func draw(_ dirtyRect: NSRect) {
            let selected = currentlySelected
            let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
            let radius: CGFloat = detail == nil ? 6 : 10
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            if let detail {
                (selected ? Style.tint : hover || isHighlighted ? Style.soft : .clear).setFill()
                path.fill()
                (selected ? Style.blue : Style.line).setStroke()
                path.lineWidth = selected ? 1.5 : 1
                path.stroke()
                preview()
                drawText(title, at: NSPoint(x: 92, y: 11), size: 13, weight: .semibold, color: selected ? Style.blue : .labelColor)
                drawText(detail, at: NSPoint(x: 92, y: 31), size: 11.5, color: Style.muted)
                if selected {
                    let center = NSPoint(x: bounds.width - 22, y: bounds.midY)
                    Style.blue.setFill()
                    NSBezierPath(ovalIn: NSRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)).fill()
                    let tick = NSBezierPath()
                    tick.move(to: NSPoint(x: center.x - 3.5, y: center.y))
                    tick.line(to: NSPoint(x: center.x - 1, y: center.y + 2.5))
                    tick.line(to: NSPoint(x: center.x + 3.5, y: center.y - 2.5))
                    tick.lineWidth = 1.75
                    tick.lineCapStyle = .round
                    tick.lineJoinStyle = .round
                    NSColor.textBackgroundColor.setStroke()
                    tick.stroke()
                }
            } else {
                if selected {
                    NSGraphicsContext.saveGraphicsState()
                    let shadow = NSShadow()
                    shadow.shadowColor = NSColor.black.withAlphaComponent(0.15)
                    shadow.shadowBlurRadius = 3
                    shadow.shadowOffset = NSSize(width: 0, height: -1)
                    shadow.set()
                    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    (dark ? NSColor(white: 0.33, alpha: 1) : .white).setFill()
                    path.fill()
                    NSGraphicsContext.restoreGraphicsState()
                    Style.line.setStroke()
                    path.lineWidth = 0.5
                    path.stroke()
                } else if hover || isHighlighted {
                    Style.soft.setFill()
                    path.fill()
                }
                drawText(title, size: 12.5, weight: selected ? .semibold : .medium, color: selected || hover ? .labelColor : Style.muted)
            }
        }

        private func drawText(_ text: String, at origin: NSPoint? = nil, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
            let value = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
            value.draw(at: origin ?? NSPoint(x: floor(bounds.midX - value.size().width / 2), y: floor(bounds.midY - value.size().height / 2)))
        }

        private func preview() {
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
            }
            let teal = NSColor(srgbRed: 0.23, green: 0.82, blue: 0.78, alpha: 1)
            NSGradient(colors: [teal, .systemBlue, .systemIndigo])?.draw(in: box(11, 9, 70, 42, 7), angle: 36)
            NSColor.white.setFill()
            box(18, 16, 56, expanded ? 28 : 13, 3).fill()
            NSColor.gray.setStroke()
            let lens = box(22, 19.5, 5, 5, 2.5)
            lens.move(to: NSPoint(x: 26, y: 24))
            lens.line(to: NSPoint(x: 28.5, y: 26.5))
            lens.stroke()
            NSColor.lightGray.withAlphaComponent(0.55).setFill()
            box(32, 21, 26, 2, 1).fill()
            if expanded {
                box(18, 28.5, 56, 0.5, 0).fill()
                box(22, 37, 26, 3, 1).fill()
                NSColor.systemBlue.withAlphaComponent(0.26).setFill()
                box(52, 31, 18, 9, 1.5).fill()
                NSColor.systemBlue.withAlphaComponent(0.7).setFill()
                box(22, 31, 26, 4, 1).fill()
            }
        }
    }
}
