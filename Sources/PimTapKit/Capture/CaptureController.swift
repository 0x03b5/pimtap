import AppKit
@preconcurrency import ScreenCaptureKit

/// Exclude the entire host except for the specific panel the user left visible.
/// Re-resolve the ID on every stream start so capture controls never enter the feed.
struct CaptureWindows {
    private let owners: [SCRunningApplication]
    let included: [SCWindow]
    let candidates: [SCWindow]

    // AppKit can composite a modal alert into an oversized glass child. Only
    // substitute that direct child if the alert itself is absent on screen.
    struct ModalBacking: Sendable {
        let id: CGWindowID
        let bounds: CGRect

        @MainActor init?(_ panel: NSWindow?) {
            guard let panel, panel === NSApp.modalWindow, let top = NSScreen.screens.first?.frame.maxY,
                  let child = panel.childWindows?.first(where: {
                      $0.level == panel.level && $0.frame.contains(panel.frame) && activePanel($0) != nil
                  }), let id = CGWindowID(exactly: child.windowNumber) else { return nil }
            self.id = id
            var frame = panel.frame
            frame.origin.y = top - frame.maxY
            bounds = frame
        }
    }

    // An ordered window can still be on another Space. Only the current
    // desktop may contribute a panel to an on-screen capture.
    @MainActor static func activePanel(_ panel: NSWindow?) -> NSWindow? {
        guard let panel, panel.isVisible, panel.isOnActiveSpace, !panel.isMiniaturized else { return nil }
        return panel
    }

    @MainActor static func foregroundPanel() -> NSWindow? {
        // Nonactivating panels can temporarily lose key status while a menu is tracking.
        func eligible(_ window: NSWindow?) -> Bool {
            guard let panel = activePanel(window) as? KeyPanel else { return false }
            return panel.sharingType != .none && !(panel is CapturePanel)
        }
        if eligible(NSApp.keyWindow) { return NSApp.keyWindow }
        return NSApp.orderedWindows.first(where: eligible) ?? NSApp.windows.first(where: eligible)
    }

    @MainActor static func parentIDs(of source: NSWindow?) -> Set<CGWindowID> {
        var ids = Set<CGWindowID>()
        var parent = source?.parent
        while let window = activePanel(parent), window.sharingType != .none, let id = CGWindowID(exactly: window.windowNumber) {
            ids.insert(id)
            parent = window.parent
        }
        return ids
    }

    static func isTarget(_ windowID: CGWindowID, own: Bool, layer: Int, including sourceID: CGWindowID?) -> Bool {
        own ? windowID == sourceID : layer == 0
    }

    @MainActor init(_ content: SCShareableContent, including panel: NSWindow?, streaming: Bool = false) throws {
        let source = Self.activePanel(panel)
        let id = source.flatMap { CGWindowID(exactly: $0.windowNumber) }
        try self.init(content, panelID: id, backing: ModalBacking(source), parentIDs: Self.parentIDs(of: source), menuIDs: [], requireHost: streaming || Self.hasVisiblePanel)
    }

    @MainActor static var hasVisiblePanel: Bool {
        NSApp.windows.contains { $0 is KeyPanel && activePanel($0) != nil }
    }

