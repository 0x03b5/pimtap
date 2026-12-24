#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    func installReminder() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (dark, reveal, translocated) in [(false,false,false), (false,true,false), (true,false,false),
                                             (true,true,false), (false,false,true), (true,true,true)] {
            let dialog = InstallLocation.reminder(translocated: translocated)
            defer { dialog.orderOut(nil) }
            var result: Bool?
            dialog.completion = { result = $0 }
            dialog.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            dialog.center()
            dialog.makeKeyAndOrderFront(nil)
            dialog.makeFirstResponder(dialog.cancel)
            try await eventually("Installation prompt has keyboard focus") { dialog.isKeyWindow && dialog.firstResponder === dialog.cancel }
            try check(dialog.cancel.frame.maxX < dialog.ok.frame.minX && dialog.surface.bounds.contains(dialog.cancel.frame),
                      "Both actions have room")
            try check(dialog.cancel.accessibilityLabel() == L.text("installLocation.continue") &&
                      dialog.ok.accessibilityLabel() == (translocated ? L.text("installLocation.openApplications") : L.text("installLocation.reveal")), "Action names match VoiceOver labels")
            if reveal { dialog.sendEvent(event(48)) }
            try check(dialog.firstResponder === (reveal ? dialog.ok : dialog.cancel), "Tab moves focus to the reveal action")
            try check(dialog.ok.prominent == reveal && dialog.cancel.prominent != reveal, "Only the Return action is prominent")
            try await Task.sleep(for: .milliseconds(300))
            let tag = "install-" + L.language + (dark ? "-dark" : "-light") + (reveal ? "-reveal" : "-continue") + (translocated ? "-temporary" : "")
            guard dialog.windowNumber > 0 else { throw SmokeFailure("Missing owned dialog") }
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l" + String(dialog.windowNumber), output.appendingPathComponent(tag + ".png").path]
            try capture.run()
            capture.waitUntilExit()
            try check(capture.terminationStatus == 0, "Captured only the test dialog at \(dialog.backingScaleFactor)×")
            dialog.sendEvent(event(36))
            try check(result == reveal && !dialog.isVisible, "Return follows focus and continues by default")
        }
        let dialog = InstallLocation.reminder()
        var choice: Bool?
        dialog.completion = { choice = $0 }
        dialog.makeFirstResponder(dialog.ok)
        dialog.sendEvent(event(53))
        try check(choice == false, "Escape never quits the app")
    }
}
#endif
