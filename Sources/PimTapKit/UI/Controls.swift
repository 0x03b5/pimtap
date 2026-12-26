import AppKit
import UniformTypeIdentifiers

@MainActor
enum Style {
    static let blue = NSColor.controlAccentColor
    static let selected = NSColor.selectedContentBackgroundColor
    static let selectedText = NSColor.alternateSelectedControlTextColor
    static let muted = NSColor.secondaryLabelColor
    // Applying alpha eagerly resolves the semantic color in the first window's appearance.
    static let toolLabel = NSColor(name: nil) { _ in NSColor.labelColor.withAlphaComponent(0.8) }
    static let line = NSColor.separatorColor
    static let soft = NSColor(name: nil) { _ in NSColor.labelColor.withAlphaComponent(0.055) }
    static let tint = NSColor(name: nil) { _ in NSColor.controlAccentColor.withAlphaComponent(0.13) }
    static let panelNote = NSColor(name: nil) { appearance in
        let text = NSColor.labelColor.blended(withFraction: 0.15, of: .systemBlue) ?? .labelColor
        let contrast = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        if contrast == .accessibilityHighContrastAqua || contrast == .accessibilityHighContrastDarkAqua { return .labelColor }
        return text.blended(withFraction: 0.26, of: .controlBackgroundColor) ?? .secondaryLabelColor
    }
    static let segmentTrack = NSColor(name: nil) { _ in
        let color = NSColor.labelColor.blended(withFraction: 0.38, of: .systemBlue) ?? .labelColor
        return color.withAlphaComponent(0.085)
    }
    static let panelRadius: CGFloat = 19
    static let selectionRadius: CGFloat = 10
    static let headingHeight: CGFloat = 74
    static let footerHeight: CGFloat = 78
    static let rowHeight: CGFloat = 60
    static let fullSize = NSSize(width: 854, height: headingHeight + 38 + 6 * rowHeight + footerHeight)

    static func icon(_ name: String, size: CGFloat = 15, weight: NSFont.Weight = .medium,
                     fallback: String = "questionmark.circle") -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
        return image?.withSymbolConfiguration(.init(pointSize: size, weight: weight)) ?? image
    }

    static func menuIcon(in bundle: Bundle = .main) -> NSImage? {
        guard let url = bundle.url(forResource: "PimTapMark", withExtension: "svg"),
              let image = NSImage(contentsOf: url), image.isValid else { return nil }
        image.isTemplate = true
        return image
    }

    static func label(_ value: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor, truncate: NSLineBreakMode = .byTruncatingTail) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = truncate
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        return field
    }

    static func paragraph(_ value: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
                          color: NSColor = .secondaryLabelColor) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: value)
        field.textColor = color
        field.font = .systemFont(ofSize: size, weight: weight)
        field.lineBreakMode = .byWordWrapping
        return field
    }
}

class Canvas: NSView {
    override var isFlipped: Bool { true }
    var fill: NSColor? { didSet { needsDisplay = true } }
    var radius: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        if let fill {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
    }
}

final class FloatingSurface: Canvas {
    init() {
        super.init(frame: .zero)
        radius = Style.panelRadius
        refreshMaterial()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshMaterial),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func refreshMaterial() {
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        fill = solid ? .controlBackgroundColor : NSColor(name: nil) { _ in
            let base = NSColor.controlBackgroundColor
            return (base.blended(withFraction: 0.035, of: .systemBlue) ?? base).withAlphaComponent(0.92)
        }
    }
}

final class Line: Canvas {
    init() { super.init(frame: .zero); fill = Style.line }
    required init?(coder: NSCoder) { fatalError() }
}

extension NSButton {
    var reachedByKeyboard: Bool {
        window?.keyViewSelectionDirection != .directSelection || NSApp.currentEvent?.type == .keyDown
    }

    func drawKeyboardMark(_ color: NSColor) {
        guard isEnabled, window?.firstResponder === self else { return }
        let appearance = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ||
            appearance == .accessibilityHighContrastAqua || appearance == .accessibilityHighContrastDarkAqua
        // Keep the mark below descenders. Increase width first on compact controls.
        let height: CGFloat = contrast && bounds.height >= 30 ? 3 : 2
        let width = min(bounds.width - 4, min(32, max(12, bounds.width / 8)) + (contrast ? 8 : 0))
        let y = isFlipped ? bounds.maxY - height - 2 : bounds.minY + 2
        let mark = NSRect(x: bounds.midX - width / 2, y: y, width: width, height: height)
        color.setFill()
        NSBezierPath(roundedRect: mark, xRadius: height / 2, yRadius: height / 2).fill()
    }
}

