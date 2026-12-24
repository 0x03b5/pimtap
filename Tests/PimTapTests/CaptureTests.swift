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
        #expect(size.height * scale + 116 <= screen.height)
        #expect(size.width * scale <= screen.width)
    }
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
