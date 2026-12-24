import AppKit
import ImageIO
import Testing
@testable import PimTapKit

private func sample(_ start: Int = 0, flat: Bool = false) throws -> CGImage {
    let width = 200, height = 128
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
    for y in 0..<height {
        let row = y+start
        let value = flat ? 255 : (row * row * 31 + row * 13 + row / 4) % 251
        context.setFillColor(gray: CGFloat(value)/255, alpha: 1)
        context.fill(CGRect(x: 0, y: height-y-1, width: width, height: 1))
    }
    return try #require(context.makeImage())
}

@Test func captureSaveUsesUniqueNamesAndRespectsDirectory() throws {
    let fm = FileManager.default
    #expect(CaptureFiles.defaultDirectory == fm.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("截图", isDirectory: true))
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: directory) }
    let first = try CaptureFiles.save(Data([4]), named: "a.png", in: directory)
    let other = try CaptureFiles.save(Data([8]), named: "a.png", in: directory)
    #expect(first != other)
    #expect(try Data(contentsOf: first) == Data([4]))
    #expect(try Data(contentsOf: other) == Data([8]))
    #expect(CaptureFiles.pickerDirectory(directory) == directory)
    #expect(CaptureFiles.pickerDirectory(directory.appendingPathComponent("missing")) == CaptureFiles.defaultDirectory.deletingLastPathComponent())
    #expect(throws: Error.self) { try CaptureFiles.save(Data(), named: "a.png", in: directory.appendingPathComponent("missing")) }
    var settings = Preferences()
    settings.captureKey = .capture; settings.captureDirectory = directory
    let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
    #expect(restored.captureKey == .capture && restored.captureDirectory == directory)
    #expect(CaptureFiles.filename(gif: true).hasSuffix(".gif"))
}

@Test @MainActor func captureFeatureGatesSearchAndKeepsLocalSettings() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let session = SearchSession(store: store)
    let words = ["shot", "screenshot", "截图", "截屏", "jietu", "jieping"]
    try #require(store.update {
        $0.searchHome = false
        $0.captureKey = .capture
        $0.captureDirectory = fixture.root
    })
    for enabled in [true, false, true] {
        try #require(store.update { $0.setEnabled(enabled, for: .capture) })
        let saved = try Preferences.read(from: store.file)
        #expect(saved.enabled(.capture) == enabled)
        #expect(saved.captureKey == .capture && saved.captureDirectory == fixture.root)
        for word in words {
            session.type(word)
            #expect((session.results.selected?.id == "power/shot") == enabled)
        }
        session.type("clean")
        #expect(session.results.rows.count == 2)
    }
}

@Test @MainActor func captureMenuAndShortcutEditorFollowTheFeatureSwitch() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let keys = HotKeys()
    defer { keys.stop() }
    let settings = Settings(store: store, keys: keys)
    for enabled in [true, false, true] {
        try #require(store.update { $0.setEnabled(enabled, for: .capture) })
        let menu = NSMenu()
        PimTapDelegate.addCaptureItem(to: menu, preferences: store.value, hint: "shot") {}
        #expect((menu.item(withTitle: L.text("capture.title")) != nil) == enabled)
        settings.page = .keys
        settings.render()
        let labels = settings.form.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        let binding = L.text("capture.binding", L.text("featureSettings.unassigned"))
        #expect(labels.contains(binding) == enabled)
        #expect(!settings.form.subviews.contains { ($0 as? Button)?.title == L.text("capture.choose") })
        if !enabled {
            settings.page = .capture
            settings.select(.capture)
            settings.saveKey()
            #expect(keys.active(.capture) == nil && store.value.captureKey == nil)
            settings.resetCandidate()
        }
    }
}

@Test func captureManualStitchRequiresOverlap() throws {
    var strip = CaptureStrip()
    #expect(try strip.append(sample()) == .appended)
    #expect(try strip.append(sample()) == .stationary)
    #expect(try strip.append(sample(37)) == .appended)
    #expect(strip.image?.height == 165)
    #expect(try strip.append(sample(0)) == .uncertain)
    #expect(try strip.append(sample(flat: true)) == .uncertain)
    #expect(strip.image?.height == 165)
    #expect(try strip.append(sample(64)) == .appended)
    #expect(strip.image?.height == 192)
}

