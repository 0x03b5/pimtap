import AppKit
@preconcurrency import ScreenCaptureKit

/// The selection border never intercepts scroll events. Only the control strip
/// receives input, and both windows are excluded from the display stream.
@MainActor final class CapturePlayer: NSObject, NSWindowDelegate {
    let panel = CapturePanel(title: L.text("capture.title"), size: CGSize(width: 450,height: 48), floating: true)
    private let border: KeyPanel
    private let preview: NSPanel
    private let imageView = NSImageView()
    private let status = Style.label(size: 12, weight: .medium)
    private var bar = CaptureBar()
    private var feed: CaptureFeed?
    private var task: Task<Void,Never>?
    private var timer: Task<Void,Never>?
    private var timeline: CaptureTimeline
    private var latest: CGImage?
    private var stitched: CGImage?
    private var firstHeight = 0
    private var paused = false
    private var finished = false
    private var isClosing = false
    private var hiddenPreview = false
    var permissionDenied: (() -> Void)?
    private let fps: Int?
    private let frame: CGRect
    private var displayID: CGDirectDisplayID = 0
    private var area = CGRect.zero
    private var scale: CGFloat = 1
    private var stitcher = CaptureStitcher()
    var perform: ((CaptureAction, [CGImage], Int?) -> Void)?

    private weak var sourcePanel: NSWindow?