class Button: NSButton {
    var handler: (() -> Void)?
    var useTint = false { didSet { updateStyle() } }
    var soft = false { didSet { updateStyle() } }
    private(set) var hover = false { didSet { updateStyle() } }
    private var tracking: NSTrackingArea?
    var plainColor: NSColor = .secondaryLabelColor { didSet { updateStyle() } }
    var currentlySelected = false { didSet { updateStyle() } }
    var prominent = false { didSet { needsDisplay = true } }
    var isDockAction = false
    var keyHint = "" { didSet { needsDisplay = true } }

    init(_ text: String = "", icon: String? = nil, hint: String? = nil, size: CGFloat = 15, handler: (() -> Void)? = nil) {
        super.init(frame: .zero)
        self.handler = handler
        title = text
        font = .systemFont(ofSize: 13, weight: .medium)
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        // AppKit outlines the rectangular cell even on a custom rounded selection.
        focusRingType = .none
        if let icon {
            image = Style.icon(icon, size: size)
            imagePosition = text.isEmpty ? .imageOnly : .imageLeading
            imageHugsTitle = true
        }
        lineBreakMode = .byTruncatingMiddle
        target = self
        action = #selector(clicked)
        toolTip = hint
        setAccessibilityLabel(hint ?? text)
        updateStyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func clicked() { handler?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    func updateStyle() {
        contentTintColor = currentlySelected || useTint ? Style.blue : plainColor
        needsDisplay = true
    }
    private var keyboardFocus = false { didSet { needsDisplay = true } }
    var showsFocusMark: Bool { keyboardFocus }
    var focusMarkColor: NSColor { prominent && currentlySelected ? Style.selectedText : .labelColor }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        keyboardFocus = reachedByKeyboard
        return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        keyboardFocus = false
        return true
    }
    override func mouseDown(with event: NSEvent) {
        keyboardFocus = false
        super.mouseDown(with: event)
    }
    func indicateKeyboardFocus() {
        if window?.firstResponder === self { keyboardFocus = true }
    }

    final override func draw(_ dirtyRect: NSRect) {
        drawButton(dirtyRect)
        if showsFocusMark { drawKeyboardMark(focusMarkColor) }
    }

    func drawButton(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Style.selectionRadius, yRadius: Style.selectionRadius)
        if currentlySelected || hover || soft {
            (prominent ? Style.selected : currentlySelected && !isDockAction ? Style.tint : Style.soft).setFill()
            outline.fill()
        }
        if currentlySelected && NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.labelColor.setStroke()
            outline.lineWidth = 2
            outline.stroke()
        }
        guard imagePosition == .imageAbove, let image else { super.draw(dirtyRect); return }
        let color: NSColor
        if !isEnabled { color = .disabledControlTextColor }
        else if prominent { color = Style.selectedText }
        else if currentlySelected || useTint { color = Style.blue }
        else { color = plainColor }
        let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium).applying(.init(paletteColors: [color]))
        let symbol = image.withSymbolConfiguration(symbolConfiguration) ?? image
        let text = NSAttributedString(string: title, attributes: [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: color])
        let iconSize = symbol.size
        let labelSize = text.size()
        let y = floor((bounds.height - iconSize.height - labelSize.height - 4) / 2)
        let iconY = isFlipped ? y : bounds.height - y - iconSize.height
        let textY = isFlipped ? bounds.height - y - labelSize.height : y
        let hint = NSAttributedString(string: keyHint, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color])
        let hintSize = hint.size()
        let iconX = floor((bounds.width - iconSize.width) / 2)
        let rect = NSRect(x: iconX, y: iconY, width: iconSize.width, height: iconSize.height)
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1, respectFlipped: true, hints: nil)
        let inline = keyHint == "↩" && labelSize.width + hintSize.width + 12 <= bounds.width
        let labelX = floor((bounds.width - labelSize.width - (inline ? hintSize.width + 4 : 0)) / 2)
        text.draw(at: NSPoint(x: labelX, y: textY))
        if !keyHint.isEmpty {
            let point = inline ? NSPoint(x: labelX + labelSize.width + 4, y: textY + (labelSize.height - hintSize.height) / 2)
                : NSPoint(x: min(rect.maxX + 5, bounds.width - hintSize.width - 3), y: rect.midY - hintSize.height / 2)
            hint.draw(at: point)
        }
    }
}