@Test @MainActor func captureFlattenPermanentlyRedactsScaledPixels() throws {
    let frame = try sample(flat: true)
    let area = CGRect(x: 5, y: 10, width: 40, height: 30)
    let mark = CaptureMark(action: .block, color: .red, points: [CGPoint(x: 6,y: 11),CGPoint(x: 17,y: 19)])
    let image = try #require(CaptureRender.flatten(frame, bounds: CGRect(x:0,y:0,width:100,height:64), selection:area, marks:[mark]))
    #expect(image.width == 80 && image.height == 60)
    let data = try CaptureFiles.encode([image])
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceGetCount(source) == 1)
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source,0,nil))
    let rep = NSBitmapImageRep(cgImage: decoded)
    #expect(try #require(rep.colorAt(x: 8, y: 8)).redComponent < 0.01)
    #expect(try #require(rep.colorAt(x: 8, y: 52)).redComponent > 0.99)
}

@Test func captureGIFAndKeyboard() throws {
    for key in ["shot", "截图", "jieping", "screenshot"] { #expect(PowerCommand.matches(Query(key)) == [.capture]) }
    #expect(CaptureAction.shortcut(character: "s", flags: .command) == .save)
    #expect(CaptureAction.shortcut(character: "s", flags: [.command,.shift]) == .saveAs)
    #expect(CaptureAction.shortcut(character: "s", flags: [.command,.option]) == nil)
    #expect(CaptureAction.shortcut(character: "p", flags: .command) == .pin)
    #expect(CaptureAction.shortcut(character: "z", flags: .command) == .undo)
    for action in CaptureAction.allCases {
        #expect(action.label != "capture." + action.rawValue)
    }
    let frame = try sample()
    var timeline = CaptureTimeline(fps: 15)
    timeline.advance(by:0.1,image:frame)
    timeline.advance(by:0.1,image:try sample(40))
    let data = try CaptureFiles.encode(timeline.frames,fps:15)
    let source = try #require(CGImageSourceCreateWithData(data as CFData,nil))
    #expect(CGImageSourceGetCount(source) == 4)
    timeline.advance(by:30,image:frame)
    #expect(timeline.full && timeline.frames.count == 225)
}

@Test func captureGIFKeepsFifteenSecondsAtAllRates() throws {
    let frame = try sample()
    for fps in [10, 15, 24] {
        var timeline = CaptureTimeline(fps: fps)
        timeline.advance(by: 15, image: frame)
        let data = try CaptureFiles.encode(timeline.frames, fps: fps)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let count = CGImageSourceGetCount(source)
        #expect(count == 15 * fps)
        var duration = 0.0
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            duration += try #require(gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        }
        #expect(abs(duration - 15) < 0.001)
    }
}

@Test @MainActor func captureZoomKeepsAllControlsVisible() {
    let screen = CGSize(width: 1024, height: 700)
    for size in [CGSize(width: 930,height: 550), CGSize(width: 200,height: 160), CGSize(width: 50,height: 1400)] {
        let scale = CapturePin.maximumZoom(initial:size,visible:screen)
        #expect(scale <= 3 && scale > 0)
        #expect(size.height * scale + 58 <= screen.height)
        #expect(size.width * scale <= screen.width)
    }
}

@Test @MainActor func capturePinHasOnlyOneBottomBar() throws {
    _ = NSApplication.shared
    let screen = NSScreen.main?.visibleFrame ?? .zero
    // An odd-sized visible frame can have its center between pixels. Start
    // on whole points so AppKit can preserve the exact top edge at 1x and 2x.
    let frame = CGRect(x: screen.midX.rounded() - 100, y: screen.midY.rounded() - 64, width: 200, height: 128)
    let pin = CapturePin(image: try sample(), frame: frame)
    defer { pin.close() }
    let bars = pin.subviews.compactMap { $0 as? CaptureBar }
    try #require(bars.count == 1)
    let bar = bars[0]
    #expect(bar.frame.maxY == pin.bounds.maxY)
    if screen.width >= 540 && screen.height >= 300 {
        #expect(bar.frame.minY == frame.height + 10)
        #expect(pin.panel.frame.maxY == frame.maxY)
    }
    #expect(Set(bar.buttons.keys) == [.minus, .plus, .save, .saveAs, .copy, .close])
    var action: CaptureAction?
    pin.perform = { action = $0 }
    bar.buttons[.close]?.performClick(nil)
    #expect(action == .close)
}

@Test @MainActor func captureNarrowBarKeepsDistinctOutputActions() {
    let toolbar = CaptureBar(limit: 375)
    for action: CaptureAction in [.move,.rect,.ellipse,.arrow,.pen,.text,.block,.color,.undo,.scroll,.gif,.pin,.save,.saveAs,.copy] {
        toolbar.action(action, title: action == .pin || action == .copy)
    }
    #expect(toolbar.frame.width <= 375 && toolbar.frame.height > 48)
    #expect(toolbar.buttons[.save]?.toolTip != toolbar.buttons[.saveAs]?.toolTip)
    for button in toolbar.buttons.values { #expect(toolbar.bounds.contains(button.frame)) }
}


@Test @MainActor func captureOffscreenLayout() throws {
    guard let path = ProcessInfo.processInfo.environment["PIMTAP_CAPTURE_FIXTURE"],
          let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return }
    let size = CGSize(width:1024,height:676)
    let canvas = CaptureCanvas(image:image,size:size)
    canvas.selection = CGRect(x:164,y:139,width:696,height:378)
    canvas.refresh()
    let folder = URL(fileURLWithPath:path).deletingLastPathComponent()
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        canvas.appearance = NSAppearance(named:appearance)
        canvas.layoutSubtreeIfNeeded()
        let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds))
        canvas.cacheDisplay(in:canvas.bounds,to:bitmap)
        let output = try #require(bitmap.representation(using:.png,properties:[:]))
        try output.write(to:folder.appendingPathComponent("offscreen-"+appearance.rawValue+"-"+L.language+".png"))
    }
}

