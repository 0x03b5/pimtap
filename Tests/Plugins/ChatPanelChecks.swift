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
            panel.submit?()
            guard let dialog = panel.childWindows?.first as? Dialog else {
                fatalError(panel.status.stringValue)
            }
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
            other.orderOut(nil)
            panel.finish()
            precondition(draft.string.isEmpty && fields[2].stringValue.isEmpty && panel.task == nil)
        }
        print("PASS · Chat review cancellation, screenshot visibility, focus loss and cleanup in light and dark appearances")
    }
}