    init(_ content: SCShareableContent, panelID: CGWindowID?, backing: ModalBacking? = nil,
         parentIDs: Set<CGWindowID> = [], menuIDs: Set<CGWindowID>, requireHost: Bool) throws {
        var id = panelID
        if let panelID, let backing, !content.windows.contains(where: { $0.windowID == panelID && $0.isOnScreen }) {
            id = backing.id
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let host = content.applications.first { $0.processID == pid } ??
            content.windows.lazy.compactMap(\.owningApplication).first { $0.processID == pid }
        // A hidden launcher can have no shareable windows. If we do have a
        // visible panel, never fall back to capturing the host unfiltered.
        if host == nil && (requireHost || id != nil || !menuIDs.isEmpty) {
            throw CocoaError(.fileReadUnknown)
        }
        owners = host.map { [$0] } ?? []
        candidates = content.windows.filter { window in
            guard window.isOnScreen else { return false }
            let own = window.owningApplication?.processID == pid
            return (own && (menuIDs.contains(window.windowID) || parentIDs.contains(window.windowID))) ||
                Self.isTarget(window.windowID, own: own, layer: window.windowLayer, including: id)
        }
        included = candidates.filter { $0.owningApplication?.processID == pid }
        if let id, !included.contains(where: { $0.windowID == id }) { throw CocoaError(.fileReadUnknown) }
        if !menuIDs.isEmpty && !included.contains(where: { menuIDs.contains($0.windowID) }) { throw CocoaError(.fileReadUnknown) }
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
    private let airDrop = CaptureAirDrop()
    private var picker: NSSavePanel?
    private var player: CapturePlayer?
    private var pin: CapturePin?
    private var receipt: KeyPanel?
    private var accessAlert: Dialog?
    var sourceReleased: ((NSWindow) -> Void)?
    var directory: () -> URL? = { nil }
    var screenshotCopied: ((Data) -> String?)?
    var active: Bool { accessAlert != nil || loading != nil || !surfaces.isEmpty || player != nil || picker != nil || saving != nil }

    func copyScreenshot(_ png: Data, to board: NSPasteboard) throws -> String {
        guard ClipBoard.write(Clip(png: png), to: board, rich: false) else { throw CocoaError(.fileWriteUnknown) }
        return screenshotCopied?(png) ?? L.text("capture.copied")
    }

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
    func focusDialog(resumeCapture: Bool = false) {
        if let picker {
            NSApp.activate(ignoringOtherApps: true)
            picker.makeKeyAndOrderFront(nil)
        } else if airDrop.active {
            // If the system picker closed without completing, a new screenshot
            // command can recover the draft. Other shortcuts only refocus it.
            if resumeCapture && (NSApp.keyWindow == nil || NSApp.keyWindow is KeyPanel) { airDrop.cancel() }
            NSApp.activate(ignoringOtherApps: true)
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
    nonisolated static func windowFrames(_ windows: [SCWindow], bounds: [CGWindowID: CGRect] = [:]) -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else {
            return windows.map { bounds[$0.windowID] ?? $0.frame }
        }
        let frames = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, bounds[$0.windowID] ?? $0.frame) })
        return list.compactMap { info in
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0 else { return nil }
            return frames[id]
        }
    }

    private weak var pendingMenu: NSMenu?
    func menuDidClose() {
        // The user dismissed the menu before the snapshot was ready.
        guard pendingMenu != nil else { return }
        pendingMenu = nil
        session = UUID()
        loading?.cancel(); loading = nil
        clearSelection()
    }

    var languageActions: () -> [CaptureAction] = { [] }
    var recognize: ((CGImage, Bool) -> Void)?
    private var recapture: ((CGImage, Bool) -> Void)?
    var selectionEnded: (() -> Void)?
    private var primaryAction: CaptureAction = .copy

