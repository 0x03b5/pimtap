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
        try check(canvas.flattened()?.width == 696, "Native crop matches synthetic pixels")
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
