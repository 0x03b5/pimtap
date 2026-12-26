import AppKit

/// Track the existing button, leaving hit testing, menu presentation and tint to AppKit.
@MainActor
final class MenuRabbit: NSObject, NSViewToolTipOwner {
    private weak var item: NSStatusItem?
    private let idle: NSImage?
    private let reduceMotion: () -> Bool
    private let mouseLocation: () -> NSPoint
    private var hintTag: NSView.ToolTipTag?
    var hint = ""
    private var tracking: NSTrackingArea?
    private var hovering = false
    var onTracking: ((Bool) -> Void)?
    private(set) weak var trackingMenu: NSMenu?
    private var keyMonitor: Any?
    private var animation: Task<Void, Never>?
    private lazy var frames = idle.map { image in
        (1..<20).map { Self.frame(image, at: CGFloat($0) / 20) }
    } ?? []

    init(item: NSStatusItem, image: NSImage?,
         mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation },
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.item = item
        idle = image
        self.mouseLocation = mouseLocation
        self.reduceMotion = reduceMotion
        super.init()
        guard let button = item.button else { return }
        // A bare SwiftPM executable has no app resource bundle. Keep its fallback static.
        button.image = image ?? Style.icon("hare.fill", size: 17)
        hintTag = button.addToolTip(button.bounds, owner: self, userData: nil)
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        button.addTrackingArea(area)
        tracking = area
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(menuChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData: UnsafeMutableRawPointer?) -> String {
        // AppKit can request the hint after the pointer has left the original tracking point.
        guard hovering, let button = item?.button, view === button, button.isEnabled,
              let window = button.window else { return "" }
        let current = button.convert(window.convertPoint(fromScreen: mouseLocation()), from: nil)
        // A status button's visibleRect can extend beyond its bounds into the desktop.
        return button.bounds.intersection(button.visibleRect).contains(current) ? hint : ""
    }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        guard !hovering, trackingMenu == nil, item?.button?.isEnabled == true else { return }
        hovering = true
        guard idle != nil, !reduceMotion() else { return }
        animation = Task { [weak self] in
            // Moving past other menu extras shouldn't set the rabbit off.
            do {
                try await Task.sleep(for: .milliseconds(55))
                guard let self, !Task.isCancelled else { return }
                for frame in frames {
                    item?.button?.image = frame
                    try await Task.sleep(for: .milliseconds(24))
                    try Task.checkCancellation()
                }
                stop()
            } catch { /* Cancellation already restored the template. */ }
        }
    }

    @objc(mouseExited:) func mouseExited(with event: NSEvent) { reset() }

    @objc private func menuChanged(_ note: Notification) {
        guard let menu = note.object as? NSMenu else { return }
        if note.name == NSMenu.didBeginTrackingNotification {
            guard menu === item?.menu, trackingMenu == nil else { return }
            trackingMenu = menu
            // A status menu can track while another app is active. AppKit then
            // skips normal key-equivalent dispatch for the Settings command.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let menu = self?.trackingMenu, !event.isARepeat,
                      event.charactersIgnoringModifiers == ",",
                      event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command
                else { return event }
                menu.cancelTrackingWithoutAnimation()
                DispatchQueue.main.async { menu.performKeyEquivalent(with: event) }
                return nil
            }
        } else {
            // Updating shortcuts may have replaced the status menu while it was open.
            guard menu === trackingMenu else { return }
            endTracking()
        }
        onTracking?(trackingMenu != nil)
        reset()
    }

    private func endTracking() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        trackingMenu = nil
    }

    @objc private func motionChanged(_ note: Notification) {
        if reduceMotion() { stop() }
    }

    private func stop() {
        guard let animation else { return }
        animation.cancel()
        self.animation = nil
        if item?.button?.image !== idle { item?.button?.image = idle }
    }

    func reset() {
        hovering = false
        stop()
    }

    func detach() {
        endTracking()
        onTracking?(false); onTracking = nil
        reset()
        if let hintTag { item?.button?.removeToolTip(hintTag) }
        hintTag = nil
        if let tracking { item?.button?.removeTrackingArea(tracking) }
        tracking = nil
        item = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// The 18-point mark sits in the centre of a square 22-point status button.
    static func frame(_ image: NSImage, at t: CGFloat) -> NSImage {
        let frame = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { _ in
            // Draw the vector representation directly. A rotated NSImage can reuse a 1× bitmap cache.
            guard let context = NSGraphicsContext.current?.cgContext,
                  let glyph = image.representations.first else { return false }
            func arc(_ center: CGFloat, _ radius: CGFloat) -> CGFloat {
                let u = (t - center) / radius
                return max(0, 1 - u * u)
            }
            let lift = arc(0.44, 0.29)
            let press = arc(0.11, 0.11) + 0.75 * arc(0.78, 0.10)
            let pitch = 0.11 * arc(0.27, 0.19) - 0.07 * arc(0.63, 0.18)
            // The star in PimTapMark.svg is centred at (32, 4) in its 36-unit viewBox.
            let star = CGRect(x: 14, y: 14, width: 4, height: 4)
            let bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
            context.saveGState()
            context.translateBy(x: 11 + 0.45 * lift, y: 11 + 1.85 * lift - 0.85 * press)
            context.rotate(by: pitch)
            context.scaleBy(x: 1 + 0.05 * press, y: 1 - 0.12 * press)
            context.translateBy(x: -9, y: -9)
            context.addRect(bounds)
            context.addEllipse(in: star)
            context.clip(using: .evenOdd)
            glyph.draw(in: bounds)
            context.restoreGState()

            context.saveGState()
            context.translateBy(x: 18 + 1.15 * lift, y: 18 + 0.9 * lift)
            context.rotate(by: .pi / 2 * min(1, max(0, (t - 0.28) / 0.5)))
            let sparkle = 1 - 0.42 * lift + 0.38 * arc(0.74, 0.17)
            context.scaleBy(x: sparkle, y: sparkle)
            context.translateBy(x: -16, y: -16)
            context.addEllipse(in: star)
            context.clip()
            glyph.draw(in: bounds)
            context.restoreGState()
            return true
        }
        frame.isTemplate = true
        return frame
    }
}
