#if DEBUG
import AppKit
@preconcurrency import ScreenCaptureKit
@testable import PimTapKit

private final class SampleBackdrop: NSView {
    var dense = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        if dense {
            for half in 0...1 {
                let x = CGFloat(half) * bounds.midX
                (half == 0 ? NSColor.white : .black).setFill()
                NSRect(x: x, y: 0, width: bounds.midX, height: bounds.height).fill()
                for y in stride(from: 0, to: Int(bounds.height), by: 17) {
                    ("SAMPLE 1234567890  测试文字 ABCD 0123456789  示例背景" as NSString).draw(at: NSPoint(x: x+2, y: CGFloat(y)),
                        withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .bold), .foregroundColor: half == 0 ? NSColor.black : .white])
                }
            }
            return
        }
        NSGradient(colors: [.systemBlue, .systemIndigo, .systemPink, .systemOrange])?.draw(in: bounds, angle: 28)
    }
}

// A real PDF exercises the system thumbnail provider and the normal preview path.
private final class SamplePage: NSView {
    var edition = ""
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        for (name, size, y) in [("评审纪要", 28.0, 226.0), (edition, 19.0, 193.0)] {
            (name as NSString).draw(at: NSPoint(x: 22, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.black])
        }
        NSColor.systemOrange.setFill()
        NSBezierPath(ovalIn: NSRect(x: 126, y: 92, width: 64, height: 64)).fill()
        for (color, start, mid, end) in [(NSColor.systemIndigo, 86.0, -20.0, 145.0), (.systemBlue, 102.0, 6.0, 54.0)] {
            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: 0, y: start))
            wave.curve(to: NSPoint(x: 238, y: end), controlPoint1: NSPoint(x: 65, y: mid), controlPoint2: NSPoint(x: 155, y: mid))
            wave.line(to: NSPoint(x: 238, y: 0))
            wave.line(to: .zero)
            color.setFill()
            wave.fill()
        }
    }
}

extension NativeChecks {
    @available(macOS 14.4, *)
    private func captureScene(panel: NSPanel, backdrop: NSWindow, tag: String) async throws {
        let content = try await SCShareableContent.currentProcess
        let windows = content.windows.filter { $0.windowID == panel.windowNumber || $0.windowID == backdrop.windowNumber }
        guard windows.count == 2, let front = windows.first(where: { $0.windowID == panel.windowNumber }),
              let screen = panel.screen, let display = content.displays.first(where: { $0.displayID == screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 })
        else { throw SmokeFailure("missing review windows or display") }
        let filter = SCContentFilter(display: display, including: windows)
        let config = SCStreamConfiguration()
        let rect = front.frame.insetBy(dx: -36, dy: -36)
        config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(rect.width * panel.backingScaleFactor)
        config.height = Int(rect.height * panel.backingScaleFactor)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try png?.write(to: URL(fileURLWithPath: ".build/Smoke/scene-" + tag + ".png"))
    }

