#if DEBUG
import AppKit
import UniformTypeIdentifiers
@preconcurrency import ScreenCaptureKit
@testable import PimTapKit

extension NativeChecks {
    // Leave the updater unstarted so this exercises a real modal alert offline.
    @available(macOS 14.4, *)
    private func captureUpdateAlert() async throws {
        let updates = AppUpdates()
        let timeout = Timer(timeInterval: 5, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.abortModal() }
        }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        defer {
            timeout.invalidate()
            if NSApp.modalWindow != nil { NSApp.abortModal() }
        }
        updates.check()
        try await eventually("Screenshot task runs while the update alert is open") { updates.screenshotWindow != nil }
        guard let window = updates.screenshotWindow, window === NSApp.modalWindow else { throw SmokeFailure("Missing update alert") }
        try await Task.sleep(for: .milliseconds(300))
        let content = try await SCShareableContent.currentProcess
        let windows = try CaptureWindows(content, including: window)
        let backing = CaptureWindows.ModalBacking(window)
        let bounds = backing.map { [$0.id: $0.bounds] } ?? [:]
        let frames = CaptureController.windowFrames(windows.included, bounds: bounds)
        try check(windows.included.count == 1 && frames.first?.size == window.frame.size,
                  "Snap to the update alert without glass padding or other host windows")
        NSApp.abortModal()
        try await eventually("Dismissal releases the alert capture target") { updates.screenshotWindow == nil }
    }

    /// Inspect only the fixture process. No display images or user data are read.
    @available(macOS 14.4, *)
    private func captureHostChecks(_ folder: URL) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PreferenceStore(directory: directory)
        try check(store.update {
            $0.configured = true; $0.searchHome = false; $0.captureKey = .capture
            $0.directCalculation = true
            $0.captureDirectory = URL(fileURLWithPath: "/Users/Example/Pictures/截图", isDirectory: true)
        }, "Isolated screenshot preferences")
        let board = NSPasteboard.withUniqueName()
        let launcher = PimTapController(store: store, pasteboard: board, projects: ProjectCatalog(home: directory), faviconSupport: directory)
        let settings = Settings(store: store, keys: HotKeys())
        let overlay = CapturePanel(title: "Test", size: CGSize(width: 110, height: 68), floating: true)
        overlay.backgroundColor = .windowBackgroundColor
        // Keep the fixture deterministic even when the user is typing in another app.
        for panel in [launcher.panel as KeyPanel, settings.panel, overlay] {
            panel.ignoresMouseEvents = true
            panel.intercept = { _ in true }
        }
        defer { overlay.orderOut(nil); settings.close(); launcher.dismiss(restore: false); board.releaseGlobally() }
        if CommandLine.arguments.contains("--offscreen") {
            try await openWithChecks(launcher) { window, name in
                guard let view = window.contentView else { throw SmokeFailure("Missing app picker view") }
                try self.capture(view, name + "-" + L.language)
                try await Task.sleep(for: .milliseconds(220))
                let content = try await SCShareableContent.currentProcess
                let windows = try CaptureWindows(content, including: window)
                try self.check(windows.included.map { $0.windowID } == [CGWindowID(window.windowNumber)],
                               "ScreenCaptureKit includes only the dialog, excluding the launcher")
            }
            return
        }
        func verify(_ window: NSWindow, _ name: String) async throws {
            try await eventually("Fixture panel is key") { window.isVisible && window.isKeyWindow }
            overlay.setFrameOrigin(CGPoint(x: window.frame.midX, y: window.frame.midY))
            overlay.order(.below, relativeTo: window.windowNumber)
            try await Task.sleep(for: .milliseconds(220))
            let content = try await SCShareableContent.currentProcess
            let id = CGWindowID(window.windowNumber)
            let overlayID = CGWindowID(overlay.windowNumber)
            try check(content.windows.contains { $0.windowID == overlayID && $0.isOnScreen }, "Fixture overlay is present before filtering")
            let windows = try CaptureWindows(content, including: window)
            try check(windows.included.map(\.windowID) == [id], "Only the requested host panel is included")
            try check(!windows.candidates.contains { $0.windowID == overlayID } && CaptureController.windowFrames(windows.included).count == 1,
                      "Floating panel is a window snap target, overlay is excluded")
            let hidden = try CaptureWindows(content, including: nil)
            try check(hidden.included.isEmpty && !hidden.candidates.contains { [id, overlayID].contains($0.windowID) },
                      "No panel leaks into ordinary screenshots")
            let stream = try CaptureWindows(content, including: window, streaming: true)
            try check(stream.included.map(\.windowID) == [id], "Long screenshots and GIFs retain only the requested panel")
            if #available(macOS 15.2, *), let displayID = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
               let screen = content.displays.first(where: { $0.displayID == displayID }) {
                let filter = windows.filter(for: screen)
                try check(filter.includedWindows.contains { $0.windowID == id } &&
                          !filter.includedWindows.contains { $0.windowID == overlayID }, "ScreenCaptureKit includes the panel exception")
            }
            if CommandLine.arguments.contains("--owned-window") {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l" + String(id), folder.appendingPathComponent(name + "-" + L.language + ".png").path]
                try process.run(); process.waitUntilExit()
                try check(process.terminationStatus == 0, "Capture the fixture window only")
            }
            overlay.makeKeyAndOrderFront(nil)
            try await eventually("Overlay takes focus") { overlay.isKeyWindow }
            try check(window.isVisible, "Source remains visible while selecting")
            overlay.orderOut(nil)
            CaptureController.restoreFocus(to: window)
            try await eventually("Focus returns to source") { window.isKeyWindow }
        }
        launcher.show()
        launcher.navigate { launcher.session.type("128 * 3") }
        launcher.view.top.performClick(nil)
        try check(launcher.pinned && launcher.prepareForScreenshot() === launcher.panel, "Pinned launcher is retained")
        try await verify(launcher.panel, "pinned-search")
        try check(launcher.hasSession && launcher.session.text == "128 * 3", "Pinned query survives selection")
        launcher.suspendPanel()
        settings.show(.capture)
        let captureKeys: [HotTarget] = [.capture, .language(.scan), .language(.jtfy)]
        try check(captureKeys.allSatisfy { !settings.handlesShortcut($0) } && settings.handlesShortcut(.launcher)
                  && settings.handlesShortcut(.language(.chat)), "Only screenshot shortcuts pass through settings")
        settings.takingScreenshot = { overlay.isVisible }
        settings.select(.capture)
        try await verify(settings.panel, "settings")
        try check(settings.hasCandidate && launcher.suspended, "Unsaved shortcut and suspended search survive")
        settings.resetCandidate()
        settings.recorder?.performClick(nil)
        try check(settings.recording && captureKeys.allSatisfy { settings.handlesShortcut($0) }, "Shortcut recording has priority")
        settings.handleRegisteredShortcut(.capture)
        try check(settings.candidate == .capture && !settings.recording, "Shortcut recorder receives the key")
        settings.close()
        launcher.resume()
        try check(launcher.hasSession && launcher.session.text == "128 * 3", "Closing settings restores the search")
        launcher.pinned = false
        try check(launcher.prepareForScreenshot(keepVisible: true) === launcher.panel, "Screenshot shortcut keeps an unpinned search")
        launcher.takingScreenshot = { true }
        try await verify(launcher.panel, "unpinned-search")
        launcher.takingScreenshot = { false }
        try check(launcher.hasSession && launcher.session.text == "128 * 3", "Unpinned search survives screenshot focus")
        try check(launcher.prepareForScreenshot() == nil && !launcher.hasSession && !launcher.panel.isVisible, "Ordinary launcher still hides")
        try await openWithChecks(launcher, verify: verify)
    }

    private func openWithChecks(_ launcher: PimTapController, verify: (NSWindow, String) async throws -> Void) async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let folder = URL(fileURLWithPath: "/private/tmp/PimTap-" + UUID().uuidString.prefix(8), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(L.language == "en" ? "Review notes.txt" : "评审纪要.txt")
        try "Sample".write(to: url, atomically: true, encoding: .utf8)
        guard let file = DiskObject.read(url) else { throw SmokeFailure("Missing test file") }
        try check(launcher.store.update { $0.fileRoots = [folder]; $0.pins = [file] }, "Isolated Open With target")
        var opened: [URL] = []
        var defaults: [URL] = []
        launcher.openFile = { target, app in
            guard target == url, let app else { throw SmokeFailure("Unexpected open request") }
            opened.append(app)
        }
        launcher.setDefaultApplication = { app, type in
            guard app == opened.last, type == .plainText else { throw SmokeFailure("Wrong app or type") }
            defaults.append(app)
        }
        func present() throws -> FileOpenDialog {
            launcher.show()
            launcher.session.quick(true)
            try check(launcher.handle(event(31, flags: .command, chars: "o")), "Command-O opens the app picker")
            guard let dialog = launcher.openDialog as? FileOpenDialog else { throw SmokeFailure("Missing Open With dialog") }
            try check(dialog.makeDefault.isEnabled && dialog.requestedDefault == nil, "Open With starts in one-time mode")
            return dialog
        }
        var tracking: [Bool] = []
        launcher.onAppMenuTracking = { tracking.append($0) }
        let dialog = try present()
        guard let chooser = dialog.firstResponder as? NSPopUpButton else { throw SmokeFailure("Missing app picker focus") }
        dialog.appearance = NSAppearance(named: .aqua)
        print("Open With on \(ProcessInfo.processInfo.operatingSystemVersionString), scale \(dialog.backingScaleFactor)")
        try check(launcher.allowsScreenshot && launcher.prepareForScreenshot(keepVisible: true) === dialog, "Screenshot targets the file dialog")
        try await verify(dialog, "open-with-light")
        var popupVisible = false
        let closePopup: @MainActor @Sendable () -> Void = {
            popupVisible = dialog.trackingMenu === chooser.menu && !CaptureStill.menuFrames().isEmpty
            chooser.menu?.cancelTrackingWithoutAnimation()
        }
        let timer = Timer(timeInterval: 0.35, repeats: false) { _ in
            MainActor.assumeIsolated { closePopup() }
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
        chooser.performClick(nil)
        timer.invalidate()
        try check(popupVisible && tracking == [true, false] && dialog.trackingMenu == nil, "App popup participates in screenshot tracking")
        dialog.sendEvent(event(125))
        let choice = chooser.indexOfSelectedItem
        dialog.sendEvent(event(48))
        dialog.sendEvent(event(36))
        try check(dialog.firstResponder === dialog.makeDefault && dialog.requestedDefault == .plainText && opened.isEmpty,
                  "Return on the checkbox only toggles it")
        dialog.appearance = NSAppearance(named: .darkAqua)
        try await verify(dialog, "open-with-dark")
        try check(chooser.indexOfSelectedItem == choice && dialog.makeDefault.state == .on && dialog.firstResponder === dialog.makeDefault,
                  "Screenshot preserves app selection, checkbox and focus")
        dialog.sendEvent(event(53))
        try check(opened.isEmpty && defaults.isEmpty && launcher.selected?.id == file.id, "Cancel preserves the original file")
        let once = try present()
        once.sendEvent(event(36))
        await launcher.executionTask?.value
        try check(opened.count == 1 && defaults.isEmpty, "One-time open leaves system associations alone")
        let always = try present()
        always.sendEvent(event(125))
        always.sendEvent(event(48))
        always.sendEvent(event(49))
        always.sendEvent(event(48))
        always.sendEvent(event(36))
        await launcher.executionTask?.value
        try check(opened.count == 2 && defaults == [opened[1]], "Checked open applies the chosen app after opening")
        launcher.setDefaultApplication = { _, _ in throw CocoaError(.userCancelled) }
        let denied = try present()
        denied.makeDefault.performClick(nil)
        denied.ok.performClick(nil)
        await launcher.executionTask?.value
        try check(opened.count == 3 && launcher.view.toast.stringValue == L.text("execution.defaultAppFailed"), "Partial success is reported without reopening")
        launcher.openFile = { _, _ in throw CocoaError(.fileReadNoPermission) }
        launcher.setDefaultApplication = { app, _ in defaults.append(app) }
        let failed = try present()
        failed.makeDefault.performClick(nil)
        failed.ok.performClick(nil)
        await launcher.executionTask?.value
        try check(defaults.count == 1 && launcher.view.toast.stringValue == L.text("execution.actionFailedCheckPermissionsOr"), "Failed open cannot change defaults")
        launcher.confirm("Test", detail: "Test", button: "Test") {}
        try check(launcher.openDialog != nil && !launcher.allowsScreenshot, "Other dialogs keep shortcut priority")
    }

    /// Supply only a generated background. Limit the screenshot filter to our own test window.
    func captureChecks() async throws {
        guard #available(macOS 14.4, *) else { throw SmokeFailure("requires macOS 14.4") }
        if CommandLine.arguments.contains("--capture-update") {
            try await captureUpdateAlert()
            return
        }
        guard let path = ProcessInfo.processInfo.environment["PIMTAP_CAPTURE_FIXTURE"],
              let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect:nil,context:nil,hints:nil)
        else { throw SmokeFailure("Missing synthetic fixture") }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        if CommandLine.arguments.contains("--capture-menu") {
            try await captureMenuChecks(folder)
            return
        }
        if CommandLine.arguments.contains("--capture-host") {
            try await captureHostChecks(folder)
            return
        }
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
        let actions = compact.subviews.compactMap { $0 as? CaptureBar }.first { $0.buttons[.airDrop] != nil }
        try check(actions?.frame.height == 86 && actions?.buttons[.scroll]?.frame.minY == actions?.buttons[.gif]?.frame.minY,
                  "Narrow capture toolbar keeps scrolling and GIF together on two rows")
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
        for gif in [false, true] {
            let bar = CaptureBar(limit: 390)
            CapturePlayer.resultActions(in: bar, gif: gif)
            bar.action(.close)
            let output = CapturePanel(title: "Fixture", size: bar.frame.size, floating: true)
            output.contentView = bar
            output.center(); output.makeKeyAndOrderFront(nil)
            defer { output.orderOut(nil) }
            try check(bar.buttons[.airDrop]?.accessibilityLabel() == CaptureAction.airDrop.label &&
                      bar.buttons[gif ? .save : .copy]?.prominent == true, "AirDrop keeps the original Return action")
            try await snapshot(output, gif ? "gif-result" : "long-result")
        }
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
