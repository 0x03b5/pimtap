import AppKit

enum SelectionPermission {
    // The settings URL and AX APIs are stable. The visible name changed in macOS 27.
    static var name: String {
        if #available(macOS 27, *) { return L.text("permission.protectionOverride") }
        return L.text("permission.accessibility")
    }

    @MainActor static func open() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
