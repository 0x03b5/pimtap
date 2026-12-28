import Foundation

enum WakeDuration: Int, CaseIterable, Sendable {
    case one = 1, two = 2, four = 4, eight = 8, twelve = 12, day = 24, unlimited = 0
    var seconds: Int { rawValue * 3600 }
    var label: String {
        guard self != .unlimited else { return "∞" }
        return L.text("power.hours", rawValue.formatted(.number.locale(L.locale)))
    }
    func endLabel(after remaining: TimeInterval? = nil) -> String {
        guard self != .unlimited else { return L.text("power.unlimited") }
        let end = Date().addingTimeInterval(remaining ?? Double(seconds))
        let format = DateFormatter()
        format.locale = L.locale
        format.dateStyle = Calendar.current.isDateInToday(end) ? .none : .short
        format.timeStyle = .short
        return L.text("power.until", format.string(from: end))
    }
}

enum PowerCommand: Hashable, Sendable {
    case language(LanguageCommand)
    case capture, wake(WakeDuration?, lid: Bool), stop, display, keyboard, invalid

    static func matches(_ query: Query, captureEnabled: Bool = true) -> [Self] {
        guard query.scope == .root || query.scope == .category(.all) else { return [] }
        // Reject control characters before normalization can turn them into spaces.
        guard query.raw.utf8.count <= 128, query.raw.rangeOfCharacter(from: .controlCharacters) == nil else { return [] }
        let commands = parse(query.normalized)
        return captureEnabled ? commands : commands.filter { $0 != .capture }
    }

    private static func parse(_ input: String) -> [Self] {
        switch input {
        case "shot", "screenshot", "截图", "jietu", "截屏", "jieping": return [.capture]
        case "clean", "清洁", "qingjie": return [.display, .keyboard]
        case "screen", "screen cleaning", "clean screen", "息屏", "屏幕清洁", "清洁屏幕", "pingmuqingjie", "xiping": return [.display]
        case "kb", "keyboard cleaning", "clean keyboard", "键盘清洁", "清洁键盘", "jianpanqingjie": return [.keyboard]
        case "wake off", "停止唤醒", "停止保持唤醒": return [.stop]
        default: break
        }
        let parts = input.split(separator: " ", maxSplits: 1)
        guard let verb = parts.first else { return [] }
        let lid = ["lid", "合盖", "hegai"].contains(verb)
        guard lid || ["wake", "保持唤醒", "不休眠", "buxiumian"].contains(verb) else { return [] }
        guard parts.count == 2 else { return [.wake(nil, lid: lid)] }
        if ["∞", "inf"].contains(parts[1]) { return [.wake(.unlimited, lid: lid)] }
        guard let match = parts[1].wholeMatch(of: /([1-9][0-9]?)(?: ?(?:h|小时))?/),
              let n = Int(match.1), let duration = WakeDuration(rawValue: n) else { return [.invalid] }
        return [.wake(duration, lid: lid)]
    }

    var id: String {
        switch self {
        case let .wake(duration, lid): (lid ? "lid/" : "wake/") + (duration.map { String($0.rawValue) } ?? "picker")
        case .language(let command): "language/" + command.rawValue
        case .capture: "shot"
        case .display: "screen"
        case .keyboard: "kb"
        case .stop: "wake/off"
        case .invalid: "invalid"
        }
    }
    var symbol: String {
        switch self {
        case .language(let command): command.symbol
        case .capture: "camera.viewfinder"
        case .display: "display"
        case .keyboard: "keyboard"
        case .stop: "stop.circle"
        default: "cup.and.saucer"
        }
    }
    var title: String {
        switch self {
        case let .wake(duration, lid):
            if let duration { return L.text(lid ? "power.lidDuration" : "power.wakeDuration", duration.label) }
            return L.text(lid ? "power.lid" : "power.wake")
        case .language(let command): return command.title
        case .capture: return L.text("capture.title")
        case .display: return L.text("power.screen")
        case .keyboard: return L.text("power.keyboard")
        case .stop: return L.text("power.stop")
        case .invalid: return L.text("power.invalid")
        }
    }
    var detail: String {
        switch self {
        case .wake(_, true): L.text("power.lidHint")
        case .wake: L.text("power.wakeHint")
        case .language(let command): command.detail
        case .capture: L.text("capture.hint")
        case .display: L.text("power.screenHint")
        case .keyboard: L.text("power.keyboardHint")
        case .stop: L.text("power.stopHint")
        case .invalid: L.text("power.options")
        }
    }
    var action: Action? {
        switch self {
        case .language: .open
        case .capture: .capture
        case .invalid: nil
        case .wake: .setWake
        case .stop: .endWake
        case .keyboard: .cleanKeys
        case .display: .sleepDisplay
        }
    }
}
