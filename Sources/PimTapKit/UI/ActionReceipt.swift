import AppKit

/// Brief, nonactivating feedback after dismissing the originating panel.
@MainActor enum ActionReceipt {
    private static var receipt: NSPanel?

    static func dismiss() {
        receipt?.orderOut(nil)
        receipt = nil
    }

    static func show(_ text: String) {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let label = Style.paragraph(text, size: 14, weight: .semibold, color: .labelColor)
        let width = min(area.width - 32, min(460, ceil(label.intrinsicContentSize.width) + 40))
        let size = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width - 20, height: 500))
        let height = max(48, ceil(size?.height ?? 22) + 26)
        let frame = NSRect(x: area.midX - width / 2, y: area.maxY - height - 32, width: width, height: height)
        let window = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        label.alignment = .center
        window.contentView?.addSubview(label)
        label.place(10, 13, width - 20, height - 26)
        receipt?.orderOut(nil)
        receipt = window
        window.orderFrontRegardless()
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        Task { [weak window] in
            try? await Task.sleep(for: .seconds(height > 48 ? 8 : 3))
            guard let window, receipt === window else { return }
            window.orderOut(nil)
            receipt = nil
        }
    }
}
