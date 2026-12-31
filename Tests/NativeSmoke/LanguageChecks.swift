#if DEBUG
import AppKit
import AVFoundation
@preconcurrency import ScreenCaptureKit
@testable import PimTapKit

// Render only the synthetic phrases, never play through the user's speakers.
@MainActor private final class SpeechFixture: TranslationSpeaking {
    private var completion: (() -> Void)?
    func speak(_ text: String, language: String, completion: @escaping () -> Void) -> Bool {
        stop()
        self.completion = completion
        return true
    }
    func stop() { completion?(); completion = nil }

    func render(_ text: String, language: String, expected: String) async throws {
        guard let utterance = TranslationSpeech.utterance(text, language: language), utterance.voice?.language == expected else {
            throw SmokeFailure("missing voice " + expected)
        }
        let player = AVSpeechSynthesizer()
        let (samples, sink) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            sink.finish()
        }
        defer { timeout.cancel(); player.stopSpeaking(at: .immediate) }
        player.write(utterance) { @Sendable audio in
            guard let pcm = audio as? AVAudioPCMBuffer, pcm.frameLength > 1 else { sink.finish(); return }
            if let data = pcm.floatChannelData, UnsafeBufferPointer(start: data[0], count: Int(pcm.frameLength)).contains(where: { abs($0) > 0.0001 }) {
                sink.yield(true)
                sink.finish()
            }
        }
        var audible = false
        for await sample in samples { audible = audible || sample }
        guard audible else { throw SmokeFailure("empty audio " + expected) }
        print("PASS · synthesized non-silent speech", expected)
    }
}

