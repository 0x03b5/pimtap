import Foundation

enum Builtin: String, CaseIterable, Sendable {
    case calculator, terminal, clipboard, snippets, capture, recognition, translation, conversation
}

extension Preferences {
    func enabled(_ feature: Builtin) -> Bool {
        if feature == .conversation && languageServices?.chat == nil { return false }
        return disabledFeatures?.contains(feature.rawValue) != true
    }

    mutating func setEnabled(_ enabled: Bool, for feature: Builtin) {
        if enabled && feature == .conversation && languageServices?.chat == nil { return }
        var disabled = disabledFeatures ?? []
        if enabled { disabled.remove(feature.rawValue) }
        else { disabled.insert(feature.rawValue) }
        disabledFeatures = disabled.isEmpty ? nil : disabled
        if feature == .clipboard && !enabled { clips.recording = false }
    }

    var hasClips: Bool { enabled(.clipboard) || enabled(.snippets) }
    var clipTitle: String {
        if enabled(.clipboard) && enabled(.snippets) { return Category.clipboard.displayName }
        return enabled(.snippets) ? L.text("clipController.snippets") : L.text("clipLibrary.clipboard")
    }

    func allows(_ category: Category) -> Bool {
        switch category {
        case .calculator: enabled(.calculator)
        case .clipboard: hasClips
        default: true
        }
    }

    func terminalInput(_ text: String, in scope: Scope) -> String? {
        enabled(.terminal) ? terminal.command(in: text, scope: scope) : nil
    }
}