    func reviewDocuments(in root: URL) throws -> [Hit] {
        let page = SamplePage(frame: NSRect(x: 0, y: 0, width: 238, height: 294))
        return try [("交付版", "", 12, 21), ("春季版", "", 3, 16), ("交付版", "附录", 12, 20), ("公共资料", "模板", 2, 12)].map { folder, suffix, month, day in
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("评审纪要" + suffix + ".pdf")
            page.edition = folder
            try page.dataWithPDF(inside: page.bounds).write(to: url)
            let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: day, hour: 10))!
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            guard let disk = DiskObject.read(url) else { throw SmokeFailure("sample PDF") }
            return Hit(Item(disk))
        }
    }

    func reviewAppearance(_ launcher: PimTapController, hits: [Hit]) async throws {
        let panel = launcher.panel, view = launcher.view, session = launcher.session
        let prefix = "glass-" + L.language + "-"
        var backdrop: NSWindow?
        func snapshot(_ tag: String, active: Bool = true) async throws {
            guard let content = panel.contentView, panel.isKeyWindow == active else { throw SmokeFailure("wrong review panel focus") }
            // Keep the pointer outside the fixture where space permits. Never move the user's pointer.
            let original = panel.frame, backgroundFrame = backdrop?.frame
            defer {
                if panel.frame != original { panel.setFrame(original, display: true) }
                if let backgroundFrame { backdrop?.setFrame(backgroundFrame, display: true) }
            }
            if original.contains(NSEvent.mouseLocation), let area = panel.screen?.visibleFrame {
                for x in [area.maxX - original.width - 40, area.minX + 40] {
                    var candidate = original
                    candidate.origin.x = x
                    guard area.contains(candidate), !candidate.contains(NSEvent.mouseLocation) else { continue }
                    panel.setFrame(candidate, display: true)
                    if let backgroundFrame { backdrop?.setFrame(backgroundFrame.offsetBy(dx: x - original.minX, dy: 0), display: true) }
                    break
                }
            }
            panel.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            try capture(content, prefix + tag)
            if #available(macOS 14.4, *), let backdrop {
                try await captureScene(panel: panel, backdrop: backdrop, tag: prefix + tag)
            }
            if CommandLine.arguments.contains("--window-images") {
                // Never request a screen or region capture. Only this fixture's own window is eligible.
                guard panel.isVisible, panel.windowNumber > 0 else { throw SmokeFailure("review window not visible") }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l" + String(panel.windowNumber), ".build/Smoke/window-" + prefix + tag + ".png"]
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { throw SmokeFailure("window capture unavailable") }
            }
            print("\(tag) · \(panel.frame.size) pt @\(panel.backingScaleFactor)x")
        }
        session.indexing = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.ignoresMouseEvents = true
        launcher.show()
        try await eventually("review window accepts input") { panel.isKeyWindow && view.input.editor != nil }
        if CommandLine.arguments.contains("--scene-images") {
            let frame = NSRect(x: panel.frame.minX, y: panel.frame.maxY - Style.fullSize.height,
                               width: panel.frame.width, height: Style.fullSize.height).insetBy(dx: -64, dy: -64)
            let background = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
            background.contentView = SampleBackdrop()
            background.level = panel.level
            background.ignoresMouseEvents = true
            background.order(.below, relativeTo: panel.windowNumber)
            backdrop = background
        }
        defer { backdrop?.orderOut(nil) }
        let matrix = CommandLine.arguments.contains("--display-matrix")
        if matrix {
            (backdrop?.contentView as? SampleBackdrop)?.dense = true
            for level in [0, 100, 70] {
                guard session.store.update({ $0.glassTransparency = level }) else { throw SmokeFailure("write glass level") }
                launcher.render()
                try await snapshot("compact-\(level)")
            }
        }
        try await snapshot("compact")
        let input = panel.convertToScreen(view.input.convert(view.input.bounds, to: nil))
        try type("评审纪要")
        // Freeze ordering independently of Spotlight coverage of temporary directories.
        session.cancel()
        let generation = session.results.begin()
        session.results.merge(hits, generation: generation)
        launcher.render()
        key(125)
        try check(session.results.selectedID == hits[1].id && view.list.selectionStyle == .row, "second matching PDF selected")
        let expanded = panel.convertToScreen(view.input.convert(view.input.bounds, to: nil))
        try check(input.minX == expanded.minX && input.maxY == expanded.maxY, "expansion preserves input origin")
        try await eventually("system PDF cover loaded") { view.preview.hasThumbnail }
        try await snapshot("list")
        let row = view.list.documentView?.subviews.first { $0.isAccessibilitySelected() }
        try check(row?.accessibilityLabel()?.contains("春季版") == true &&
                  view.footer.subviews.contains { $0.accessibilityLabel()?.contains(L.text("searchSurface.pressReturnToRun")) == true },
                  "accessibility labels identify the selected edition and Return action")
        try check(panel.makeFirstResponder(view.top), "pin receives focus before arrow navigation")
        key(124)
        try check(launcher.actions[safe: session.results.action] == .inspect && view.input.editor != nil && view.input.selection.length == 0,
                  "Right arrow moves Return from the focused button to Quick Look without selecting text")
        key(21, .option, "4")
        try check(launcher.actions[safe: session.results.action] == .copyPath && view.list.selectionStyle == .action,
                  "Option-4 moves emphasis to Copy Path")
        try await snapshot("acting")
        if matrix {
            let editor = view.input.editor, origin = panel.frame
            for dark in [false,true] {
                panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                try await Task.sleep(for: .milliseconds(400))
                for level in [0,100,70] {
                    guard session.store.update({ $0.glassTransparency = level }) else { throw SmokeFailure("write level") }
                    launcher.render()
                    try await snapshot("dense-\(dark)-\(level)")
                    try check(view.glass == .current(level) && PreferenceStore(directory: session.store.directory).value.glassTransparency == level,
                              "appearance persists on disk")
                }
                for flags in 0..<8 {
                    let solid = flags & 1 != 0, contrast = flags & 2 != 0, reduced = flags & 4 != 0
                    view.applyAppearance(solid: solid, contrast: contrast, reduceMotion: reduced, scale: 1)
                    try await snapshot("options-\(dark)-\(flags)")
                    guard panel.isKeyWindow else { throw SmokeFailure("another window took key focus while sampling") }
                    try check(panel.frame == origin && editor === view.input.editor && session.text == "评审纪要" &&
                              session.results.selectedID == hits[1].id && session.results.action == 3 && view.list.selectionStyle == .action &&
                              view.glass.percent == (solid ? 0 : contrast ? 25 : 70), "display combination preserves focus, selection and action")
                }
            }
            panel.appearance = NSAppearance(named: .aqua)
            view.applyAppearance(solid: false, contrast: false, reduceMotion: false, scale: 1)
            (backdrop?.contentView as? SampleBackdrop)?.dense = false
        }
        let scale = view.list.textScale
        view.list.textScale = 1.35
        view.needsLayout = true
        try await snapshot("large")
        try check(view.slim && !view.detail.isHidden && view.list.visibleTagsFit, "scaled rows retain tags and details")
        view.list.textScale = scale
        view.needsLayout = true
        view.top.handler?()
        let other = KeyPanel(title: "", size: NSSize(width: 1, height: 1), floating: true)
        other.makeKeyAndOrderFront(nil)
        try await eventually("inactive pinned window clears Return and action emphasis") {
            !panel.isKeyWindow && panel.isVisible && view.list.selectionStyle == .inactive &&
            view.footer.subviews.compactMap { $0 as? Button }.allSatisfy { !$0.prominent && $0.keyHint.isEmpty }
        }
        try await snapshot("inactive", active: false)
        other.orderOut(nil)
        view.top.handler?()
        try await eventually("reactivation restores selected action") { panel.isKeyWindow && view.list.selectionStyle == .action }
        panel.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(550))
        try await snapshot("dark-acting")
        var narrow = panel.frame
        narrow.size.width = 520
        panel.setFrame(narrow, display: true)
        try await snapshot("narrow")
        try check(!view.detail.isHidden && panel.makeFirstResponder(view.detail), "details control takes keyboard focus")
        key(36)
        try await snapshot("details")
        try check(view.showDetails && view.list.isHidden && panel.firstResponder === view.input.editor && view.input.selection.length == 0,
                  "Return opens details and restores the caret without selecting the query")
        try check(panel.makeFirstResponder(view.detail), "focus Back to List before Escape")
        key(53)
        try check(view.showDetails && view.input.editor != nil && view.input.selection.length == 0 && session.results.action == 3,
                  "Escape from a button restores the caret without closing details or selecting the query")
        key(53)
        try check(!view.showDetails && session.results.selectedID == hits[1].id && session.results.action == 3,
                  "Escape preserves PDF and action")
        guard let copy = view.footer.subviews.compactMap({ $0 as? Button }).first(where: { $0.title == Action.copyPath.displayName }),
              panel.makeFirstResponder(copy) else { throw SmokeFailure("focus Copy Path") }
        key(126)
        try check(session.results.selectedID == hits[0].id && session.results.action == 0 && view.list.selectionStyle == .row && !copy.currentlySelected,
                  "changing rows restores Open")
        try check(!view.preview.hasThumbnail, "switching files removes the old thumbnail immediately")
        guard let url = hits[0].item.object.local?.url else { throw SmokeFailure("missing document") }
        try FileManager.default.removeItem(at: url)
        try await eventually("disappearing file clears preview and actions") {
            launcher.selected == nil && view.preview.isHidden && !view.help.isHidden && session.results.numberSelectsOnly
        }
        try check(view.help.stringValue == L.text("preview.fileUnavailable"), "missing file explains how to recover")
        key(125)
        key(125)
        try check(panel.makeFirstResponder(view.top), "pin button takes keyboard focus")
        key(21, .option, "4")
        let receivers = view.footer.subviews.compactMap { $0 as? Button }.filter { !$0.isHidden && $0.keyHint == "↩" }
        try check(receivers.map(\.title) == [Action.copyPath.displayName] && view.input.editor != nil && panel.firstResponder === view.input.editor,
                  "Option-4 reclaims Return from the focused pin button")
        key(36)
        try await eventually("Return copies the spring edition's real path to the private pasteboard") {
            launcher.pasteboard.string(forType: .string) == hits[1].item.object.local?.url.path && !panel.isVisible
        }
    }

    func reviewRowTiming(_ launcher: PimTapController, hits: [Hit]) throws {
        launcher.session.indexing = false
        launcher.show()
        try type("评审纪要")
        launcher.session.cancel()
        let generation = launcher.session.results.begin()
        var rows = hits
        if CommandLine.arguments.contains("--many"), let sample = hits.first?.item.object.local {
            // Keep the selected pair real. Extra rows exercise rendering without creating 996 files.
            for index in hits.count..<1000 {
                let name = "评审纪要-\(index).pdf"
                let url = sample.url.deletingLastPathComponent().appendingPathComponent(name)
                rows.append(Hit(Item(DiskObject(url: url, identity: sample.identity, kind: .file, title: name,
                    bundleID: nil, modified: sample.modified, size: sample.size, isPlaceholder: false, isExecutable: false))))
            }
        }
        launcher.session.results.merge(rows, generation: generation)
        print("Rendered results · \(launcher.session.results.rows.count)")
        launcher.render()
        launcher.panel.displayIfNeeded()
        var samples = [Double]()
        for index in 0..<100 {
            let start = ProcessInfo.processInfo.systemUptime
            key(index.isMultiple(of: 2) ? 125 : 126)
            launcher.panel.displayIfNeeded()
            samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            guard launcher.selected?.id == hits[index.isMultiple(of: 2) ? 1 : 0].id else { throw SmokeFailure("selected wrong document") }
        }
        print(String(format: "Row key to AppKit displayIfNeeded · n=100 · p95=%.2f ms", samples.sorted()[94]))
    }
}
#endif
