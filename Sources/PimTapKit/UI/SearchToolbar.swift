import AppKit

/// Move the same buttons between the native glass container and the solid toolbar.
final class SearchToolbar: Canvas {
    private let controls = Canvas()
    private var material: NSView?
    private var highContrast = false
    private let divider = Line()
    private let filter: Button
    private let pin: Button
    private let settings: Button
    private let height: CGFloat = 42

    init(filter: Button, pin: Button, settings: Button) {
        self.filter = filter
        self.pin = pin
        self.settings = settings
        super.init(frame: .zero)
        radius = height / 2
        controls.install(filter, divider, pin, settings)
        controls.autoresizingMask = [.width, .height]
        // Check the SDK independently of the host compiler and the running OS.
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.autoresizingMask = [.width, .height]
            glass.cornerRadius = radius
            glass.style = .regular
            glass.contentView = controls
            addSubview(glass)
            material = glass
            return
        }
        #endif
        addSubview(controls)
    }
    required init?(coder: NSCoder) { fatalError() }

    func updateAppearance(_ appearance: GlassAppearance, contrast: Bool, reduceMotion: Bool) {
        let solid = appearance.percent == 0 || contrast
        highContrast = contrast
        for button in [filter, pin, settings] { button.plainColor = contrast ? .labelColor : Style.toolLabel }
        fill = solid ? .controlBackgroundColor : (material == nil ? Style.soft : nil)
        divider.fill = contrast ? .labelColor : Style.line
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *), let glass = material as? NSGlassEffectView {
            if glass.isHidden != solid {
                let focused = window?.firstResponder as? NSView
                let restore = focused?.isDescendant(of: controls) == true
                if solid {
                    glass.contentView = nil
                    glass.isHidden = true
                    controls.frame = bounds
                    addSubview(controls)
                } else {
                    // AppKit delivers interactive feedback along the button's ancestor chain.
                    glass.contentView = controls
                    glass.isHidden = false
                }
                window?.recalculateKeyViewLoop()
                if restore, let focused { window?.makeFirstResponder(focused) }
            }
            #if canImport(AppKit, _version: 2700)
            if #available(macOS 27, *) { glass.effectIsInteractive = !solid && !reduceMotion }
            #endif
        }
        #endif
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // On macOS 26 the glass container can miss its content in a deferred
        // window. Only retry hits that stopped at the toolbar itself.
        guard hit === self, !controls.isHiddenOrHasHiddenAncestor else { return hit }
        let location = controls.convert(point, from: superview)
        for button in [settings, pin, filter] where !button.isHidden && button.frame.contains(location) {
            return button.hitTest(location) ?? hit
        }
        return hit
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard highContrast else { return }
        NSColor.labelColor.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius).stroke()
    }

    func position(right: CGFloat, compact: Bool) {
        let side: CGFloat = compact ? 28 : 34
        let width = max(62, min(compact ? 105 : 144, ceil(filter.intrinsicContentSize.width) + 10))
        let groupWidth = width + 2 * side + 24
        place(right - groupWidth, (Style.headingHeight - height) / 2, groupWidth, height)
        // Do not depend on the first display pass to size a zero-frame glass view.
        if let material, material.frame != bounds { material.frame = bounds }
        if controls.frame != bounds { controls.frame = bounds }
        filter.place(6, 4, width, 34)
        divider.place(width + 10, 12, 1, 18)
        pin.place(width + 15, 4, side, 34)
        settings.place(width + 16 + side, 4, side, 34)
    }
}
