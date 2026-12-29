import AppKit

// Entry point for an isolated test binary. No testing hooks in published plugins.
@main @MainActor
struct ChatPanelChecks {
    static func main() {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = MainPanel()
            let chinese = ProcessInfo.processInfo.environment["PIMTAP_LANGUAGE"] != "en"
            precondition(panel.title == (chinese ? "AI 快速对话" : "AI Quick Chat"))
            panel.appearance = NSAppearance(named: appearance)
            panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
            let fields = panel.surface.subviews.compactMap { $0 as? NSTextField }.filter { $0.isEditable }
            precondition(fields.count == 3)
            fields[0].stringValue = "https://example.invalid/v1/chat/completions"
            fields[1].stringValue = "fixture"
            fields[2].stringValue = "synthetic-key"
            let draft = panel.initialFirstResponder as! NSTextView
            draft.string = "synthetic question"
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(draft)
            let select = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
            precondition(panel.performKeyEquivalent(with: select) && draft.selectedRange().length == draft.string.count)
            draft.setSelectedRange(NSRange(location: draft.string.count, length: 0))
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.clearContents()
            board.setString("do not insert", forType: .string)
            func ticket() -> Data {
                withUnsafeBytes(of: UInt64(board.changeCount).littleEndian) { Data([2]) + Data($0) }
            }
            let stale = ticket()
            board.clearContents()
            board.setString("synthetic question", forType: .string)
            draft.string = ""
            panel.receive(stale, board: board)
            precondition(draft.string.isEmpty)
            let signal = ticket()
            panel.receive(signal.prefix(4), board: board)
            precondition(draft.string.isEmpty)
            panel.receive(signal.dropFirst(4) + Data([1]), board: board)
            precondition(draft.string == "synthetic question" && panel.task == nil)
            board.clearContents()
            let png = try! Data(contentsOf: URL(fileURLWithPath: "docs/PimTap.png"))
            board.setData(png, forType: .png)
            let check = panel.surface.subviews.compactMap { $0 as? Check }.first { $0.title == L.text("chat.multimodal") }!
            let preview = panel.surface.subviews.compactMap { $0 as? NSImageView }.first!
            precondition(check.state == .off && panel.pasteImage(from: board) && preview.image == nil)
            check.performClick(nil)
            panel.receive(ticket(), board: board)
            precondition(preview.image != nil && panel.task == nil)
            func snapshot(_ view: NSView, _ name: String) {
                guard let path = ProcessInfo.processInfo.environment["PIMTAP_CHAT_SCREENSHOTS"] else { return }
                view.layoutSubtreeIfNeeded()
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                let tag = appearance == .aqua ? "light" : "dark"
                let file = URL(fileURLWithPath: path).appendingPathComponent("plugin-" + L.language + "-" + tag + "-" + name + ".png")
                try! rep.representation(using: .png, properties: [:])!.write(to: file)
            }
            snapshot(panel.surface, "draft")
            panel.submit?()
            guard let dialog = panel.childWindows?.first as? Dialog else {
                fatalError(panel.status.stringValue)
            }
            precondition(dialog.surface.subviews.contains { ($0 as? NSImageView)?.image != nil })
            board.clearContents()
            board.setString("ignore during review", forType: .string)
            panel.receive(ticket(), board: board)
            precondition(!panel.pasteImage(from: board) && draft.string == "synthetic question")
            snapshot(dialog.surface, "review")
            precondition(dialog.cancel.title == (chinese ? "取消" : "Cancel"))
            precondition(dialog.firstResponder === dialog.cancel && panel.task == nil)
            dialog.cancel.performClick(nil)
            precondition(panel.childWindows?.isEmpty != false && !panel.ignoresMouseEvents && panel.task == nil)
            panel.submit?()
            let review = panel.childWindows!.first as! Dialog
            let live = ProcessInfo.processInfo.environment["PIMTAP_LIVE_FOCUS"] == "1"
            let other = KeyPanel(title: "", size: NSSize(width: 1, height: 1), floating: true)
            if live {
                precondition(review.isKeyWindow)
                other.makeKeyAndOrderFront(nil)
                precondition(other.isKeyWindow)
            } else { review.onResignKey?() }
            precondition(review.isVisible && review.completion != nil && panel.task == nil)
            precondition(panel.sharingType == .readOnly && review.sharingType == .readOnly)
            precondition(draft.window === panel && fields[2] is NSSecureTextField)
            review.cancel.performClick(nil)
            if live { other.makeKeyAndOrderFront(nil) }
            precondition(draft.string == "synthetic question" && panel.task == nil && panel.isVisible)
            precondition(preview.image != nil)
            let remove = panel.surface.subviews.compactMap { $0 as? Button }.first { $0.title == L.text("chat.removeImage") }!
            remove.performClick(nil)
            precondition(preview.image == nil && draft.string == "synthetic question")
            other.orderOut(nil)
            panel.finish()
            precondition(draft.string.isEmpty && fields[2].stringValue.isEmpty && panel.task == nil)
        }
        print("PASS · Chat review cancellation, screenshot visibility, focus loss and cleanup in light and dark appearances")
    }
}
