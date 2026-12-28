import Foundation

enum LanguageCommand: String, CaseIterable, Sendable {
    case translate, selection, jtfy, scan, chat

    var title: String { L.text("language.\(rawValue)") }
    var detail: String { L.text("language.\(rawValue)Hint") }
    var actionTitle: String { self == .translate ? L.text("language.typeText") : title }
    var keyword: String { self == .chat ? "chat" : terms[0] }
    var symbol: String {
        switch self {
        case .chat: "bubble.left.and.bubble.right"
        case .scan: "text.viewfinder"
        default: "character.bubble"
        }
    }
    var terms: [String] {
        switch self {
        case .translate: ["translate", "fy", "翻译", "fanyi", "输入翻译", "translation"]
        case .selection: ["seltr", "选字翻译", "划词翻译", "xuanzifanyi", "translate selection"]
        case .jtfy: ["jtfy", "截图翻译", "jietufanyi", "translate screenshot"]
        case .scan: ["ocr", "jtocr", "识字", "文字识别", "shizi", "截图识字", "截图识别", "jietushizi", "screen ocr"]
        case .chat: ["ask", "ai", "chat", "ai 对话", "ai对话", "对话", "duihua", "ai chat", "连续对话"]
        }
    }
    func shortcut(in prefs: Preferences) -> Shortcut? {
        prefs.languageKeys?[rawValue] ?? (self == .scan ? prefs.languageKeys?["ocr"] : nil)
    }
    func allowed(_ prefs: Preferences) -> Bool {
        switch self {
        case .translate, .selection: prefs.enabled(.translation)
        case .scan: prefs.enabled(.recognition) && prefs.enabled(.capture)
        case .jtfy: prefs.enabled(.recognition) && prefs.enabled(.capture) && prefs.enabled(.translation)
        case .chat: prefs.enabled(.conversation)
        }
    }
}

extension PreferenceStore {
    func utilityCommands(_ q: Query) -> [PowerCommand] {
        let normal = PowerCommand.matches(q, captureEnabled: value.enabled(.capture))
        guard normal.isEmpty, q.scope == .root || q.scope == .category(.all), q.raw.utf8.count <= 128,
              value.claimedAliases[q.normalized] == nil,
              let command = LanguageCommand.allCases.first(where: { $0.terms.contains(q.normalized) }),
              command.allowed(value), plugins.match(q) == nil
        else { return normal }
        return [.language(command)]
    }
}
