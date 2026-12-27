#if DEBUG
import AppKit
import Carbon.HIToolbox
@preconcurrency import ScreenCaptureKit
@testable import PimTapKit

extension NativeChecks {
    // Only this process's menu windows can contribute pixels. Enqueue the
    // registered Carbon events locally, without posting global keystrokes.
    @available(macOS 14.4, *)
    func captureMenuChecks(_ folder: URL) async throws {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let rabbit = MenuRabbit(item: status, image: nil)
        let menu = NSMenu(title: "PimTap")
        let submenu = NSMenu(title: "PimTap")
        menu.addItem(withTitle: L.text("capture.title"), action: nil, keyEquivalent: "").submenu = submenu
        for action: CaptureAction in [.region, .window, .full] {
            submenu.addItem(withTitle: action.label, action: nil, keyEquivalent: "")
        }
        menu.addItem(withTitle: L.text("capture.airDrop"), action: nil, keyEquivalent: "")
        status.menu = menu
        let keys = HotKeys(), controller = CaptureController()
        defer { controller.clear(); rabbit.detach(); keys.stop(); NSStatusBar.system.removeStatusItem(status) }
        let key = Shortcut(code: 16, modifiers: UInt32(cmdKey | optionKey | controlKey | shiftKey))
        try check(keys.replace(.capture, with: key) == nil, "Temporary screenshot shortcut registered")
        rabbit.onTracking = { open in
            keys.trackStatusMenu(open)
            if !open { controller.menuDidClose() }
        }
        try await eventually("Fixture status item appears") { status.button?.visibleRect.isEmpty == false }
        try await Task.sleep(for: .milliseconds(250))
        var deliveries = 0
        keys.onPress = { target in
            guard target == .capture, let tracking = rabbit.trackingMenu else { return }
            deliveries += 1
            controller.freezeMenu(tracking, autoSnap: true) { screens, _, menus in
                let content = try await SCShareableContent.currentProcess
                let windows = try CaptureWindows(content, panelID: nil, menuIDs: Set(menus.keys), requireHost: true)
                let targets = CaptureController.windowFrames(windows.included, bounds: menus)
                guard targets.count == 2, let first = targets.first,
                      let display = content.displays.first(where: { $0.frame.intersects(first) }),
                      let screen = screens.first(where: { $0.id == display.displayID }) else { throw SmokeFailure("Missing popup windows: \(targets.count)") }
                if #available(macOS 15.2, *) {
                    let filter = windows.filter(for: display)
                    guard Set(windows.included.map(\.windowID)).isSubset(of: Set(filter.includedWindows.map(\.windowID)))
                    else { throw SmokeFailure("Display filter excluded the menu") }
                }
                let filter = SCContentFilter(display: display, including: windows.included)
                let config = SCStreamConfiguration()
                config.sourceRect = CGRect(origin: .zero, size: display.frame.size)
                config.width = Int(screen.frame.width * screen.scale); config.height = Int(screen.frame.height * screen.scale)
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                return [CaptureStill(screen: screen, origin: display.frame.origin, image: image, windows: targets)]
            }
        }
        var timers: [Timer] = []
        func later(_ time: Double, _ action: @escaping @MainActor @Sendable () -> Void) {
            let timer = Timer(timeInterval: time, repeats: false) { _ in MainActor.assumeIsolated { action() } }
            timers.append(timer); RunLoop.main.add(timer, forMode: .eventTracking)
        }
        later(0.3) {
            for (code, text): (UInt16, String) in [(125,"\u{f701}"),(124,"\u{f703}")] {
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function,.numericPad],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) { NSApp.postEvent(event, atStart: false) }
            }
        }
        later(0.8) {
            for kind in [kEventHotKeyPressed, kEventHotKeyPressed, kEventHotKeyReleased] {
                var id = EventHotKeyID(signature: HotKeys.signature, id: 1)
                var event: EventRef?
                guard CreateEvent(nil, UInt32(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(), 0, &event) == noErr,
                      let event else { return }
                SetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
                PostEventToQueue(GetMainEventQueue(), event, Int16(kEventPriorityHigh)); ReleaseEvent(event)
            }
        }
        var timedOut = false
        later(5) { timedOut = true; menu.cancelTrackingWithoutAnimation() }
        status.button?.performClick(nil)
        timers.forEach { $0.invalidate() }
        try check(deliveries == 1 && !timedOut && rabbit.trackingMenu == nil,
                  "Screenshot delivered once before menu dismissal (count \(deliveries), timeout \(timedOut))")
        func canvas() -> CaptureCanvas? { NSApp.windows.filter(\.isVisible).compactMap { $0.contentView as? CaptureCanvas }.first }
        try await eventually("Frozen menu enters selection after tracking") { canvas() != nil }
        guard let canvas = canvas(), canvas.windows.count == 2 else { throw SmokeFailure("Missing menu snap targets") }
        for frame in canvas.windows {
            canvas.previewWindow(at: CGPoint(x: frame.midX, y: frame.midY))
            try check(canvas.preview == frame, "Each menu snaps to its own bounds")
        }
        canvas.selection = canvas.windows.reduce(CGRect.null) { $0.union($1) }
        guard let crop = canvas.flattened() else { throw SmokeFailure("Empty menu crop") }
        let bitmap = NSBitmapImageRep(cgImage: crop)
        for frame in canvas.windows {
            let x = Int((frame.midX - canvas.selection.minX) * CGFloat(crop.width) / canvas.selection.width)
            let y = Int((frame.midY - canvas.selection.minY) * CGFloat(crop.height) / canvas.selection.height)
            let colors = (-10...10).compactMap { bitmap.colorAt(x: x + $0, y: y)?.usingColorSpace(.sRGB) }
            try check(colors.contains { $0.redComponent > 0.05 }, "Frozen menu contains visible pixels at the snap target")
        }
        try CaptureFiles.encode([crop]).write(to: folder.appendingPathComponent("menu-" + L.language + ".png"))
    }
}
#endif
