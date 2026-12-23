#if DEBUG
import AppKit
@testable import PimTapKit

// Receive real Command-V through AppKit, reading only the test's private board.
final class PasteReceiver: NSTextView {
    override func paste(_ sender: Any?) {
        let root = Bundle.main.bundleURL.deletingLastPathComponent()
        let board = NSPasteboard(name: .init(root.lastPathComponent))
        guard readSelection(from: board) else {
            try? Data().write(to: root.appendingPathComponent("rejected"))
            return
        }
        if let storage = textStorage, storage.length > 0,
           storage.attribute(.attachment, at: storage.length - 1, effectiveRange: nil) is NSTextAttachment {
            try? Data().write(to: root.appendingPathComponent("attachment"))
        }
        try? Data(string.utf8).write(to: root.appendingPathComponent("inserted"), options: .atomic)
    }
}

extension NativeChecks {
    // Opt-in with an external editor focused. Never send keys or read its contents.
    func clipFocus() async throws {
        let board = NSPasteboard.withUniqueName()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PimTapSmoke-" + UUID().uuidString)
        let clips = ClipController(store: PreferenceStore(directory: root), board: board)
        defer {
            clips.close(resume: false)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        // Let the accessory app finish launching before it takes keyboard focus.
        try await Task.sleep(for: .milliseconds(300))
        guard let original = PasteTarget(clips.options) else { throw SmokeFailure("focus an external text field before running --clip-focus") }
        clips.show(destination: .paste(original))
        try await eventually("test panel owns the keyboard") { clips.panel.isKeyWindow }
        try await Task.sleep(for: .milliseconds(180))
        print("App-level focus still available:", original.matches(clips.options))
        try check(original.matches(clips.options, panelIsKey: clips.panel.isKeyWindow), "original input confirmed while choosing history")
        clips.close(resume: false)
        try await Task.sleep(for: .milliseconds(60))
        try check(original.matches(clips.options), "strict app, window and input match after dismissal")
    }

    func clipAccess() throws {
        let board = NSPasteboard.withUniqueName()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PimTapSmoke-" + UUID().uuidString)
        let clips = ClipController(store: PreferenceStore(directory: root), board: board)
        defer {
            clips.close(resume: false)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        clips.library.refresh(ClipOptions(recording: true), adding: Clip(source: "org.demo.Editor", text: "丙"))
        board.clearContents()
        board.setString("unchanged", forType: .string)
        clips.panel.appearance = NSAppearance(named: .aqua)
        clips.show(destination: .needsAccess, initial: .history)
        let beforeSetup = board.changeCount
        try check(!clips.view.enablePaste.isHidden && clips.view.paste.isHidden && !clips.view.copy.currentlySelected,
                  "missing permission offers setup instead of silently copying")
        try capture(clips.view, "clipboard-access-" + L.language)
        clips.panel.sendEvent(event(36, chars: "\r"))
        guard let dialog = clips.dialog else { throw SmokeFailure("missing permission explanation") }
        try capture(dialog.surface, "clipboard-access-dialog-" + L.language)
        dialog.sendEvent(event(53))
        try check(clips.dialog == nil && clips.view.input.editor != nil, "cancel restores clipboard search")
        try check(board.changeCount == beforeSetup, "permission prompt leaves clipboard untouched")
        clips.panel.sendEvent(event(8, flags: .command, chars: "c"))
        try check(!clips.panel.isVisible && board.string(forType: .string) == "丙" && clips.pendingPaste == nil,
                  "explicit copy works without Accessibility access")
    }

    func clipPaste() async throws {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw SmokeFailure("Accessibility access required") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PimTapSmoke-" + UUID().uuidString)
        let board = NSPasteboard(name: .init(root.lastPathComponent))
        let prefs = PreferenceStore(directory: root)
        let clips = ClipController(store: prefs, board: board)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let previous = NSWorkspace.shared.frontmostApplication
        defer {
            clips.close(resume: false)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
            if previous?.isTerminated == false { previous?.activate() }
        }
        let (url, id) = try ProjectReceiver.make(in: root, regular: true)
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--paste-window"]
        config.addsToRecentItems = false
        let receiver = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard receiver.bundleIdentifier == id else { throw SmokeFailure("unexpected paste receiver") }
        defer { receiver.terminate() }
        let rootAX = AXUIElementCreateApplication(receiver.processIdentifier)
        try await eventually("activate receiver") {
            AXUIElementSetAttributeValue(rootAX, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
        }
        try await eventually("receiver active") { NSWorkspace.shared.frontmostApplication == receiver }
        try await eventually("receiver has a focused text view") { receiver.isActive && PasteTarget(prefs.value.clips) != nil }
        for value in ["甲", "乙", "丙"] {
            clips.library.refresh(ClipOptions(recording: true), adding: Clip(source: id, sourceName: "TextEdit", text: value))
        }
        func openHistory() throws {
            guard receiver.isActive else { throw SmokeFailure("receiver lost focus") }
            clips.show(allowPaste: true, initial: .history)
            guard receiver.isActive, !clips.view.paste.isHidden else { throw SmokeFailure("unverified paste receiver") }
        }
        let result = root.appendingPathComponent("inserted")
        let sample = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { rect in
            NSColor.systemGreen.setFill(); rect.fill(); return true
        }
        guard let tiff = sample.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw SmokeFailure("PNG fixture")
        }
        var expected = ""
        for (row, doubleClick) in [(1, false), (2, true), (0, false), (0, true)] {
            if row == 0 && !doubleClick {
                clips.library.refresh(ClipOptions(recording: true), adding: Clip(source: id, sourceName: "Preview", png: png))
            }
            try openHistory()
            try await eventually("history offers paste") { clips.panel.isKeyWindow && !clips.view.paste.isHidden && receiver.isActive }
            if FileManager.default.fileExists(atPath: result.path) { try FileManager.default.removeItem(at: result) }
            if doubleClick {
                guard let table = clips.view.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? NSTableView }).first else { throw SmokeFailure("clip table") }
                let rect = table.rect(ofRow: row)
                let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
                for count in 1...2 {
                    let mouse = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: clips.panel.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 1)!
                    clips.panel.sendEvent(mouse)
                }
            } else {
                if row > 0 { clips.panel.sendEvent(event(125)) }
                try capture(clips.view, (row == 0 ? "clipboard-image-" : "clipboard-paste-") + L.language)
                clips.panel.sendEvent(event(36, chars: "\r"))
            }
            let selection = row == 0 ? "\u{fffc}" : (doubleClick ? "甲" : "乙")
            expected += selection
            let correct = row == 0 ? board.data(forType: .png) == png : board.string(forType: .string) == selection
            try check(!clips.panel.isVisible && correct, "selected row copied and panel closed")
            let action = doubleClick ? "double-click" : "Return"
            try await eventually(action + " delivers Paste to the receiver", ms: 1000) {
                FileManager.default.fileExists(atPath: result.path) || FileManager.default.fileExists(atPath: root.appendingPathComponent("rejected").path)
            }
            try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("rejected").path), "AppKit accepts the private board")
            try await eventually(action + (row == 0 ? " inserts image once" : " inserts text once"), ms: 1000) {
                (try? String(contentsOf: result, encoding: .utf8)) == expected
            }
        }
        try check(FileManager.default.fileExists(atPath: root.appendingPathComponent("attachment").path), "receiver inserted an image attachment")
        guard let image = clips.library.history.first, image.png != nil, clips.library.delete(image) else { throw SmokeFailure("remove image fixture") }
        try openHistory()
        clips.panel.sendEvent(event(36, chars: "\r"))
        guard let interrupted = clips.pendingPaste else { throw SmokeFailure("paste not scheduled") }
        board.clearContents()
        board.setString("changed", forType: .string)
        await interrupted.value
        try check(!clips.panel.isVisible && clips.rows.isEmpty && board.string(forType: .string) == "changed",
                  "clipboard replacement cancels paste without revealing history")
        ActionReceipt.dismiss()
        try openHistory()
        clips.panel.sendEvent(event(36, chars: "\r"))
        guard let previousPaste = clips.pendingPaste else { throw SmokeFailure("missing paste before reopen") }
        try openHistory()
        try check(previousPaste.isCancelled, "reopening history cancels the previous paste")
        clips.panel.sendEvent(event(36, chars: "\r"))
        guard let superseded = clips.pendingPaste else { throw SmokeFailure("missing paste before command switch") }
        clips.cancelPendingPaste()
        try check(superseded.isCancelled && clips.pendingPaste == nil, "another command can cancel a pending paste")
        try openHistory()
        let count = board.changeCount
        try check(prefs.update { $0.clips.excluded = [id] }, "exclude target while browsing")
        for _ in 0..<2 { clips.panel.sendEvent(event(36, chars: "\r")) }
        try check(clips.panel.isVisible && board.changeCount == count, "invalid target blocks repeated Return before writing")
        clips.panel.sendEvent(event(8, flags: .command, chars: "c"))
        let inserted = try String(contentsOf: result, encoding: .utf8)
        try check(!clips.panel.isVisible && board.string(forType: .string) == "丙" && inserted == expected, "copy actions never paste")
    }
}
#endif
