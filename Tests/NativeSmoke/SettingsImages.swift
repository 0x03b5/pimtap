#if DEBUG
import AppKit
@testable import PimTapKit

@MainActor
private final class MenuPopupCapturer: NSObject {
    let menu: NSMenu
    let excludedIDs: Set<Int>
    let targetPath: String
    var captured = false
    var menuWindowID: Int = 0
    var error: Error?

    init(menu: NSMenu, excludedIDs: Set<Int>, targetPath: String) {
        self.menu = menu
        self.excludedIDs = excludedIDs
        self.targetPath = targetPath
    }

    @objc func captureNow(_ timer: Timer) {
        defer { menu.cancelTrackingWithoutAnimation() }
        let pid = getpid()
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            error = SmokeFailure("cannot list windows for menu capture")
            return
        }
        let candidates = info.compactMap { entry -> (Int, CGFloat)? in
            guard let owner = entry[kCGWindowOwnerPID as String] as? Int32, owner == pid,
                  let number = entry[kCGWindowNumber as String] as? Int, !excludedIDs.contains(number),
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? CGFloat, let height = bounds["Height"] as? CGFloat,
                  width > 120, height > 64
            else { return nil }
            return (number, height)
        }
        guard let menuWindow = candidates.max(by: { $0.1 < $1.1 })?.0 else {
            error = SmokeFailure("popup menu window not found for " + targetPath)
            return
        }
        menuWindowID = menuWindow
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l" + String(menuWindow), targetPath]
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                error = SmokeFailure("screencapture failed for " + targetPath)
                return
            }
            captured = true
        } catch {
            self.error = error
        }
    }
}

extension NativeChecks {
    func captureOwnedWindow(_ windowID: Int, to path: String) throws {
        guard windowID > 0 else { throw SmokeFailure("invalid owned window ID") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l" + String(windowID), path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SmokeFailure("window capture failed for " + path) }
    }

    func capturePopupMenu(_ menu: NSMenu, dark: Bool, tag: String) async throws {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Style.menuIcon()
        menu.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        status.menu = menu
        defer {
            status.menu = nil
            NSStatusBar.system.removeStatusItem(status)
        }

        let targetPath = ".build/Smoke/window-settings-" + L.language + "-" + tag + ".png"
        var excluded: Set<Int> = []
        if let buttonWindow = status.button?.window?.windowNumber { excluded.insert(buttonWindow) }
        let capturer = MenuPopupCapturer(menu: menu, excludedIDs: excluded, targetPath: targetPath)
        let timer = Timer(timeInterval: 0.45, target: capturer, selector: #selector(MenuPopupCapturer.captureNow(_:)), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        status.button?.performClick(nil)
        timer.invalidate()
        if let captureError = capturer.error { throw captureError }
        try check(capturer.captured, "captured native menu bar popup " + tag)
        print("\(tag) · NSStatusItem NSMenu captured")
    }
}
#endif
