import AppKit
@preconcurrency import ScreenCaptureKit

/// Exclude the entire host except for the specific panel the user left visible.
/// Re-resolve the ID on every stream start so capture controls never enter the feed.
@MainActor struct CaptureWindows {
    private let owners: [SCRunningApplication]
    let included: [SCWindow]
    let candidates: [SCWindow]

    // An ordered window can still be on another Space. Only the current
    // desktop may contribute a panel to an on-screen capture.
    static func activePanel(_ panel: NSWindow?) -> NSWindow? {
        guard let panel, panel.isVisible, panel.isOnActiveSpace, !panel.isMiniaturized else { return nil }
        return panel
    }

    static func isTarget(_ windowID: CGWindowID, own: Bool, layer: Int, including sourceID: CGWindowID?) -> Bool {
        own ? windowID == sourceID : layer == 0
    }

    init(_ content: SCShareableContent, including panel: NSWindow?, streaming: Bool = false) throws {
        let id = Self.activePanel(panel).flatMap { CGWindowID(exactly: $0.windowNumber) }
        let pid = ProcessInfo.processInfo.processIdentifier
        let host = content.applications.first { $0.processID == pid } ??
            content.windows.lazy.compactMap(\.owningApplication).first { $0.processID == pid }
        // A hidden launcher can have no shareable windows. If we do have a
        // visible panel, never fall back to capturing the host unfiltered.
        if host == nil && (streaming || id != nil || NSApp.windows.contains(where: { $0 is KeyPanel && Self.activePanel($0) != nil })) {
            throw CocoaError(.fileReadUnknown)
        }
        owners = host.map { [$0] } ?? []
        candidates = content.windows.filter { window in
            window.isOnScreen && Self.isTarget(window.windowID, own: window.owningApplication?.processID == pid,
                                             layer: window.windowLayer, including: id)
        }
        included = candidates.filter { $0.owningApplication?.processID == pid }
        if id != nil && included.isEmpty { throw CocoaError(.fileReadUnknown) }
    }

    func filter(for display: SCDisplay) -> SCContentFilter {
        SCContentFilter(display: display, excludingApplications: owners, exceptingWindows: included)
    }
}

@MainActor final class CaptureController: NSObject, NSWindowDelegate {
    private struct Surface {
        let panel: KeyPanel
        let canvas: CaptureCanvas
        let displayID: CGDirectDisplayID
        let scale: CGFloat
    }
    private var surfaces: [Surface] = []
    private(set) weak var sourcePanel: NSWindow?
    private var restoreKey = false
    private var session = UUID()
    private var loading: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var picker: NSSavePanel?
    private var player: CapturePlayer?
    private var pin: CapturePin?
    private var receipt: KeyPanel?
    private var accessAlert: Dialog?
    var directory: () -> URL? = { nil }
    var active: Bool { accessAlert != nil || loading != nil || !surfaces.isEmpty || player != nil || picker != nil || saving != nil }

    override init() {
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(clear),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(clear),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
    }

