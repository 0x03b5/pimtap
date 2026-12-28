import AppKit
@preconcurrency import ScreenCaptureKit

/// AppKit's menu tracking loop can defer main-queue work until dismissal.
/// Collect only value types on the main thread and freeze before ending tracking.
struct CaptureStill: Sendable {
    struct Screen: Sendable {
        let id: CGDirectDisplayID
        let frame: CGRect
        let scale: CGFloat

        @MainActor init?(_ screen: NSScreen) {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            id = number; frame = screen.frame; scale = screen.backingScaleFactor
        }
    }

    let screen: Screen
    let origin: CGPoint
    let image: CGImage
    let windows: [CGRect]
    var sourceFrame: CGRect?

    // Newer AppKit versions composite a popup through an oversized glass child.
    // Keep that window's ID for capture, but snap to the actual menu bounds.
    @MainActor static func menuFrames() -> [CGWindowID: CGRect] {
        guard let top = NSScreen.screens.first?.frame.maxY else { return [:] }
        var frames: [CGWindowID: CGRect] = [:]
        for window in NSApp.windows where window.level == .popUpMenu && CaptureWindows.activePanel(window) != nil {
            guard let id = CGWindowID(exactly: window.windowNumber) else { continue }
            var rect = window.frame
            if let parent = window.parent, parent.level == .popUpMenu, rect.contains(parent.frame) {
                rect = parent.frame
            }
            rect.origin.y = top - rect.maxY
            frames[id] = rect
        }
        return frames
    }

    static func freeze(_ screens: [Screen], panelID: CGWindowID?, backing: CaptureWindows.ModalBacking? = nil,
                       parentIDs: Set<CGWindowID> = [], menus: [CGWindowID: CGRect], requireHost: Bool) async throws -> [Self] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let windows = try CaptureWindows(content, panelID: panelID, backing: backing, parentIDs: parentIDs, menuIDs: Set(menus.keys), requireHost: requireHost)
        var bounds = menus
        if let backing { bounds[backing.id] = backing.bounds }
        let ordered = CaptureController.windowFrames(windows.candidates, bounds: bounds)
        let sourceFrame = windows.included.first { $0.windowID == panelID }?.frame
        var frames: [Self] = []
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.id }) else { continue }
            let filter = windows.filter(for: display)
            if !menus.isEmpty, #available(macOS 14.2, *) { filter.includeMenuBar = true }
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(origin: .zero, size: display.frame.size)
            config.width = Int(screen.frame.width * screen.scale)
            config.height = Int(screen.frame.height * screen.scale)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            frames.append(Self(screen: screen, origin: display.frame.origin, image: image, windows: ordered, sourceFrame: sourceFrame))
        }
        return frames
    }
}
