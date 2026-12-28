import AppKit
import Carbon.HIToolbox

enum SelectionResult: Equatable {
    case text(String), permission, secure, target, empty, unavailable, clipboard, tooLong, cancelled

    static func checked(_ text: String) -> Self {
        guard text.utf8.count <= 256 * 1024 else { return .tooLong }
        return text.cleaned.isEmpty ? .empty : .text(text)
    }
}

/// Read before ordering any new panel in. Some editors expose only an AX range,
/// others implement Copy but do not publish the text through Accessibility.
@MainActor
enum SelectionReader {
    private static func attribute(_ name: String, _ element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ name: String, _ root: AXUIElement) -> AXUIElement? {
        guard let value = attribute(name, root), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func protected(_ field: AXUIElement) -> Bool {
        attribute(kAXSubroleAttribute, field) as? String == kAXSecureTextFieldSubrole ||
            attribute("AXProtectedContent", field) as? Bool == true
    }

    static func resolve(text: String?, range: CFRange?, rangedText: () -> String?) -> SelectionResult? {
        if let text, !text.isEmpty { return .checked(text) }
        guard let range else { return nil }
        // Copy with no selection can copy an entire line in a code editor.
        guard range.location >= 0, range.length > 0 else { return .empty }
        guard range.length <= 256 * 1024 else { return .tooLong }
        if let text = rangedText(), !text.isEmpty { return .checked(text) }
        return nil
    }

    private static func direct(_ field: AXUIElement) -> SelectionResult? {
        let text = attribute(kAXSelectedTextAttribute, field) as? String
        if let text, !text.isEmpty { return .checked(text) }
        guard let raw = attribute(kAXSelectedTextRangeAttribute, field), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = raw as! AXValue
        var range = CFRange()
        guard AXValueGetType(value) == .cfRange, AXValueGetValue(value, .cfRange, &range) else { return nil }
        return resolve(text: text, range: range) {
            var result: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                            value, &result) == .success else { return nil }
            return result as? String
        }
    }

    // Some Java and web editors expose no AX window, but WindowServer can still
    // identify the same frontmost document without reading any window contents.
    static func windowID(for pid: pid_t, in windows: [[String: Any]]) -> CGWindowID? {
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid &&
            window[kCGWindowLayer as String] as? Int == 0 {
            if let id = window[kCGWindowNumber as String] as? CGWindowID { return id }
        }
        return nil
    }

    private static func windowID(for pid: pid_t) -> CGWindowID? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        return windowID(for: pid, in: windows)
    }

    static func read(from front: NSRunningApplication?, monitor: ClipMonitor?) async -> SelectionResult {
        guard AXIsProcessTrusted() else { return .permission }
        guard let front, front != .current else { return .target }
        guard !IsSecureEventInputEnabled() else { return .secure }
        func active() -> Bool {
            !Task.isCancelled && !front.isTerminated && NSWorkspace.shared.frontmostApplication == front && !IsSecureEventInputEnabled()
        }
        guard active() else { return .unavailable }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.22)
        func currentField() -> AXUIElement? {
            if let focused = element(kAXFocusedUIElementAttribute, app) { return focused }
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.22)
            var pid: pid_t = 0
            guard let focused = element(kAXFocusedUIElementAttribute, system),
                  AXUIElementGetPid(focused, &pid) == .success, pid == front.processIdentifier else { return nil }
            return focused
        }
        let field = currentField()
        if let field {
            AXUIElementSetMessagingTimeout(field, 0.22)
            guard !protected(field) else { return .secure }
            if let result = direct(field) { return active() ? result : .cancelled }
        }
        guard CGPreflightPostEventAccess() else { return .permission }
        func currentWindow() -> AXUIElement? {
            element(kAXFocusedWindowAttribute, app) ?? element(kAXMainWindowAttribute, app)
        }
        let window = currentWindow()
        let windowNumber = window == nil ? windowID(for: front.processIdentifier) : nil
        guard window != nil || windowNumber != nil, let bundle = front.bundleIdentifier else { return .target }
        func sameTarget() -> Bool {
            guard active(), NSApp.keyWindow?.isKeyWindow != true else { return false }
            if let window {
                guard let current = currentWindow(), CFEqual(current, window) else { return false }
            } else if windowID(for: front.processIdentifier) != windowNumber { return false }
            let focused = currentField()
            if let field { return focused.map { CFEqual(field, $0) && !protected($0) } ?? false }
            return focused == nil
        }
        // Avoid turning a held Option/Control shortcut into another editor command.
        func modifiersReleased() -> Bool {
            CGEventSource.flagsState(.combinedSessionState).intersection([.maskAlternate, .maskControl, .maskShift]).isEmpty
        }
        for _ in 0..<75 {
            guard active() else { return .cancelled }
            if modifiersReleased() { break }
            try? await Task.sleep(for: .milliseconds(12))
        }
        guard sameTarget(), modifiersReleased() else { return .cancelled }
        let board = NSPasteboard.general
        guard !ClipMonitor.systemPermissionRequired(board) else { return .clipboard }
        return await copy(from: bundle, board: board, monitor: monitor, matches: sameTarget) {
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else { return false }
            down.flags = .maskCommand; up.flags = .maskCommand
            down.postToPid(front.processIdentifier); up.postToPid(front.processIdentifier)
            return true
        }
    }

    // Keep every representation, including rich text and multiple items. Refuse
    // to issue Copy if the current pasteboard cannot be safely restored.
    private static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem]? {
        guard let originals = board.pasteboardItems, originals.count <= 64 else { return nil }
        var remaining = 16 * 1024 * 1024
        var saved = [NSPasteboardItem]()
        for item in originals {
            guard !item.types.isEmpty, item.types.allSatisfy({ type in
                type == ClipBoard.marker || type == .fileURL || (!ClipBoard.blocked.contains(type) && !type.rawValue.lowercased().contains("promise"))
            }) else { return nil }
            let clone = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining, clone.setData(data, forType: type) else { return nil }
                remaining -= data.count
            }
            saved.append(clone)
        }
        return saved
    }

    static func copy(from bundle: String, board: NSPasteboard, monitor: ClipMonitor? = nil,
                     matches: () -> Bool, perform: () -> Bool) async -> SelectionResult {
        let before = board.changeCount
        guard let saved = snapshot(board) else { return .clipboard }
        guard matches(), before == board.changeCount, !Task.isCancelled else { return .cancelled }
        monitor?.copyingSelection = true
        defer { monitor?.copyingSelection = false }
        guard perform() else { return .unavailable }
        for _ in 0..<50 {
            if board.changeCount != before { break }
            guard !Task.isCancelled else { return .cancelled }
            try? await Task.sleep(for: .milliseconds(12))
        }
        let changed = board.changeCount
        guard changed != before else { return .empty }
        guard changed == before &+ 1, matches(), !Task.isCancelled else { return .cancelled }
        // A writer may declare ownership before it publishes the text formats.
        try? await Task.sleep(for: .milliseconds(24))
        guard !Task.isCancelled, board.changeCount == changed else { return .cancelled }
        guard let items = board.pasteboardItems, items.count == 1, let item = items.first,
              ClipBoard.blocked.isDisjoint(with: item.types),
              (item.string(forType: .init("org.nspasteboard.source")) ?? bundle) == bundle,
              let text = item.string(forType: .string) else { return .unavailable }
        guard matches(), board.changeCount == changed, !Task.isCancelled else { return .cancelled }
        board.clearContents()
        let restored = saved.isEmpty || board.writeObjects(saved)
        monitor?.reset()
        return restored ? .checked(text) : .clipboard
    }
}
