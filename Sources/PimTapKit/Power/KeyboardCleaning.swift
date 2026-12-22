import AppKit
import Carbon.HIToolbox
import os

/// A single-use filter. The worker owns the tap and its run loop. The stop flag
/// is checked on every event, independently of AppKit and menu tracking.
final class KeyboardCleaning: Sendable {
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    private let expiry = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
    var deadline: ContinuousClock.Instant? { expiry.withLock { $0 } }
    func stop() { stopped.withLock { $0 = true } }
    private var active: Bool {
        guard !stopped.withLock({ $0 }), let deadline else { return false }
        return ContinuousClock.now < deadline
    }

    static func suppress(_ type: CGEventType, mediaSubtype: Int? = nil) -> Bool {
        type == .keyDown || type == .keyUp || type == .flagsChanged ||
            (type.rawValue == NSEvent.EventType.systemDefined.rawValue && mediaSubtype == 8)
    }

    func start(ready: @escaping @MainActor @Sendable () -> Void,
               finished: @escaping @MainActor @Sendable () -> Void) {
        Thread.detachNewThread { [self] in
            defer { DispatchQueue.main.async { finished() } }
            var mask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
            let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
                                       .rightMouseDown, .rightMouseUp, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
            for type in types { mask |= 1 << type.rawValue }
            guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
                  let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                      options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                let pass = Unmanaged.passUnretained(event)
                guard let context else { return pass }
                let filter = Unmanaged<KeyboardCleaning>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput || IsSecureEventInputEnabled() {
                    filter.stop()
                    return pass
                }
                guard filter.active else { return pass }
                if type.rawValue == NSEvent.EventType.systemDefined.rawValue {
                    return KeyboardCleaning.suppress(type, mediaSubtype: NSEvent(cgEvent: event).map { Int($0.subtype.rawValue) }) ? nil : pass
                }
                if KeyboardCleaning.suppress(type) { return nil }
                // A held Command key would otherwise drag the status item instead of opening it.
                event.flags.subtract([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn])
                return pass
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
            defer { CFMachPortInvalidate(tap) }
            guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
            let loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .defaultMode)
            defer { CFRunLoopRemoveSource(loop, source, .defaultMode) }
            CGEvent.tapEnable(tap: tap, enable: true)
            guard CGEvent.tapIsEnabled(tap: tap) else { return }
            expiry.withLock { $0 = .now + .seconds(300) }
            guard active else { return }
            DispatchQueue.main.async { ready() }
            while active && CGEvent.tapIsEnabled(tap: tap) && !IsSecureEventInputEnabled() && AXIsProcessTrusted() {
                autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 0.2, false) }
            }
            stop()
            CGEvent.tapEnable(tap: tap, enable: false)
        }
    }
}

@MainActor final class CleaningPanel: NSPanel {
    let clockLabel = Style.label(size: 14, weight: .semibold)
    let end = NSButton(title: L.text("power.end"), target: nil, action: nil)
    var stop: (() -> Void)?
    override var canBecomeKey: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 318, height: 64),
                   styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        title = L.text("power.keyboard")
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        worksWhenModal = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let canvas = Canvas()
        canvas.fill = .windowBackgroundColor
        contentView = canvas
        end.target = self
        end.action = #selector(finish)
        end.bezelStyle = .rounded
        let detail = Style.label(L.text("power.avoidPower"), size: 12, color: .secondaryLabelColor)
        canvas.install(clockLabel, detail, end)
        clockLabel.place(15, 8, 217, 23)
        detail.place(15, 32, 214, 21)
        end.place(236, 14, 74, 36)
    }
    @objc private func finish() { stop?() }
    func position() {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: max(area.minX, area.maxX - frame.width - 16), y: area.minY + 16))
    }
}