@Test @MainActor func captureAutoSnapPreferenceSurvivesRelaunch() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    let legacy = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(Preferences()))
    #expect(legacy.captureAutoSnap == nil && legacy.autoSnapEnabled)
    let settings = Settings(store: store, keys: HotKeys())
    settings.page = .capture
    settings.render()
    let toggle = try #require(settings.form.subviews.compactMap { $0 as? PreferenceSwitch }.first {
        $0.identifier?.rawValue == "capture.autoSnap"
    })
    #expect(toggle.state == .on)
    for enabled in [false, true] {
        toggle.state = enabled ? .on : .off
        toggle.applyChange()
        #expect(try Preferences.read(from: store.file).autoSnapEnabled == enabled)
    }
}

@Test @MainActor func captureWindowClickAndFreeDrag() throws {
    _ = NSApplication.shared
    let size = CGSize(width: 1024, height: 676)
    let panel = CapturePanel(title: "Test", size: size, floating: true)
    let front = CGRect(x: 150, y: 120, width: 420, height: 322)
    let back = CGRect(x: 40, y: 90, width: 870, height: 550)
    let point = CGPoint(x: 200, y: 180)
    for enabled in [true, false] {
        let canvas = CaptureCanvas(image: try sample(), size: size, autoSnap: enabled)
        panel.contentView = canvas
        canvas.windows = [front, back]
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        canvas.previewWindow(at: CGPoint(x: 72, y: 300))
        #expect(canvas.preview == (enabled ? back : nil))
        canvas.previewWindow(at: .zero)
        #expect(canvas.preview == nil)
        canvas.previewWindow(at: point)
        #expect(canvas.preview == (enabled ? front : nil))
        #expect(canvas.selection.isEmpty)
        canvas.mouseDown(with: try mouse(.leftMouseDown, point))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 202, y: 181)))
        canvas.mouseUp(with: try mouse(.leftMouseUp, point))
        #expect(canvas.selection == (enabled ? front : .zero))
        canvas.previewWindow(at: CGPoint(x: 72, y: 300))
        #expect(canvas.preview == nil)
        canvas.selection = .zero
        canvas.mouseDown(with: try mouse(.leftMouseDown, point))
        let end = CGPoint(x: 380, y: 320)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end))
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        #expect(canvas.selection == CGRect(x: 200, y: 180, width: 180, height: 140))
        canvas.choose(.region)
        canvas.previewWindow(at: point)
        #expect(canvas.preview == nil)
        canvas.choose(.window)
        #expect(canvas.selection == front)
        canvas.previewWindow(at: CGPoint(x: front.midX, y: front.maxY + 6))
        #expect(canvas.selection == front)
        canvas.previewWindow(at: CGPoint(x: 60, y: 270))
        #expect(canvas.selection == back)
        let empty = CGPoint(x: 16, y: 270)
        canvas.mouseDown(with: try mouse(.leftMouseDown, empty))
        canvas.mouseUp(with: try mouse(.leftMouseUp, empty))
        #expect(canvas.selection.isEmpty)
        let right = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124))
        #expect(canvas.key(right))
        #expect(canvas.selection == front)
        let bars = canvas.subviews.compactMap { $0 as? CaptureBar }
        #expect(bars.contains { !$0.isHidden && $0.buttons[.copy] != nil })
    }
}