    init(frame: CGRect, fps: Int?, sourcePanel: NSWindow? = nil) {
        self.sourcePanel = sourcePanel
        self.frame = frame; self.fps = fps
        timeline = CaptureTimeline(fps: fps ?? 10)
        border = KeyPanel(title: "", size: frame.size, floating: true)
        preview = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer:false)
        preview.hidesOnDeactivate = false
        preview.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        super.init()
        border.setFrame(frame, display:false); border.ignoresMouseEvents = true; border.hasShadow = false
        border.contentView?.wantsLayer = true
        border.contentView?.layer?.borderWidth = 2
        border.contentView?.layer?.borderColor = NSColor.controlAccentColor.cgColor
        preview.contentView = imageView; preview.ignoresMouseEvents = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
        for window in [preview, border, panel] { window.level = .screenSaver }
        panel.intercept = { [weak self] in self?.key($0) ?? false }
        panel.delegate = self
    }
    var visible: CGRect { NSScreen.screens.first(where: { $0.frame.intersects(frame) })?.visibleFrame ?? frame }
    func start(displayID: CGDirectDisplayID, area: CGRect, scale: CGFloat) {
        self.displayID = displayID; self.area = area; self.scale = scale
        let feed = CaptureFeed(); self.feed = feed
        status.stringValue = L.text(fps == nil ? "capture.scrollHint" : "capture.starting")
        finished = false; paused = false
        hiddenPreview = false; preview.ignoresMouseEvents = true
        border.orderFrontRegardless(); controls(); panel.makeKeyAndOrderFront(nil)
        if let stitched {
            show(stitched)
            status.stringValue = L.text("capture.dimensions", stitched.width, stitched.height)
        }
        let streamScale = fps == nil ? min(scale, sqrt(12_000_000 / (area.width * area.height))) : timeline.scale(for: area.size, backing: scale)
        task = Task { [weak self, fps] in
            do {
                // The launcher may not have had a visible window when the still was taken.
                // Resolve its identity again with the toolbar on screen, or fail closed.
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    throw CocoaError(.fileReadUnknown)
                }
                try Task.checkCancellation()
                let windows = try CaptureWindows(content, including: self?.sourcePanel, streaming: true)
                let filter = windows.filter(for: display)
                try await feed.start(filter: filter, area: area, scale: streamScale, fps: fps ?? 6)
                for await image in feed.frames {
                    guard let self, self.feed === feed, !Task.isCancelled else { return }
                    if fps == nil {
                        let (result, combined) = await stitcher.add(image)
                        guard self.feed === feed, !Task.isCancelled else { return }
                        switch result {
                        case .stationary: continue
                        case .appended:
                            guard let combined else { continue }
                            if firstHeight == 0 { firstHeight = combined.height }
                            stitched = combined
                            show(combined)
                            status.stringValue = firstHeight == combined.height ? L.text("capture.scrollHint") : L.text("capture.dimensions", combined.width, combined.height)
                            bar.buttons[.done]?.isEnabled = combined.height > firstHeight
                            bar.updateTarget()
                        case .limit: status.stringValue = L.text("capture.limit")
                        case .uncertain: status.stringValue = L.text("capture.uncertain")
                        }
                    } else {
                        latest = image
                        if timer == nil { record() }
                    }
                }
            } catch {
                if let self, !Task.isCancelled, self.feed === feed, CaptureController.denied(error) {
                    permissionDenied?(); return
                }
            }
            if let self, !Task.isCancelled, self.feed === feed {
                if !CGPreflightScreenCaptureAccess() { permissionDenied?(); return }
                stopFeed(); status.stringValue = L.text("capture.unavailable")
                bar.buttons[.pause]?.isEnabled = false
                bar.buttons[.resume]?.isEnabled = false
            }
        }
    }
    private func record() {
        guard let fps else { return }
        timer = Task { [weak self] in
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if !paused, let latest {
                    timeline.advance(by: now-last, image: latest)
                    status.stringValue = L.text("capture.time", String(format: "%.1f", locale: L.locale, timeline.elapsed))
                    if bar.buttons[.stop]?.isEnabled == false {
                        bar.buttons[.stop]?.isEnabled = true
                        bar.updateTarget()
                    }
                    if timeline.full { choose(.stop); return }
                }
                last = now
                try? await Task.sleep(for: .seconds(1.0 / Double(fps)))
            }
        }
    }
    private func stopFeed() {
        task?.cancel(); task = nil; timer?.cancel(); timer = nil
        feed?.stop(); feed = nil; latest = nil
    }
    func close() {
        isClosing = true
        stopFeed(); panel.delegate = nil
        for window in [preview, border, panel] { window.orderOut(nil) }
        imageView.image = nil
    }
    func windowDidResignKey(_ notification: Notification) {
        // Switching to the document being scrolled or recorded is expected.
        // Completed results stay in memory, concealed until explicit resumption.
        guard !isClosing, finished, !hiddenPreview else { return }
        suspendPreview()
        controls()
    }
    func suspendPreview() {
        hiddenPreview = true
        timer?.cancel(); timer = nil
        preview.orderOut(nil)
    }
    func restorePreview() {
        guard finished, !isClosing else { return }
        hiddenPreview = false
        controls()
        if let image = stitched ?? timeline.frames.first { show(image) }
    }
    private func show(_ image: CGImage) {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let factor = min((finished ? visible.width * 0.8 : 136) / w, (visible.height * (finished ? 0.76 : 0.52)) / h, 1)
        let size = CGSize(width:w*factor,height:h*factor)
        let x = finished ? visible.midX - size.width/2 : frame.maxX+12
        let y = finished ? visible.midY - size.height/2 : frame.maxY-size.height
        let origin = CGPoint(x: max(visible.minX,min(visible.maxX-size.width,x)), y:max(visible.minY,min(visible.maxY-size.height,y)))
        if !preview.isVisible || preview.frame != CGRect(origin:origin,size:size) { preview.setFrame(CGRect(origin:origin,size:size),display:false) }
        imageView.image = NSImage(cgImage:image,size:size)
        if !preview.isVisible { preview.order(.below, relativeTo: panel.windowNumber) }
    }
    static func resultActions(in bar: CaptureBar, gif: Bool) {
        if gif { bar.action(.replay); bar.action(.retry, title: true) }
        else { bar.action(.back); bar.action(.pin, title: true) }
        bar.divider()
        bar.action(.save, title: gif, primary: gif); bar.action(.saveAs); bar.action(.airDrop)
        bar.divider()
        if !gif { bar.action(.copy, title: true, primary: true) }
    }
    private func controls() {
        bar = CaptureBar(limit: visible.width - 12)
        bar.perform = { [weak self] in self?.choose($0) }
        if hiddenPreview {
            bar.action(.resume, title:true, primary:true)
        } else if finished {
            Self.resultActions(in: bar, gif: fps != nil)
        } else {
            bar.add(status, width: 268); bar.divider()
            if fps != nil {
                bar.action(paused ? .resume : .pause)
                bar.action(.stop,title:true,primary:true).isEnabled = !timeline.frames.isEmpty
            } else {
                bar.action(.done,title:true,primary:true).isEnabled = (stitched?.height ?? 0) > firstHeight
            }
        }
        bar.action(.close)
        let size = bar.frame.size
        let screen = visible
        let flipped = CGRect(x: frame.minX, y: -frame.maxY, width: frame.width, height: frame.height)
        let safe = CGRect(x: screen.minX, y: -screen.maxY, width: screen.width, height: screen.height).insetBy(dx: 6, dy: 6)
        let controls = CaptureLayout(safe: safe, selection: flipped).actions(size)
        let y = finished ? screen.minY + 14 : -controls.maxY
        panel.setFrame(CGRect(origin: CGPoint(x: controls.minX, y: y), size: size), display: true)
        panel.contentView = bar
        bar.updateTarget()
    }
    private func key(_ e:NSEvent) -> Bool {
        if e.keyCode == 53 { choose(.close); return true }
        if let action = CaptureAction.shortcut(e), bar.buttons[action] != nil { choose(action); return true }
        guard e.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty else { return false }
        if [36,76].contains(e.keyCode) {
            if let button = panel.firstResponder as? NSButton { button.performClick(nil) }
            else if hiddenPreview { choose(.resume) }
            else { choose(finished ? (fps == nil ? .copy : .save) : (fps == nil ? .done : .stop)) }
            return true
        }
        if e.keyCode == 49, fps != nil, !finished, !(panel.firstResponder is NSButton) { choose(paused ? .resume : .pause); return true }
        return false
    }
    private func choose(_ action: CaptureAction) {
        guard action == .close || bar.buttons[action]?.isEnabled == true else { return }
        switch action {
        case .pause,.resume:
            if hiddenPreview { panel.makeKeyAndOrderFront(nil); restorePreview(); return }
            paused.toggle(); if paused { status.stringValue = L.text("capture.paused") }; controls()
        case .done,.stop:
            stopFeed(); finished = true; border.orderOut(nil)
            preview.ignoresMouseEvents = false
            if panel.isKeyWindow || NSApp.currentEvent?.window === panel { restorePreview() }
            else { suspendPreview(); controls() }
        case .retry,.back:
            timer?.cancel(); timer = nil; preview.orderOut(nil)
            timeline = CaptureTimeline(fps:fps ?? 10)
            start(displayID:displayID,area:area,scale:scale)
        case .replay:
            timer?.cancel()
            timer = Task { [weak self] in
                guard let self, let fps else { return }
                for frame in timeline.frames {
                    if Task.isCancelled { return }; show(frame)
                    try? await Task.sleep(for: .seconds(1.0 / Double(fps)))
                }
            }
        default: perform?(action,stitched.map { [$0] } ?? timeline.frames,fps)
        }
    }
}