extension NativeChecks {
    // Use only fixture windows for the frozen background, including on a personal desktop.
    @available(macOS 14.4, *)
    private func languageSnap(_ panel: NSWindow, tag: String) async throws {
        let bg = NSWindow(contentRect: panel.frame.insetBy(dx: -80, dy: -80), styleMask: .borderless, backing: .buffered, defer: true)
        bg.backgroundColor = .white
        bg.hasShadow = false
        bg.ignoresMouseEvents = true
        bg.order(.below, relativeTo: panel.windowNumber)
        defer { bg.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        let content = try await SCShareableContent.currentProcess
        guard let foreground = content.windows.first(where: { $0.windowID == panel.windowNumber }),
              let background = content.windows.first(where: { $0.windowID == bg.windowNumber }),
              let display = content.displays.first(where: { $0.displayID == panel.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 })
        else { throw SmokeFailure("missing language panel scene") }
        try check(CaptureWindows.isTarget(foreground.windowID, own: false, layer: foreground.windowLayer, including: nil),
                  "a separate screenshot process can snap to " + tag)
        let frame = foreground.frame.insetBy(dx: -58, dy: -70)
        let filter = SCContentFilter(display: display, including: [foreground, background])
        let config = SCStreamConfiguration()
        config.sourceRect = frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(frame.width * panel.backingScaleFactor)
        config.height = Int(frame.height * panel.backingScaleFactor)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let canvas = CaptureCanvas(image: image, size: frame.size)
        let overlay = CapturePanel(title: "", size: frame.size, floating: true)
        overlay.contentView = canvas
        canvas.windows = CaptureController.windowFrames([background, foreground]).map {
            $0.offsetBy(dx: -frame.minX, dy: -frame.minY).intersection(canvas.bounds)
        }
        canvas.sourceFrame = foreground.frame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        try capture(canvas, tag + "-before-hover")
        canvas.previewWindow(at: CGPoint(x: frame.width / 2, y: frame.height / 2))
        try check(canvas.preview == CGRect(origin: CGPoint(x: 58, y: 70), size: foreground.frame.size), "snap selects the window above the white backdrop")
        try capture(canvas, tag)
        for file in [tag, tag + "-before-hover"] {
            guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: output.appendingPathComponent(file + ".png"))) else { throw SmokeFailure("read selection scene") }
            func brightness(_ x: CGFloat) -> CGFloat? {
                let px = Int(x * CGFloat(bitmap.pixelsWide) / frame.width)
                return bitmap.colorAt(x: px, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)?.redComponent
            }
            guard let edge = brightness(54), let backdrop = brightness(4) else { throw SmokeFailure("sample window shadow") }
            try check(edge + 0.02 < backdrop, "visible shadow on a uniform background " + file)
        }
    }

    private func captureText(_ artwork: NSImage, store: PreferenceStore) async throws {
        let tag = "language-" + L.language + "-capture-"
        let appearance = NSAppearance(named: L.language == "en" ? .darkAqua : .aqua)
        for width: CGFloat in [390, 1024] {
            let size = CGSize(width: width, height: 540)
            let scene = NSImage(size: size)
            let scale = min(1, (width - 48) / artwork.size.width)
            let region = CGRect(x: (width - artwork.size.width * scale) / 2, y: 185,
                                width: artwork.size.width * scale, height: artwork.size.height * scale)
            scene.lockFocus()
            NSColor.white.setFill()
            CGRect(origin: .zero, size: size).fill()
            artwork.draw(in: region.offsetBy(dx: 0, dy: size.height - region.maxY - region.minY))
            scene.unlockFocus()
            guard let image = scene.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw SmokeFailure("capture fixture") }
            let overlay = CapturePanel(title: "", size: size, floating: true)
            let canvas = CaptureCanvas(image: image, size: size, autoSnap: false)
            overlay.level = .screenSaver
            overlay.appearance = appearance
            overlay.ignoresMouseEvents = true
            overlay.contentView = canvas
            overlay.center()
            defer { overlay.orderOut(nil) }
            canvas.languageActions = CaptureAction.textActions(in: store.value)
            overlay.makeKeyAndOrderFront(nil)
            try check(overlay.makeFirstResponder(canvas), "capture canvas takes keyboard focus")
            canvas.selection = region
            canvas.refresh()
            try capture(canvas, tag + (width < 440 ? "compact" : "actions"))
            let bar = canvas.subviews.compactMap { $0 as? CaptureBar }.first { $0.buttons[.copy] != nil }
            try check(bar?.buttons[.copy]?.frame.minY == bar?.buttons[.recognize]?.frame.minY &&
                      bar?.buttons[.translate]?.frame.minY == bar?.buttons[.copy]?.frame.minY &&
                      (bar?.frame.height ?? .infinity) <= 86, "OCR, translation and copy share one row")
            guard width == 1024 else { continue }
            var review: LanguagePanel?
            defer { review?.terminate() }
            canvas.perform = { [weak canvas] action in
                guard action == .translate, let picture = canvas?.recognitionImage() else { return }
                review = LanguagePanel(store: store, command: .translate, image: picture, captureOnly: true)
            }
            func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                guard let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
                    timestamp: 0, windowNumber: overlay.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                else { throw SmokeFailure("capture gesture") }
                return event
            }
            let end = CGPoint(x: region.maxX, y: region.midY)
            let inside = CGPoint(x: region.midX, y: region.midY)
            guard let menu = canvas.menu(for: try mouse(.rightMouseDown, inside)) else { throw SmokeFailure("capture menu") }
            let popup = MenuPopupCapturer(menu: menu, excludedIDs: [overlay.windowNumber],
                                          targetPath: output.appendingPathComponent(tag + "menu.png").path)
            let timer = Timer(timeInterval: 0.45, target: popup, selector: #selector(MenuPopupCapturer.captureNow(_:)), userInfo: nil, repeats: false)
            RunLoop.main.add(timer, forMode: .common)
            menu.popUp(positioning: nil, at: inside, in: canvas)
            timer.invalidate()
            popup.capture?.cancel()
            if let error = popup.error { throw error }
            try check(popup.captured && overlay.isKeyWindow && canvas.selection == region, "dismissing the text menu preserves the region and focus")
            canvas.selection = .zero
            canvas.primaryAction = .translate
            canvas.refresh()
            canvas.mouseDown(with: try mouse(.leftMouseDown, region.origin))
            try check(review == nil, "no translation before selection")
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, end))
            try check(review == nil, "no translation during drag")
            canvas.mouseUp(with: try mouse(.leftMouseUp, end))
            guard let result = review else { throw SmokeFailure("release did not start OCR") }
            overlay.orderOut(nil)
            result.panel.appearance = appearance
            result.panel.ignoresMouseEvents = true
            result.focus()
            let model = result.session
            try await eventually("release runs Vision and starts Chinese translation of only the selected line", ms: 10000) {
                model.page == .translate && model.input?.target == "zh-Hans" && model.original.contains("Gate") &&
                !model.original.contains("Booking") && model.review == nil
            }
            try await eventually("screenshot translation returns Apple result or language status", ms: 20000) {
                model.results[.apple] != nil || model.problems[.apple] != nil
            }
            print("Screenshot translation status", model.problems[.apple] ?? "translated")
            try await Task.sleep(for: .milliseconds(300))
            if let content = result.panel.contentView { try capture(content, tag + "translated") }
            result.panel.sendEvent(event(53))
            try check(model.closed && !result.panel.isVisible, "one Escape closes screenshot translation")
        }
    }

    private func translationInput(_ store: PreferenceStore) async throws {
        let window = LanguagePanel(store: store, command: .translate)
        defer { window.terminate() }
        let panel = window.panel, model = window.session
        panel.appearance = NSAppearance(named: L.language == "en" ? .darkAqua : .aqua)
        panel.ignoresMouseEvents = true
        // Only drive the editor with the events below, never with system keyboard input.
        panel.intercept = { _ in true }
        window.focus(translationInput: true)
        try await eventually("typing shortcut focuses the original without a click") {
            panel.isKeyWindow && (panel.firstResponder as? NSTextView)?.isEditable == true
        }
        guard let editor = panel.firstResponder as? NSTextView else { throw SmokeFailure("missing translation editor") }
        editor.insertText("Gate B8", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(500))
        try check(editor.string == "Gate B8" && model.original == editor.string && panel.firstResponder === editor,
                  "the editor keeps the first keystrokes and focus")
        try check(model.input == nil && model.jobs.isEmpty && !model.sent, "typing and pausing keep a private draft")
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.selectedRange())
        try check(editor.hasMarkedText() && !window.handle(event(36)) && !window.handle(event(53)) && model.input == nil,
                  "marked text owns Return and Escape")
        editor.insertText("你好", replacementRange: editor.markedRange())
        try check(window.handle(event(36, flags: .shift, chars: "\r")), "Shift-Return is handled by the editor")
        try await eventually("Shift-Return inserts a line without submitting") { model.original == "Gate B8你好\n" && model.input == nil }
        editor.insertText("Now boarding", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(200))
        if let content = panel.contentView {
            try capture(content, "language-" + L.language + "-input")
            print("Translation editor", panel.backingScaleFactor, content.bounds.size)
            panel.setContentSize(NSSize(width: 538, height: 475))
            try await Task.sleep(for: .milliseconds(150))
            try capture(content, "language-" + L.language + "-input-narrow")
        }
        try check(window.handle(event(36, chars: "\r")), "the translation panel handles Return")
        try check(model.input?.text == "Gate B8你好\nNow boarding" && panel.firstResponder !== editor,
                  "Return submits the complete draft and leaves editing")
        window.focus(translationInput: true)
        try await eventually("repeated shortcut returns focus to the original") { panel.firstResponder === editor }
        editor.insertText("!", replacementRange: editor.selectedRange())
        try await eventually("editing invalidates the previous request without resubmitting") {
            model.input == nil && model.results.isEmpty && model.jobs.isEmpty
        }
    }

    func languageTools() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let store = PreferenceStore(directory: root)
        if CommandLine.arguments.contains("--translation-input") {
            for _ in 0..<5 { try await translationInput(store) }
            return
        }
        if !CommandLine.arguments.contains("--language-offscreen") { try await translationInput(store) }
        let profile = ModelProfile(name: "Local", model: "qwen4")
        let config = LanguageServices(profiles: [profile], chatID: profile.id, translatorID: profile.id, googleCredential: UUID(), googleEnabled: true, retention: 7)
        try check(store.update { $0.languageServices = config; $0.searchHome = false }, "isolated language preferences")
        let launcher = PimTapController(store: store)
        launcher.session.indexing = false
        var routed: PowerCommand?
        launcher.runUtility = { routed = $0 }
        launcher.show()
        launcher.field.editor?.insertText("jtfy", replacementRange: NSRange(location: 0, length: 0))
        launcher.runDefault()
        try check(routed == .language(.jtfy), "launcher dispatches the selected language command")
        launcher.dismiss(restore: false)
        let artwork = NSImage(size: NSSize(width: 700, height: 200))
        artwork.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: artwork.size).fill()
        for (line, y) in [("Now boarding at Gate B8", 112), ("Booking REF X72", 24)] {
            (line as NSString).draw(at: NSPoint(x: 32, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
        }
        artwork.unlockFocus()
        guard let original = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw SmokeFailure("fixture image") }
        let rect = CGRect(origin: .zero, size: artwork.size)
        let mask = CaptureMark(action: .block, color: .black, points: [CGPoint(x: 0, y: 102), CGPoint(x: 700, y: 200)])
        guard let processed = CaptureRender.flatten(original, bounds: rect, selection: rect, marks: [mask]) else { throw SmokeFailure("flatten fixture") }
        let recognized = try await Task.detached { try LocalRecognition.read(processed) }.value
        let text = recognized.map(\.text).joined()
        try check(text.contains("Gate") && !text.contains("Booking") && !text.contains("X72"), "Vision reads the selected image after redaction")
        let canvas = CaptureCanvas(image: original, size: artwork.size, autoSnap: false)
        canvas.languageActions = [.recognize, .translate]
        canvas.selection = rect
        var action: CaptureAction?
        canvas.perform = { action = $0 }
        for primary: CaptureAction in [.copy, .recognize, .translate] {
            canvas.primaryAction = primary
            canvas.refresh()
            try check(canvas.key(event(36)) && action == primary, "Return follows the selected capture action")
        }
        if !CommandLine.arguments.contains("--language-offscreen") {
            try await captureText(artwork, store: PreferenceStore(directory: root.appendingPathComponent("capture-only")))
        }
        let settings = Settings(store: store, keys: HotKeys())
        settings.panel.ignoresMouseEvents = true
        settings.panel.appearance = NSAppearance(named: L.language == "en" ? .darkAqua : .aqua)
        for page in [SettingsPage.features, .models, .recognition, .translation, .conversation] {
            settings.show(page)
            let tag = page == .features ? "features" : page.rawValue
            try capture(settings.surface, "language-" + L.language + "-" + tag)
        }
        try check(store.update { $0.languageServices = nil }, "no configured model")
        settings.show(.features)
        guard let chatToggle = settings.form.subviews.first(where: { $0.identifier?.rawValue == "feature.conversation" }) as? NSSwitch,
              let chatOptions = settings.form.subviews.first(where: { $0.identifier?.rawValue == SettingsPage.conversation.rawValue }) as? NSButton
        else { throw SmokeFailure("missing AI controls") }
        try check(!chatToggle.isEnabled && chatToggle.state == .off && chatOptions.isEnabled, "unconfigured chat is off with access to settings")
        try capture(settings.surface, "language-" + L.language + "-unconfigured")
        chatOptions.performClick(nil)
        try check(settings.page == .conversation, "chat settings available to assign a model")
        try check(store.update { $0.languageServices = config }, "restore model fixture")
        var launched: [LanguageCommand] = []
        settings.launchLanguage = { launched.append($0) }
        for action in LanguageCommand.allCases {
            settings.show(action == .chat ? .conversation : action == .scan ? .recognition : .translation)
            guard let launch = settings.form.subviews.first(where: { $0.identifier?.rawValue == "language.open." + action.rawValue }) as? NSButton,
                  let key = settings.form.subviews.first(where: { $0.identifier?.rawValue == "language.key." + action.rawValue }) as? NSButton
            else { throw SmokeFailure("language row unavailable") }
            launch.performClick(nil)
            key.performClick(nil)
            try check(launched.last == action && settings.target == .language(action) && settings.recording, "independent action and recorder " + action.rawValue)
            settings.resetCandidate()
            settings.render()
        }
        try check(store.update { $0.languageKeys = ["translate": .suggested, "chat": .alternate] }, "fixture has two distinct language shortcuts")
        settings.render()
        guard let clearChat = settings.form.subviews.first(where: { $0.identifier?.rawValue == "language.key.chat" }) as? NSButton
            else { throw SmokeFailure("chat recorder") }
        clearChat.performClick(nil)
        settings.select(nil)
        settings.saveKey()
        try check(store.value.languageKeys == ["translate": .suggested], "removing a chat key keeps the translation key")
        settings.panel.setContentSize(NSSize(width: settings.form.width + 48, height: 510))
        for page in [SettingsPage.models, .translation] {
            settings.page = page
            settings.render()
            settings.surface.layoutSubtreeIfNeeded()
            try check(!settings.tabs.sidebar && settings.tabs.options.count == SettingsPage.tabs.count &&
                      settings.tabs.options[settings.tabs.selectedSegment].title == page.tab.tabTitle &&
                      settings.tabs.options.allSatisfy { settings.tabs.bounds.contains($0.frame) },
                      "narrow navigation includes models and retains current selection")
            try capture(settings.surface, "language-" + L.language + "-" + page.rawValue + "-narrow")
        }
        settings.close()
        settings.keys.stop()
        let editor = LanguagePanel(store: store, command: .translate)
        let model = editor.session, panel = editor.panel
        panel.ignoresMouseEvents = true
        panel.intercept = { _ in true }
        defer { editor.terminate() }
        let name = "language-" + L.language + "-"
        panel.appearance = NSAppearance(named: L.language == "en" ? .darkAqua : .aqua)
        func snapshot(_ tag: String) async throws {
            try await Task.sleep(for: .milliseconds(250))
            guard let content = panel.contentView else { throw SmokeFailure("no language view") }
            try capture(content, name + tag)
            print("Native panel", panel.backingScaleFactor, content.bounds.size)
        }
        model.original = "Now boarding at Gate B8."
        model.input = TranslationInput(text: model.original, source: TranslationInput.detect(model.original), target: "zh-Hans")
        model.results = [.apple: "现在请前往 B8 登机口登机。", .google: "正在 B8 登机口登机。", .model: "B8 登机口现已开始登机。"]
        model.sent = true
        if CommandLine.arguments.contains("--language-offscreen") {
            print("Offscreen views only. Window activation and keyboard focus are unverified.")
            panel.contentView?.layoutSubtreeIfNeeded()
        } else {
            editor.focus()
            try await eventually("language panel has keyboard focus") { panel.isKeyWindow }
        }
        func verifyCapture(_ tag: String) async throws {
            guard !CommandLine.arguments.contains("--language-offscreen") else { return }
            if #available(macOS 14.4, *), tag == "screen" || tag == "chat-screen" {
                try await languageSnap(panel, tag: name + tag + "-snap")
            }
            let original = panel.contentView, page = model.page, draft = model.question, review = model.review?.body
            let overlay = CapturePanel(title: "", size: NSSize(width: 1, height: 1), floating: true)
            defer { overlay.orderOut(nil); editor.focus() }
            try check(CaptureWindows.foregroundPanel() === panel, "screenshot source is current page " + tag)
            overlay.makeKeyAndOrderFront(nil)
            try await eventually("capture overlay takes focus") { overlay.isKeyWindow && !panel.isKeyWindow }
            try check(panel.sharingType == .readOnly && panel.isVisible && original === panel.contentView && original?.isHidden == false &&
                      model.page == page && draft == model.question && review == model.review?.body && !model.closed,
                      "capture preserves visible content, draft and confirmation " + tag)
            if #available(macOS 14.4, *) {
                let windows = try CaptureWindows(await SCShareableContent.currentProcess, including: panel)
                try check(windows.included.map(\.windowID) == [CGWindowID(panel.windowNumber)], "capture includes source and excludes overlay")
                try await captureReviewWindow(panel.windowNumber, to: ".build/Smoke/" + name + tag + ".png")
            }
        }
        try await snapshot("translate")
        try await verifyCapture("screen")
        let speaker = SpeechFixture()
        model.speaker = speaker
        model.toggleSpeech(.original)
        try check(model.speaking == .original, "original speech is active")
        try await snapshot("speak-original")
        model.toggleSpeech(.result(.apple))
        try check(model.speaking == .result(.apple), "result speech replaces the original")
        let full = panel.contentView!.bounds.size
        panel.setContentSize(NSSize(width: 538, height: 475))
        try await snapshot("speak-result")
        panel.setContentSize(full)
        try check(editor.handle(event(53)) && model.speaking == nil && model.page == .translate, "Escape stops only speech")
        if CommandLine.arguments.contains("--speech-checks") {
            try await speaker.render("Now boarding at Gate B8.", language: "en", expected: "en-US")
            try await speaker.render("你好，欢迎登机。", language: "zh-Hans", expected: "zh-CN")
            try await speaker.render("你好，歡迎登機。", language: "zh-Hant", expected: "zh-TW")
            model.speaker = TranslationSpeech(volume: 0)
            model.toggleSpeech(.original)
            try await Task.sleep(for: .milliseconds(240))
            model.toggleSpeech(.result(.apple))
            try await Task.sleep(for: .milliseconds(400))
            try check(model.speaking == .result(.apple), "late speech callbacks cannot clear a new utterance")
            try await eventually("system speech ends and restores play button", ms: 15000) { model.speaking == nil }
            model.toggleSpeech(.original)
            model.toggleSpeech(.original)
            try check(model.speaking == nil, "second press stops system speech immediately")
        }
        model.settings(.translation)
        try await snapshot("providers")
        try await verifyCapture("providers-screen")
        model.original = ""
        model.invalidate()
        model.returnFromSettings()
        model.config.googleEnabled = false; model.config.modelEnabled = false
        model.original = "Now boarding at Gate B8."
        if #available(macOS 15, *), !CommandLine.arguments.contains("--language-offscreen") {
            model.sent = false
            model.refreshTranslation()
            try await eventually("Apple returns a translation or an actionable language status", ms: 20000) {
                model.results[.apple] != nil || model.problems[.apple] != nil
            }
            print("Apple translation status", model.problems[.apple] ?? "translated")
            try await snapshot("apple")
            model.applySelection(.text("// Retry when the connection times out.\nreturn false;"))
            try check(model.input?.source == "en" && model.input?.target == "zh-Hans" && model.review == nil,
                      "selected English code starts Chinese translation without another action")
            try await eventually("selected text receives Apple result or language status", ms: 20000) {
                model.results[.apple] != nil || model.problems[.apple] != nil
            }
            try await snapshot("selection")
            model.invalidate(); model.original = ""
            model.applySelection(.permission)
            try await snapshot("selection-access")
            model.selectionNeedsPermission = false; model.note = ""
        }
        model.config = config
        panel.makeFirstResponder(nil)
        try check(editor.handle(event(125)) && model.selected == .google, "arrow selects second translation")
        model.lines = [RecognizedLine(text: "Now boarding at Gate BB.", uncertain: true), RecognizedLine(text: "REF X72", selected: false)]
        model.sent = false
        model.image = original
        model.page = .ocr
        try await snapshot("ocr")
        try await verifyCapture("ocr-screen")
        model.page = .image
        try await verifyCapture("image-screen")
        model.page = .ocr
        model.lines[0].text = "Now boarding at Gate B8."
        model.translateLines()
        try check(model.original == "Now boarding at Gate B8." && model.results.isEmpty, "only checked corrected lines forwarded, stale results invalidated")
        model.invalidate()
        model.ask("Gate B8")
        try check(model.chat.turns.isEmpty && model.quote == "Gate B8", "new chat for external reference")
        model.question = "OK?"
        model.send()
        try check(model.review?.body.contains("Gate B8") == true && !model.generating, "explicit review before sending")
        try check(editor.handle(event(36)) && model.review == nil && !model.generating, "Return cancels review")
        model.resetChat()
        try await snapshot("chat-empty")
        model.chat.turns = [DialogueTurn(question: L.language == "en" ? "Write a boarding reminder." : "请帮我写一条英文登机提醒。", answer: "Your flight is now boarding at Gate B8."),
            DialogueTurn(question: L.language == "en" ? "Shorter, with the gate number." : "更简短些，保留登机口。", answer: "Now boarding at Gate B8.")]
        model.question = L.language == "en" ? "Add the time, 10:20." : "再加上时间 10:20。"
        try await snapshot("chat")
        try check(panel.title == LanguageCommand.chat.title, "chat title follows navigation from translation")
        try await verifyCapture("chat-screen")
        let completed = model.chat.updated
        model.chat.updated = completed.addingTimeInterval(-1801)
        try await snapshot("idle")
        try check(model.needsNewChat && model.context.isEmpty && model.review == nil, "idle chat excludes previous exchanges")
        model.chat.updated = completed
        model.history = [model.chat]
        model.page = .history
        try await snapshot("history")
        try await verifyCapture("history-screen")
        model.page = .chat
        panel.setContentSize(NSSize(width: 538, height: 475))
        model.page = .chat
        try await snapshot("chat-compact")
        panel.setContentSize(NSSize(width: 854, height: 550))
        try check(store.update { $0.languageServices?.webSearch = WebSearchConfig(provider: .searxng, searxURL: "http://127.0.0.1:8080/search") }, "fixture search provider")
        model.settings(.chat)
        try await snapshot("chat-model")
        model.returnFromSettings()
        try await Task.sleep(for: .milliseconds(120))
        try check(store.update { $0.languageServices?.webSearch = WebSearchConfig(provider: .tavily) }, "fixture Tavily settings")
        model.settings(.search)
        try await snapshot("tavily")
        model.returnFromSettings()
        try await Task.sleep(for: .milliseconds(120))
        try check(store.update { $0.languageServices?.webSearch = WebSearchConfig(provider: .searxng, searxURL: "http://127.0.0.1:8080/search") }, "restore search fixture")
        model.settings(.search)
        try await snapshot("search")
        model.returnFromSettings()
        try await Task.sleep(for: .milliseconds(120))
        model.searchWeb()
        try check(model.review?.body.contains("10:20") == true && model.review?.body.contains("Gate B8") == false && model.searchTask == nil,
                  "search preview includes only the question")
        try await snapshot("search-review")
        try await verifyCapture("review-screen")
        try check(model.searchTask == nil && model.chatTask == nil, "focusing a review does not send it")
        model.review = nil
        model.settings()
        try await snapshot("settings")
        panel.setContentSize(NSSize(width: 538, height: 475))
        try await snapshot("compact")
        try await verifyCapture("settings-screen")
    }

    func chatImages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let store = PreferenceStore(directory: root)
        let profile = ModelProfile(name: "Local", model: "vision-demo", multimodal: true)
        try check(store.update { $0.languageServices = LanguageServices(profiles: [profile], chatID: profile.id) }, "isolated image profile")
        let board = NSPasteboard.withUniqueName()
        let window = LanguagePanel(store: store, command: .chat, pasteboard: board)
        let model = window.session, panel = window.panel
        let clips = ClipController(store: store, board: board)
        clips.onClose = { _ in window.focus() }
        defer { clips.close(resume: false); board.releaseGlobally(); window.terminate() }
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.appearance = NSAppearance(named: .aqua)
        window.focus()
        func snapshot(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(200))
            try capture(panel.contentView!, "chat-images-" + L.language + "-" + name)
        }
        let prompt = L.language == "en" ? "Describe this image." : "请描述这张图片。"
        try await eventually("question editor has keyboard focus") { window.chatDestination() != nil }
        let input = panel.firstResponder as! NSTextView
        input.insertText("draft", replacementRange: input.selectedRange())
        try check(panel.performKeyEquivalent(with: event(0, flags: .command, chars: "a")) && input.selectedRange().length == 5, "select all in the question")
        let group = clips.library.saved.groups[0].id
        try check(clips.library.save(Clip(text: prompt), group: group) != nil, "save fixture snippet")
        guard let destination = window.chatDestination() else { throw SmokeFailure("missing paste target") }
        clips.show(destination: destination, initial: .snippets)
        try await eventually("clipboard gets focus") { clips.panel.isKeyWindow }
        clips.perform(paste: true)
        try await eventually("clipboard replaces selection without sending") { model.question == prompt && model.chatTask == nil && !clips.panel.isVisible }
        let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/PimTap.png"))
        board.clearContents(); board.setData(data, forType: .png)
        try check(panel.performKeyEquivalent(with: event(9, flags: .command, chars: "v")) && model.attachment != nil, "Command-V pastes image alongside text")
        try await snapshot("draft")
        panel.setContentSize(NSSize(width: 538, height: 430))
        panel.appearance = NSAppearance(named: .darkAqua)
        try await snapshot("narrow")
        panel.setContentSize(NSSize(width: 854, height: 550))
        model.send()
        try check(model.review?.attachment != nil && model.chatTask == nil && window.chatDestination() == nil, "review protects the draft")
        try await snapshot("review")
        try check(window.handle(event(53)) && model.review == nil && model.attachment != nil, "escape retains attachment")
        model.settings(.models)
        try await snapshot("model")
        print("Scale", panel.backingScaleFactor)
    }

    func chatMarkdown() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let store = PreferenceStore(directory: root)
        let profile = ModelProfile(name: "Local", model: "qwen4")
        let config = LanguageServices(profiles: [profile], chatID: profile.id, retention: 7)
        try check(store.update { $0.languageServices = config; $0.searchHome = false }, "isolated markdown chat preferences")

        let editor = LanguagePanel(store: store, command: .chat)
        let model = editor.session, panel = editor.panel
        panel.ignoresMouseEvents = true
        panel.intercept = { _ in true }
        defer { editor.terminate() }

        let zhReply = """
        # 多模态 Agent 是什么

        一句话概括：**能同时"看懂、听懂、读通"多种类型的信息，并且能自主规划步骤、调用工具、动手完成任务的 AI 系统。**

        ## 一、多模态 (Multimodal)

        - **图像**：照片、截图、图表、扫描件
        - **音频**：语音、环境音、音乐
        - **结构化数据**：`JSON`、表格、数据库与 `snake_case_field`

        关键在于把这些不同形式的数据**对齐到同一套理解空间**里，参见 [示例文档](https://example.com/multimodal)。

        ## 二、Agent (智能体)

        ```
        感知环境 → 规划/分解任务 → 调用工具执行 → 观察结果 → 调整 → 循环……
        ```

        > 它具备四个要素：**感知、记忆、规划、行动（工具调用）**。

        ## 三、和"多模态大模型"的区别

        | 维度 | 多模态大模型 | 多模态 Agent |
        | :--- | :---: | ---: |
        | **核心能力** | 理解并生成回复 | 自主规划与调用工具 |
        | **交互方式** | 单次问答 | 闭环执行任务 |

        ```swift
        struct AgentStep {
            let tool: String
            let result: String
        }
        ```
        """

        let enReply = """
        # What Is a Multimodal Agent?

        In short: **an AI system that reads text, images, and audio while planning steps and calling tools autonomously.**

        ## Key Components

        1. **Perception** — parses screenshots, audio, and `structured_data`
        2. **Planning** — breaks down goals into executable actions
          - [x] Verify inputs before tool execution
          - [ ] Review output against [documentation](https://example.com/agent)

        > The difference is *closed-loop execution*, not ~~single-shot~~ replies.

        | Aspect | Multimodal LLM | Multimodal Agent |
        | :--- | :---: | ---: |
        | **Core role** | Answers prompts | Completes tasks |
        | **Tool use** | Optional | Native loop |

        ```swift
        func planNextStep(observation: String) -> String { "run_tool" }
        ```
        """

        let isEnglish = L.language == "en"
        model.chat.turns = [
            DialogueTurn(
                question: isEnglish ? "Explain what a multimodal agent is." : "什么是多模态 Agent？",
                answer: isEnglish ? enReply : zhReply
            )
        ]

        let variants: [(String, NSAppearance.Name, NSSize)] = [
            ("light", .aqua, NSSize(width: 854, height: 980)),
            ("dark", .darkAqua, NSSize(width: 854, height: 760)),
            ("narrow-light", .aqua, NSSize(width: 538, height: 640)),
            ("contrast-dark", .accessibilityHighContrastDarkAqua, NSSize(width: 854, height: 760)),
        ]
        for (tag, appearance, size) in variants {
            panel.appearance = NSAppearance(named: appearance)
            panel.setContentSize(size)
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
            guard let content = panel.contentView else { throw SmokeFailure("no chat view") }
            try capture(content, "chat-markdown-" + L.language + "-" + tag)
        }
    }
}
#endif
