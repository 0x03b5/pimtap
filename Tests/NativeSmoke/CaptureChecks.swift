#if DEBUG
import AppKit
@preconcurrency import ScreenCaptureKit
@testable import PimTapKit

extension NativeChecks {
    /// Supply only a generated background. Limit the screenshot filter to our own test window.
    func captureChecks() async throws {
        guard #available(macOS 14.4, *) else { throw SmokeFailure("requires macOS 14.4") }
        guard let path = ProcessInfo.processInfo.environment["PIMTAP_CAPTURE_FIXTURE"],
              let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect:nil,context:nil,hints:nil)
        else { throw SmokeFailure("Missing synthetic fixture") }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        let size = CGSize(width:1024,height:676)
        let panel = CapturePanel(title: "PimTap", size: size, floating:true)
        let canvas = CaptureCanvas(image:image,size:size)
        panel.contentView = canvas
        panel.center(); panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }
        canvas.selection = CGRect(x:164,y:139,width:696,height:378)
        canvas.refresh()
        try check(canvas.flattened()?.width == 696 * image.width / Int(size.width), "Native crop matches synthetic pixels")
        func snapshot(_ panel: NSWindow, _ name: String) async throws {
            try await Task.sleep(for:.milliseconds(300))
            if CommandLine.arguments.contains("--capture-layout") {
                guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {
                    throw SmokeFailure("Missing view bitmap")
                }
                view.cacheDisplay(in:view.bounds,to:rep)
                guard let data = rep.representation(using:.png,properties:[:]) else { throw SmokeFailure("Missing PNG") }
                try data.write(to:folder.appendingPathComponent("layout-" + name + "-" + L.language + ".png"))
                return
            }
            if CommandLine.arguments.contains("--owned-window") {
                guard panel.windowNumber > 0, panel.isVisible else { throw SmokeFailure("Missing fixture panel") }
                let process = Process()
                process.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
                let path = folder.appendingPathComponent("window-" + name + "-" + L.language + ".png").path
                process.arguments = ["-x", "-o", "-l" + String(panel.windowNumber), path]
                try process.run()
                process.waitUntilExit()
                try check(process.terminationStatus == 0, "Capture only the owned fixture panel")
                return
            }
            let content = try await SCShareableContent.currentProcess
            guard let window = content.windows.first(where: { $0.windowID == panel.windowNumber }) else { throw SmokeFailure("Missing test window") }
            guard let screen = panel.screen, let display = content.displays.first(where: {
                $0.displayID == screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
            }) else { throw SmokeFailure("Missing test display") }
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = window.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            configuration.width = Int(window.frame.width); configuration.height = Int(window.frame.height)
            configuration.showsCursor = false
            let filter = SCContentFilter(display: display, including: [window])
            let result = try await SCScreenshotManager.captureImage(contentFilter:filter, configuration:configuration)
            try CaptureFiles.encode([result]).write(to:folder.appendingPathComponent(name + "-" + L.language + ".png"))
        }
        panel.appearance = NSAppearance(named:.aqua)
        try await snapshot(panel,"native")
        panel.appearance = NSAppearance(named:.darkAqua)
        try await snapshot(panel,"dark")
        if CommandLine.arguments.contains("--owned-window") {
            // Use two overlapping test windows. No screen images or window
            // titles are needed to verify the system z-order mapping.
            let other = CapturePanel(title: "Fixture", size: CGSize(width: 360, height: 220), floating: true)
            other.backgroundColor = .windowBackgroundColor
            other.center()
            other.order(.below, relativeTo: panel.windowNumber)
            defer { other.orderOut(nil) }
            let list = try await SCShareableContent.currentProcess.windows
            guard let large = list.first(where: { $0.windowID == panel.windowNumber }),
                  let small = list.first(where: { $0.windowID == other.windowNumber }) else {
                throw SmokeFailure("Missing overlapping fixture windows")
            }
            try check(large.frame.intersects(small.frame) && CaptureController.windowFrames([small, large]) == [large.frame, small.frame],
                      "Frontmost test window wins regardless of input order")
            other.makeKeyAndOrderFront(nil)
            try await eventually("Reversing window order changes the target") {
                CaptureController.windowFrames([large, small]) == [small.frame, large.frame]
            }
            panel.makeKeyAndOrderFront(nil)
            _ = panel.makeFirstResponder(canvas)
        }
        let original = canvas.selection
        canvas.selection = .zero
        canvas.windows = [CGRect(x: 102, y: 135, width: 820, height: 392)]
        canvas.refresh()
        canvas.previewWindow(at: CGPoint(x: 420, y: 290))
        try check(canvas.preview == canvas.windows.first && canvas.selection.isEmpty, "Window hover is transient")
        try await snapshot(panel, "snap")
        _ = canvas.key(event(36))
        try check(canvas.selection == canvas.windows.first && canvas.preview == nil, "Confirm the highlighted window")
        canvas.selection = CGRect(x: 236, y: 420, width: 782, height: 256)
        canvas.refresh()
        try await snapshot(panel, "bottom")
        canvas.choose(.color)
        try await snapshot(panel, "palette")
        panel.appearance = NSAppearance(named: .aqua)
        canvas.selection = CGRect(x: 0, y: 0, width: 763, height: 240)
        canvas.refresh()
        try await snapshot(panel, "top")
        canvas.windows = [CGRect(x: 10, y: 80, width: 996, height: 595)]
        canvas.choose(.window)
        try await snapshot(panel, "manual")
        canvas.choose(.full)
        try await snapshot(panel, "full")
        canvas.choose(.region)
        let narrow = CapturePanel(title: "Fixture", size: CGSize(width: 390, height: 600), floating: true)
        let compact = CaptureCanvas(image: image, size: narrow.frame.size)
        narrow.contentView = compact
        narrow.center(); narrow.makeKeyAndOrderFront(nil)
        defer { narrow.orderOut(nil) }
        compact.selection = CGRect(x: 12, y: 340, width: 360, height: 260)
        compact.refresh(); compact.choose(.color)
        try await snapshot(narrow, "narrow")
        narrow.orderOut(nil)
        panel.makeKeyAndOrderFront(nil)
        canvas.selection = original
        panel.appearance = NSAppearance(named: .darkAqua)
        canvas.choose(.gif)
        try await snapshot(panel,"gif")
        let result = canvas.flattened()!
        panel.orderOut(nil)
        let pin = CapturePin(image:result,frame:CGRect(origin:panel.frame.origin,size:canvas.selection.size))
        pin.show(); defer { pin.close() }
        try await snapshot(pin.panel,"pin")
        pin.panel.orderOut(nil)
        let dialog = CaptureController.permissionDialog()
        var accepted: Bool?
        dialog.completion = { accepted = $0 }
        defer { dialog.end(false) }
        dialog.center()
        dialog.makeKeyAndOrderFront(nil)
        dialog.makeFirstResponder(dialog.cancel)
        try await snapshot(dialog, "permission")
        _ = dialog.intercept?(event(53))
        try check(accepted == false && !dialog.isVisible, "Permission help closes without a modal run loop")
        if CommandLine.arguments.contains("--capture-hotkey") {
            let manager = HotKeys()
            defer { manager.stop() }
            var deliveries = 0
            manager.onPress = { if $0 == .capture { deliveries += 1 } }
            try check(manager.replace(.capture, with: .capture) == nil, "Register screenshot shortcut")
            try carbonEvent(true, id: 1)
            try carbonEvent(true, id: 1)
            try carbonEvent(false, id: 1)
            try check(deliveries == 1, "A held screenshot shortcut triggers exactly once")
            try check(manager.replace(.capture, with: nil) == nil, "Release screenshot shortcut")
            try carbonEvent(true, id: 1)
            try check(deliveries == 1, "Discard stale screenshot shortcut events")
            var preferences = Preferences()
            preferences.captureKey = .capture
            manager.applyCaptureShortcut(preferences)
            try check(manager.active(.capture) == .capture, "Restore a saved screenshot shortcut")
            preferences.setEnabled(false, for: .capture)
            manager.applyCaptureShortcut(preferences)
            try check(manager.active(.capture) == nil && preferences.captureKey == .capture, "Release shortcut and keep the choice")
            try check(manager.replace(.launcher, with: .capture) == nil, "A different command can reuse a released shortcut")
            preferences.setEnabled(true, for: .capture)
            manager.applyCaptureShortcut(preferences)
            try check(manager.active(.capture) == nil && manager.active(.launcher) == .capture, "Re-enabling never takes over a used key")
            _ = manager.replace(.launcher, with: nil)
            manager.applyCaptureShortcut(preferences)
            try check(manager.active(.capture) == .capture, "Restore the shortcut when it is free")
        }
        print("PASS · native capture review")
    }
}
#endif