final class MenuItem: NSMenuItem {
    let handler: () -> Void
    @MainActor init(_ title: String, key: String = "", icon: String? = nil, checked: Bool = false,
                    hint: String? = nil, action: @escaping () -> Void) {
        self.handler = action
        super.init(title: title, action: #selector(clicked), keyEquivalent: key)
        target = self
        if checked { state = .on }
        // A launcher chord or search keyword is informational, never a new menu shortcut.
        if let hint, !hint.isEmpty { badge = NSMenuItemBadge(string: hint) }
        if let icon { image = Style.icon(icon, size: 13) }
    }
    @objc private func clicked() { handler() }
    required init(coder: NSCoder) { fatalError() }
}

#if !PIMTAP_PLUGIN
@MainActor
final class Icons {
    static let shared = Icons()
    private let cache = NSCache<NSString, NSImage>()
    init() { cache.countLimit = 96; cache.totalCostLimit = 6 * 1024 * 1024 }

    func image(for disk: DiskObject) -> NSImage {
        let key = (disk.kind == .app ? disk.id : disk.kind == .folder ? "folder" : "type:" + disk.url.pathExtension) as NSString
        if let existing = cache.object(forKey: key) { return existing }
        let image = diskIcon(disk)
        cache.setObject(image, forKey: key, cost: 128 * 128 * 4)
        return image
    }

    #if DEBUG
    // IconServices can stall on the hosted Intel image, including during deferred drawing.
    private let workspaceFixture: NSImage? = ProcessInfo.processInfo.environment["PIMTAP_TEST_FIXTURE_ICONS"] == "1"
        ? Style.icon("globe", size: 32) : nil
    #endif

    func fileIcon(at url: URL) -> NSImage {
        #if DEBUG
        // Menu items resize their own copy of the image.
        if let image = workspaceFixture?.copy() as? NSImage { return image }
        #endif
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func diskIcon(_ disk: DiskObject) -> NSImage {
        if disk.kind == .app { return fileIcon(at: disk.url) }
        #if DEBUG
        if let workspaceFixture { return workspaceFixture }
        #endif
        if disk.kind == .folder { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: disk.url.pathExtension) ?? .data)
    }

    func browserIcon(_ browser: Browser) -> NSImage {
        #if DEBUG
        if let workspaceFixture { return workspaceFixture }
        #endif
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: browser.bundleID) else {
            // A tab can outlive its browser. Never cache a document icon as the app icon.
            return Style.icon("globe", size: 32) ?? workspace.icon(for: .application)
        }
        let key = ("browser:" + url.path) as NSString
        if let existing = cache.object(forKey: key) { return existing }
        let icon = workspace.icon(forFile: url.path)
        cache.setObject(icon, forKey: key, cost: 128 * 128 * 4)
        return icon
    }

    lazy var website: NSImage = {
        let symbol = Style.icon("globe", size: 68, weight: .regular)?
            .withSymbolConfiguration(.init(paletteColors: [.white]))
        return NSImage(size: NSSize(width: 96, height: 96), flipped: false) { rect in
            DialogBadge.drawBackground(in: rect, radius: rect.width / 4)
            symbol?.draw(in: rect.insetBy(dx: 10, dy: 10))
            return true
        }
    }()

    func image(for item: Item) -> NSImage? {
        switch item.object {
        case let .local(disk): return image(for: disk)
        case let .running(app): return fileIcon(at: app.url)
        case let .address(_, app): return image(for: app)
        case let .project(project): return image(for: project.editor.app)
        case .website: return website
        case .bookmark: return Style.icon("bookmark.circle.fill", size: 44)
        case .tab(let tab): return browserIcon(tab.browser)
        case .command: return Style.icon("terminal.fill", size: 36)
        case .utility(let command): return Style.icon(command.symbol, size: 36)
        case .calculation, .entry(.calculator): return Style.icon("plus.forwardslash.minus", size: 36)
        case .entry(.recentProjects): return Style.icon("clock.arrow.circlepath", size: 40)
        case .plugin(let command): return command.icon(size: 36)
        case .entry(.clipboard): return Style.icon("doc.on.clipboard", size: 36)
        case .entry(.quitApps): return Style.icon("xmark.octagon.fill", size: 36)
        case .entry: return Style.icon("square.grid.2x2.fill", size: 40)
        }
    }
}

extension PluginCommand {
    @MainActor func icon(size: CGFloat) -> NSImage? {
        Style.icon(symbol, size: size, fallback: "puzzlepiece.extension")
    }
}
#endif

extension NSView {
    func place(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        let rect = NSRect(x: x.rounded(), y: y.rounded(), width: max(0, width.rounded()), height: max(0, height.rounded()))
        if frame != rect { frame = rect }
    }
    func install(_ views: NSView...) { views.forEach { addSubview($0) } }
}