@Test func captureLayoutAvoidsEdgesAndOtherControls() {
    let safe = CGRect(x: 8, y: 38, width: 1008, height: 628)
    let bar = CGSize(width: 708, height: 48)
    let nearBottom = CGRect(x: 350, y: 440, width: 670, height: 233)
    let above = CaptureLayout(safe: safe, selection: nearBottom).actions(bar)
    #expect(above.maxY < nearBottom.minY && safe.contains(above))
    let nearTop = CGRect(x: 1, y: 0, width: 670, height: 233)
    let below = CaptureLayout(safe: safe, selection: nearTop).actions(bar)
    #expect(below.minY > nearTop.maxY && safe.contains(below))
    let tall = CGRect(x: 0, y: 0, width: 230, height: 676)
    #expect(CaptureLayout(safe: safe, selection: tall).actions(bar).minX > tall.maxX)
    for width in [390, 720, 1024, 1440] {
        let screen = CGRect(x: 0, y: 0, width: width, height: 676)
        let safe = screen.insetBy(dx: 8, dy: 16)
        for y in stride(from: 0, through: 660, by: 20) {
            for height in [16, 270, 676] {
                let rect = CGRect(x: 0, y: y, width: width, height: height).intersection(screen)
                let layout = CaptureLayout(safe: safe, selection: rect)
                let actions = layout.actions(CGSize(width: min(708, safe.width), height: width < 724 ? 86 : 48))
                let modes = layout.modes(CGSize(width: 324, height: 48), avoiding: [actions])
                let color = layout.colors(CGSize(width: 202, height: 48), button: actions.origin, bar: actions, modes: modes)
                let badge = layout.badge(CGSize(width: 110, height: 24), avoiding: [actions, modes, color])
                var others: [CGRect] = []
                for item in [actions, modes, color, badge] {
                    #expect(safe.contains(item))
                    #expect(!others.contains(where: { item.intersects($0) }))
                    others.append(item)
                }
            }
        }
    }
}

@Test @MainActor func captureManualWindowKeepsBothBarsReachable() throws {
    _ = NSApplication.shared
    for width in [390, 1024] {
        let canvas = CaptureCanvas(image: try sample(), size: CGSize(width: width, height: 676))
        canvas.windows = [CGRect(x: 8, y: width == 390 ? 120 : 80, width: width - 16, height: width == 390 ? 556 : 596)]
        canvas.choose(.window)
        let bars = canvas.subviews.compactMap { $0 as? CaptureBar }
        let modes = try #require(bars.first { $0.buttons[.window] != nil })
        let actions = try #require(bars.first { $0.buttons[.copy] != nil })
        #expect(!modes.isHidden && !actions.isHidden)
        #expect(!modes.frame.intersects(actions.frame))
        #expect(canvas.bounds.contains(modes.frame) && canvas.bounds.contains(actions.frame))
        #expect(actions.frame.maxY < canvas.selection.minY)
    }
}