    func start(autoSnap: Bool = true, including panel: NSWindow? = nil, menu: NSMenu? = nil, primary: CaptureAction = .copy,
               recapture: ((CGImage, Bool) -> Void)? = nil) {
        guard !active else { focusDialog(); return }
        primaryAction = primary
        receipt?.orderOut(nil); receipt = nil
        if !CGPreflightScreenCaptureAccess() {
            menu?.cancelTrackingWithoutAnimation()
            let token = session
            RunLoop.main.perform(inModes: [.default, .modalPanel]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.session == token, !self.active else { return }
                    let key = "PimTapRequestedScreenAccess"
                    if UserDefaults.standard.bool(forKey: key) { self.accessHelp() }
                    else {
                        UserDefaults.standard.set(true, forKey: key)
                        _ = CGRequestScreenCaptureAccess()
                    }
                }
            }
            return
        }
        self.recapture = recapture
        sourcePanel = CaptureWindows.activePanel(panel)
        restoreKey = sourcePanel?.isKeyWindow == true
        let token = session
        if let menu {
            let parents = CaptureWindows.parentIDs(of: sourcePanel)
            freezeMenu(menu, autoSnap: autoSnap) { screens, id, frames in
                try await CaptureStill.freeze(screens, panelID: id, parentIDs: parents, menus: frames, requireHost: true)
            }
            return
        }
        loading = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(110))
                sourcePanel = CaptureWindows.activePanel(sourcePanel)
                let screens = NSScreen.screens.compactMap { CaptureStill.Screen($0) }
                let id = sourcePanel.flatMap { CGWindowID(exactly: $0.windowNumber) }
                let stills = try await CaptureStill.freeze(screens, panelID: id, backing: CaptureWindows.ModalBacking(sourcePanel),
                                                           parentIDs: CaptureWindows.parentIDs(of: sourcePanel), menus: [:], requireHost: CaptureWindows.hasVisiblePanel)
                present(.success(stills), token: token, autoSnap: autoSnap)
            } catch { present(.failure(error), token: token, autoSnap: autoSnap) }
        }
    }

    func freezeMenu(_ menu: NSMenu, autoSnap: Bool,
                    snapshot: @escaping @Sendable ([CaptureStill.Screen], CGWindowID?, [CGWindowID: CGRect]) async throws -> [CaptureStill]) {
        let token = session
        pendingMenu = menu
        let screens = NSScreen.screens.compactMap { CaptureStill.Screen($0) }
        let id = sourcePanel.flatMap { CGWindowID(exactly: $0.windowNumber) }
        let frames = CaptureStill.menuFrames()
        loading = Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<[CaptureStill], Error>
            do {
                guard !frames.isEmpty else { throw CocoaError(.fileReadUnknown) }
                result = .success(try await snapshot(screens, id, frames))
            } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            RunLoop.main.perform(inModes: [.eventTracking, .default]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.session == token, let menu = self.pendingMenu else { return }
                    self.pendingMenu = nil
                    menu.cancelTrackingWithoutAnimation()
                    RunLoop.main.perform(inModes: [.default]) { [weak self] in
                        MainActor.assumeIsolated { self?.present(result, token: token, autoSnap: autoSnap) }
                    }
                }
            }
        }
    }

    private func present(_ result: Result<[CaptureStill], Error>, token: UUID, autoSnap: Bool) {
        guard token == session else { return }
        defer { loading = nil }
        do {
            for still in try result.get() {
                let screen = still.screen, image = still.image
                let panel = CapturePanel(title: L.text("capture.title"), size: screen.frame.size, floating: true)
                panel.coversDisplay = true
                panel.setFrame(screen.frame, display: false)
                panel.level = .screenSaver; panel.hasShadow = false; panel.acceptsMouseMovedEvents = true
                let canvas = CaptureCanvas(image: image, size: screen.frame.size, autoSnap: autoSnap)
                canvas.languageActions = languageActions()
                canvas.primaryAction = canvas.languageActions.contains(primaryAction) ? primaryAction : .copy
                canvas.refresh()
                let origin = still.origin
                canvas.sourceFrame = still.sourceFrame?.offsetBy(dx: -origin.x, dy: -origin.y)
                canvas.windows = still.windows.compactMap { window in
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
                surfaces.append(Surface(panel: panel, canvas: canvas, displayID: screen.id, scale: screen.scale))
            }
            let mouse = NSEvent.mouseLocation
            guard let current = surfaces.first(where: { $0.panel.frame.contains(mouse) }) ?? surfaces.first else { throw CocoaError(.fileReadUnknown) }
            for surface in surfaces { surface.panel.orderFrontRegardless() }
            focus(current.canvas)
            current.canvas.previewWindow(at: current.canvas.convert(current.panel.convertPoint(fromScreen: mouse), from: nil))
        } catch {
            clearSelection()
            if Self.denied(error) { accessHelp() } else { notify(L.text("capture.unavailable")) }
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
    private func hideSurfaces() {
        let old = surfaces; surfaces = []
        for surface in old { surface.panel.delegate = nil; surface.panel.orderOut(nil) }
    }
    private func clearSelection(restore: Bool = false) {
        hideSurfaces()
        recapture = nil
        let previous = sourcePanel
        if restore && restoreKey, let sourcePanel { Self.restoreFocus(to: sourcePanel) }
        sourcePanel = nil
        restoreKey = false
        if let previous { sourceReleased?(previous) }
        let ended = selectionEnded
        selectionEnded = nil
        ended?()
    }
    static func restoreFocus(to window: NSWindow) {
        guard window.isVisible, window.isOnActiveSpace, !window.isKeyWindow, NSApp.keyWindow == nil else { return }
        window.makeKey()
    }
    @objc func clear() {
        session = UUID()
        pendingMenu = nil
        accessAlert?.end(false)
        accessAlert = nil
        loading?.cancel(); loading = nil
        saving?.cancel(); saving = nil
        airDrop.cancel()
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
                view.close(); player = nil; clearSelection(); accessHelp()
            }
            view.perform = { [weak self, weak view] action, images, fps in
                guard let self, let view, view === player else { return }
                if action == .close { view.close(); player = nil; clearSelection(); return }
                export(action, images: images, fps: fps, source: view.panel, frame: rect)
            }
            // The user may switch to a different app to scroll or record.
            // Release the still selection without taking focus back from it.
            hideSurfaces()
            restoreKey = false
            player = view
            view.start(displayID: surface.displayID, area: area, scale: surface.scale)
            return
        }
        if action.readsText {
            guard languageActions().contains(action), let image = canvas.recognitionImage(), let recognize = recapture ?? recognize else {
                notify(L.text("capture.failed")); return
            }
            clearSelection()
            recognize(image, action == .translate)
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
        let directory = action == .save || action == .saveAs ? directory() : nil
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
                if action == .airDrop { NSApp.activate(ignoringOtherApps: true) }
                if !fromPin { for surface in surfaces { surface.panel.orderFrontRegardless() } }
                source.makeKeyAndOrderFront(nil)
                preview?.restorePreview()
            }
            var destination: URL?
            if action == .saveAs {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [fps == nil ? .png : .gif]
                panel.nameFieldStringValue = CaptureFiles.filename(gif: fps != nil)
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
                if action == .airDrop {
                    receipt?.orderOut(nil); receipt = nil
                    NSApp.activate(ignoringOtherApps: true)
                    let outcome = await airDrop.share(CaptureAirDrop.Payload(data, gif: fps != nil))
                    guard token == session else { return }
                    if outcome == .shared { finish() }
                    if fromPin || outcome != .shared { restore() }
                    if outcome == .failed { notify(L.text("capture.airDropError")) }
                    return
                }
                let message: String
                if action == .copy {
                    message = try copyScreenshot(data, to: .general)
                } else {
                    let filename = CaptureFiles.filename(gif: fps != nil)
                    let chosen = destination
                    let saved = try await Task.detached(priority: .userInitiated) {
                        if let chosen { try data.write(to: chosen, options: .atomic); return chosen }
                        return try CaptureFiles.save(data, named: filename, in: directory)
                    }.value
                    message = L.text("capture.saved", saved.lastPathComponent)
                }
                guard token == session else { return }
                finish()
                if fromPin { restore() }
                notify(message)
            } catch {
                guard token == session else { return }
                restore()
                if action == .airDrop { notify(L.text("capture.airDropError")) }
                else { notify(action == .copy ? L.text("capture.failed") : L.text("capture.saveError",error.localizedDescription)) }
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