    // Standalone save panels need foreground keyboard input even when opened
    // from a nonactivating selection panel above another application.
    private func prepareDialog(_ window: NSSavePanel) {
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        window.center()
    }
    func focusDialog() {
        if let picker {
            NSApp.activate(ignoringOtherApps: true)
            picker.makeKeyAndOrderFront(nil)
        } else if let accessAlert {
            accessAlert.makeKeyAndOrderFront(nil)
        } else if saving == nil {
            let current = surfaces.first { $0.canvas.active }?.panel
            (player?.panel ?? current)?.makeKeyAndOrderFront(nil)
        }
    }
    static func permissionDialog() -> Dialog {
        let dialog = Dialog(L.text("capture.denied"), size: CGSize(width: 468, height: 226),
                            confirm: L.text("capture.settings"), floating: true)
        dialog.addHeading(image: Style.icon("camera.viewfinder", size: 22),
                          detail: L.text("capture.permission"), height: 94)
        dialog.routeReview()
        return dialog
    }
    private func accessHelp() {
        guard accessAlert == nil else { focusDialog(); return }
        let dialog = Self.permissionDialog()
        accessAlert = dialog
        dialog.completion = { [weak self, weak dialog] accepted in
            guard let self, let dialog, accessAlert === dialog else { return }
            accessAlert = nil
            if accepted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
        dialog.center()
        dialog.makeKeyAndOrderFront(nil)
        dialog.makeFirstResponder(dialog.cancel)
    }

    // ScreenCaptureKit makes no stacking-order guarantee. Match only the
    // eligible windows by ID against the system's front-to-back ordering.
    static func windowFrames(_ windows: [SCWindow]) -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else {
            return windows.map(\.frame)
        }
        let frames = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, $0.frame) })
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0 else { return nil }
            return frames[id]
        }
    }

    func start(autoSnap: Bool = true, including panel: NSWindow? = nil) {
        guard !active else { focusDialog(); return }
        receipt?.orderOut(nil); receipt = nil
        if !CGPreflightScreenCaptureAccess() {
            // Do not put an application alert over the asynchronous system prompt.
            let key = "PimTapRequestedScreenAccess"
            if UserDefaults.standard.bool(forKey: key) { accessHelp() }
            else {
                UserDefaults.standard.set(true, forKey: key)
                _ = CGRequestScreenCaptureAccess()
            }
            return
        }
        sourcePanel = CaptureWindows.activePanel(panel)
        restoreKey = sourcePanel?.isKeyWindow == true
        let token = session
        loading = Task { [weak self] in
            guard let self else { return }
            defer { if session == token { loading = nil } }
            do {
                try await Task.sleep(for: .milliseconds(110))
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard token == session else { return }
                sourcePanel = CaptureWindows.activePanel(sourcePanel)
                let windows = try CaptureWindows(content, including: sourcePanel)
                let ordered = Self.windowFrames(windows.candidates)
                for screen in NSScreen.screens {
                    try Task.checkCancellation()
                    guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                          let display = content.displays.first(where: { $0.displayID == id }) else { continue }
                    let filter = windows.filter(for: display)
                    let config = SCStreamConfiguration()
                    let scale = screen.backingScaleFactor
                    config.width = Int(screen.frame.width * scale); config.height = Int(screen.frame.height * scale)
                    config.showsCursor = false
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    try Task.checkCancellation()
                    guard token == session else { return }
                    let panel = CapturePanel(title: L.text("capture.title"), size: screen.frame.size, floating: true)
                    panel.coversDisplay = true
                    panel.setFrame(screen.frame, display: false)
                    panel.level = .screenSaver; panel.hasShadow = false; panel.acceptsMouseMovedEvents = true
                    let canvas = CaptureCanvas(image: image, size: screen.frame.size, autoSnap: autoSnap)
                    let origin = display.frame.origin
                    canvas.windows = ordered.compactMap { window in
                        let frame = window.offsetBy(dx: -origin.x, dy: -origin.y).intersection(canvas.bounds)
                        return frame.width > 20 && frame.height > 20 ? frame : nil
                    }
                    panel.contentView = canvas; panel.delegate = self
                    canvas.perform = { [weak self, weak canvas] action in
                        guard let self, let canvas, let target = surfaces.first(where: { $0.canvas === canvas }) else { return }
                        handle(action, on: target)
                    }
                    canvas.onManualRegion = { [weak self, weak canvas] in
                        for surface in self?.surfaces ?? [] where surface.canvas !== canvas { surface.canvas.disableAutoSnap() }
                    }
                    canvas.activate = { [weak self, weak canvas] hover in
                        guard let self, let canvas else { return }
                        if hover && surfaces.contains(where: { $0.canvas.active && !$0.canvas.canPreview }) { return }
                        focus(canvas)
                    }
                    panel.intercept = { [weak canvas] event in canvas?.key(event) ?? false }
                    surfaces.append(Surface(panel: panel, canvas: canvas, displayID: id, scale: scale))
                }
                let mouse = NSEvent.mouseLocation
                guard let current = surfaces.first(where: { $0.panel.frame.contains(mouse) }) ?? surfaces.first else { throw CocoaError(.fileReadUnknown) }
                for surface in surfaces { surface.panel.orderFrontRegardless() }
                focus(current.canvas)
                current.canvas.previewWindow(at: current.canvas.convert(current.panel.convertPoint(fromScreen: mouse), from: nil))
            } catch {
                guard token == session else { return }
                clearSelection()
                if Self.denied(error) { accessHelp() } else { notify(L.text("capture.unavailable")) }
            }
        }
    }

    static func denied(_ error: Error) -> Bool {
        let failure = error as NSError
        return !CGPreflightScreenCaptureAccess() || (failure.domain == SCStreamErrorDomain && failure.code == -3801)
    }

    private var switchingDisplay = false
    private func focus(_ canvas: CaptureCanvas) {
        switchingDisplay = true
        defer { switchingDisplay = false }
        for surface in surfaces { surface.canvas.active = surface.canvas === canvas }
        canvas.window?.makeKeyAndOrderFront(nil)
        canvas.window?.makeFirstResponder(canvas)
    }
    func windowDidResignKey(_ notification: Notification) {
        guard !switchingDisplay, picker == nil, saving == nil else { return }
        // A click on another display belongs to the same selection session.
        if let event = NSApp.currentEvent, event.type == .leftMouseDown,
           surfaces.contains(where: { $0.panel === event.window }) { return }
        clearSelection()
    }
    private func clearSelection(restore: Bool = false) {
        let old = surfaces; surfaces = []
        for surface in old { surface.panel.delegate = nil; surface.panel.orderOut(nil) }
        if restore && restoreKey, let sourcePanel { Self.restoreFocus(to: sourcePanel) }
        sourcePanel = nil
        restoreKey = false
    }
    static func restoreFocus(to window: NSWindow) {
        guard window.isVisible, window.isOnActiveSpace, !window.isKeyWindow, NSApp.keyWindow == nil else { return }
        window.makeKey()
    }
    @objc func clear() {
        session = UUID()
        accessAlert?.end(false)
        accessAlert = nil
        loading?.cancel(); loading = nil
        saving?.cancel(); saving = nil
        picker?.cancel(nil); picker = nil
        receipt?.orderOut(nil); receipt = nil
        clearSelection()
        player?.close(); player = nil
        pin?.close(); pin = nil
    }
    private func handle(_ action: CaptureAction, on surface: Surface) {
        if action == .close { clearSelection(restore: true); return }
        let canvas = surface.canvas
        guard !canvas.selection.isEmpty else { return }
        if action == .scroll || action == .record {
            let area = canvas.selection
            guard area.width >= 48, area.height >= 48 else { notify(L.text("capture.small")); return }
            let frame = surface.panel.frame
            let rect = CGRect(x: frame.minX + area.minX, y: frame.maxY - area.maxY, width: area.width, height: area.height)
            let view = CapturePlayer(frame: rect, fps: action == .record ? canvas.fps : nil, sourcePanel: sourcePanel)
            view.permissionDenied = { [weak self, weak view] in
                guard let self, let view, view === player else { return }
                view.close(); player = nil; accessHelp()
            }
            view.perform = { [weak self, weak view] action, images, fps in
                guard let self, let view, view === player else { return }
                if action == .close { view.close(); player = nil; return }
                export(action, images: images, fps: fps, source: view.panel, frame: rect)
            }
            // The user may switch to a different app to scroll or record.
            // Release the still selection without taking focus back from it.
            clearSelection()
            player = view
            view.start(displayID: surface.displayID, area: area, scale: surface.scale)
            return
        }
        guard let result = canvas.flattened() else { notify(L.text("capture.failed")); return }
        export(action, images: [result], fps: nil, source: surface.panel,
               frame: surface.panel.convertToScreen(canvas.convert(canvas.selection, to: nil)))
    }

    private func export(_ action: CaptureAction, images: [CGImage], fps: Int?, source: KeyPanel, frame: CGRect) {
        guard saving == nil, picker == nil, let first = images.first else { return }
        let fromPin = pin?.panel === source
        let token = session
        func finish() {
            if !fromPin { clearSelection(restore: action != .pin); player?.close(); player = nil }
        }
        if action == .pin {
            finish(); pin?.close()
            let pinned = CapturePin(image: first, frame: frame)
            pinned.perform = { [weak self, weak pinned] id in
                guard let self, let pinned, pin === pinned else { return }
                if id == .close { pinned.close(); pin = nil }
                else { export(id, images: [first], fps: nil, source: pinned.panel, frame: frame) }
            }
            pin = pinned; pinned.show()
            return
        }
        let filename = CaptureFiles.filename(gif: fps != nil)
        let directory = directory()
        saving = Task { [weak self] in
            guard let self, token == session else { return }
            defer { if token == session { saving = nil } }
            guard source.isVisible, !Task.isCancelled else { return }
            // A sheet attached to a bottom-edge floating bar can extend off screen.
            // Hide the source, retain the draft and re-open it on cancellation or failure.
            let preview = player?.panel === source ? player : nil
            preview?.suspendPreview()
            if !fromPin { for surface in surfaces { surface.panel.orderOut(nil) } }
            source.orderOut(nil)
            @MainActor func restore() {
                guard token == session else { return }
                if !fromPin { for surface in surfaces { surface.panel.orderFrontRegardless() } }
                source.makeKeyAndOrderFront(nil)
                preview?.restorePreview()
            }
            var destination: URL?
            if action == .saveAs {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [fps == nil ? .png : .gif]
                panel.nameFieldStringValue = filename
                panel.directoryURL = CaptureFiles.pickerDirectory(directory)
                picker = panel
                prepareDialog(panel)
                let response = await panel.begin()
                guard token == session else { return }
                picker = nil
                guard response == .OK, let url = panel.url else { restore(); return }
                destination = url
            }
            do {
                notify(L.text("capture.exporting"), persistent: true)
                let encoding = Task.detached(priority: .userInitiated) { try CaptureFiles.encode(images, fps: fps) }
                let data = try await withTaskCancellationHandler { try await encoding.value } onCancel: { encoding.cancel() }
                guard token == session, !Task.isCancelled else { return }
                let receipt: String
                if action == .copy {
                    guard ClipBoard.write(Clip(png: data), to: .general, rich: false) else { throw CocoaError(.fileWriteUnknown) }
                    receipt = L.text("capture.copied")
                } else {
                    let chosen = destination
                    let saved = try await Task.detached(priority: .userInitiated) {
                        if let chosen { try data.write(to: chosen, options: .atomic); return chosen }
                        return try CaptureFiles.save(data, named: filename, in: directory)
                    }.value
                    receipt = L.text("capture.saved", saved.lastPathComponent)
                }
                guard token == session else { return }
                finish()
                if fromPin { restore() }
                notify(receipt)
            } catch {
                guard token == session else { return }
                restore()
                notify(action == .copy ? L.text("capture.failed") : L.text("capture.saveError",error.localizedDescription))
            }
        }
    }
    private func notify(_ message: String, persistent: Bool = false) {
        receipt?.orderOut(nil)
        let surface = FloatingSurface()
        let label = Style.paragraph(message, size: 13, weight: .medium, color: .labelColor)
        let height = max(42, ceil(label.cell?.cellSize(forBounds: CGRect(x:0,y:0,width:368,height:300)).height ?? 44) + 24)
        let panel = KeyPanel(title: message, size: CGSize(width: 396, height: height), floating: true)
        receipt = panel
        panel.contentView = surface
        surface.addSubview(label); label.place(14, 12, 368, height - 22)
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        if let area = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x:area.midX-198, y:area.maxY-height-80))
        }
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        if !persistent {
            Task { [weak self, weak panel] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, receipt === panel else { return }
                panel?.orderOut(nil); receipt = nil
            }
        }
    }
}
