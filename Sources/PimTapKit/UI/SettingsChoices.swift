import AppKit

/// A single tab stop per group. Arrow keys move the selection and focus together.
final class SettingsChoices: Canvas {
    enum Layout { case tabs, modes, previews, segments }
    let layoutStyle: Layout
    private let navigation: SettingsNavigation?
    var sidebar = false {
        didSet {
            guard oldValue != sidebar else { return }
            navigation?.isHidden = !sidebar
            fill = sidebar ? nil : Style.soft
            for (page, button) in zip(SettingsPage.tabs, options) {
                button.title = sidebar ? page.displayName : page.tabTitle
                button.toolTip = page.heading
                button.setAccessibilityLabel(page.heading)
                (button as? Choice)?.sidebarIcon = sidebar ? Style.icon(page.symbol, size: 15) : nil
                button.needsDisplay = true
            }
            needsLayout = true
        }
    }
    private(set) var options: [Button] = []
    var previewGlass = GlassAppearance(nil) {
        didSet {
            for case let choice as Choice in options {
                choice.glass = previewGlass
                choice.needsDisplay = true
            }
        }
    }
    var change: ((Int) -> Bool)?
    var selectedSegment = 0 {
        didSet {
            for (index, button) in options.enumerated() {
                button.currentlySelected = index == selectedSegment
                button.setAccessibilitySelected(button.currentlySelected)
                button.setAccessibilityValue(button.currentlySelected ? L.text("settingsChoices.selected") : L.text("settingsChoices.notSelected"))
            }
        }
    }

    init(_ labels: [String], layout: Layout, name: String) {
        layoutStyle = layout
        navigation = layout == .tabs ? SettingsNavigation() : nil
        super.init(frame: .zero)
        setAccessibilityLabel(name)
        radius = layout == .tabs ? 12 : 9
        if layout != .previews { fill = layout == .segments ? Style.segmentTrack : Style.soft }
        if let navigation {
            navigation.isHidden = true
            addSubview(navigation)
        }
        for (index, label) in labels.enumerated() {
            let button = Choice(label, layout: layout)
            button.handler = { [weak self] in self?.choose(index) }
            if layout == .tabs {
                let page = SettingsPage.tabs[index]
                button.toolTip = page.heading
                button.setAccessibilityLabel(page.heading)
            }
            if layout == .previews {
                button.detail = index == 0 ? L.text("settingsChoices.searchFieldOnly") : L.text("settingsChoices.quickAccess")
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
        if sidebar, let navigation {
            navigation.frame = bounds
            navigation.arrange(options)
            return
        }
        let inset: CGFloat = layoutStyle == .previews ? 0 : 3
        let gap: CGFloat = layoutStyle == .previews ? 10 : 2
        let base = layoutStyle == .tabs ? options.map {
            ceil(($0.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width)
        } : options.map { _ in CGFloat.zero }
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
        var sidebarIcon: NSImage?
        var detail: String?
        var expanded = false
        var glass = GlassAppearance(nil)
        private let isTab: Bool
        private var keyboardFocus = false { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { currentlySelected && isEnabled }

        init(_ label: String, layout: Layout) {
            isTab = layout == .tabs
            super.init(label)
            prominent = layout == .segments
            // The system ring follows the button cell, not the full rounded selection.
            if isTab || prominent { focusRingType = .none }
        }
        required init?(coder: NSCoder) { fatalError() }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            let event = NSApp.currentEvent
            let navigating = event?.type == .keyDown && (isTab || [48, 123, 124, 125, 126].contains(event?.keyCode ?? 0))
            keyboardFocus = (isTab || prominent) && (window?.keyViewSelectionDirection != .directSelection || navigating)
            return true
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            keyboardFocus = false
            return true
        }

        override func draw(_ dirtyRect: NSRect) {
            let selected = currentlySelected
            let rect = isTab || prominent ? bounds : bounds.insetBy(dx: 0.75, dy: 0.75)
            let radius: CGFloat = detail != nil ? 10 : (isTab ? 9 : 6)
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            if prominent {
                if selected || hover || isHighlighted {
                    (selected ? Style.selected : Style.soft).setFill()
                    path.fill()
                }
                if selected && NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                    NSColor.labelColor.setStroke()
                    path.lineWidth = 2
                    path.stroke()
                }
                drawText(title, size: font?.pointSize ?? 14, weight: selected ? .semibold : .medium,
                         color: selected ? Style.selectedText : .labelColor)
                if selected && keyboardFocus { drawFocusMark(Style.selectedText) }
            } else if let icon = sidebarIcon {
                if selected || hover || isHighlighted {
                    (selected ? Style.tint : Style.soft).setFill()
                    path.fill()
                }
                let color: NSColor = selected ? Style.blue : Style.toolLabel
                let symbol = icon.withSymbolConfiguration(.init(paletteColors: [color])) ?? icon
                let box = NSRect(x: floor(23 - symbol.size.width / 2), y: floor(rect.midY - symbol.size.height / 2),
                                 width: symbol.size.width, height: symbol.size.height)
                symbol.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                drawText(title, at: NSPoint(x: 43, y: rect.midY - 9), size: 13.5,
                         weight: selected ? .semibold : .regular, color: .labelColor)
                if selected {
                    drawText("✓", at: NSPoint(x: rect.width - 23, y: rect.midY - 9), size: 13, weight: .bold, color: color)
                    if keyboardFocus || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                        NSColor.keyboardFocusIndicatorColor.setStroke()
                        let ring = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
                        ring.lineWidth = 2
                        ring.stroke()
                    }
                }
            } else if let detail {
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
                let color: NSColor = selected || hover ? .labelColor : Style.muted
                if selected {
                    NSColor.controlBackgroundColor.setFill()
                    path.fill()
                    (NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? NSColor.labelColor : Style.line).setStroke()
                    path.lineWidth = 1
                    path.stroke()
                } else if hover || isHighlighted {
                    Style.soft.setFill()
                    path.fill()
                }
                drawText(title, size: 12.5, weight: selected ? .semibold : .medium, color: color)
                if selected && keyboardFocus { drawFocusMark(color) }
            }
        }

        private func drawFocusMark(_ color: NSColor) {
            color.setFill()
            let mark = NSRect(x: bounds.midX - 6, y: bounds.maxY - 4, width: 12, height: 2)
            NSBezierPath(roundedRect: mark, xRadius: 1, yRadius: 1).fill()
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
            let shape = box(18, 16, 56, expanded ? 28 : 13, 3)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            // Approximate the system material over the sample wallpaper, without reading the desktop.
            NSColor.windowBackgroundColor.withAlphaComponent(0.6).setFill()
            shape.fill()
            NSColor.windowBackgroundColor.withAlphaComponent(glass.headerAlpha).setFill()
            NSRect(x: 18, y: 16, width: 56, height: 13).fill()
            if expanded {
                NSColor.textBackgroundColor.withAlphaComponent(glass.contentAlpha).setFill()
                NSRect(x: 18, y: 29, width: 56, height: 15).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            NSColor.labelColor.setStroke()
            let lens = box(22, 19.5, 5, 5, 2.5)
            lens.move(to: NSPoint(x: 26, y: 24))
            lens.line(to: NSPoint(x: 28.5, y: 26.5))
            lens.stroke()
            NSColor.secondaryLabelColor.setFill()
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
