import Foundation

enum Text {
    static let locale = Locale(identifier: "en_US_POSIX")

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: locale)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // Keep both HTTPServer → HTTP Server and PimTap → Pim Tap useful without
    // turning every lowercase project name into individual characters.
    static func codeWords(_ value: String) -> [String] {
        let chars = Array(value.prefix(384))
        var words = [String]()
        var current = ""
        for i in chars.indices {
            let char = chars[i]
            let separator = !char.isLetter && !char.isNumber
            let capital = char.isUppercase && !current.isEmpty &&
                (chars[i - 1].isLowercase || chars[i - 1].isNumber || (i + 1 < chars.count && chars[i + 1].isLowercase))
            if (separator || capital) && !current.isEmpty {
                words.append(normalized(current))
                current = ""
            }
            if !separator { current.append(char) }
        }
        if !current.isEmpty { words.append(normalized(current)) }
        return words
    }

    static func readings(_ value: String) -> [String] {
        readings(value, fuzzyPinyin: false).standard
    }

    static func readings(_ value: String, fuzzyPinyin: Bool) -> (standard: [String], variants: [String]) {
        let hasHan = value.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) || $0.value >= 0x20000 }
        var pronunciation = value
        if hasHan {
            for (word, reading) in [("音乐", "yīn yuè"), ("银行", "yín háng"), ("重庆", "chóng qìng"), ("长安", "cháng ān"), ("行程", "xíng chéng")] {
                pronunciation = pronunciation.replacingOccurrences(of: word, with: " \(reading) ")
            }
        }
        let romanized = hasHan ? (pronunciation.applyingTransform(.mandarinToLatin, reverse: false) ?? pronunciation) : value
        let words = normalized(romanized).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard hasHan || words.count > 1 else { return ([], []) }
        let standard = [words.joined(), String(words.compactMap(\.first))]
        guard fuzzyPinyin && hasHan else { return (standard, []) }

        // App names are normalized before transliteration. Only the generated pinyin has tone marks,
        // even when the same syllable also occurs in the literal Latin part of the name.
        let toned = romanized.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard toned.count == words.count else { return (standard, []) }
        var variants = [String]()
        for (i, syllable) in words.dropLast().enumerated() {
            guard syllable.hasSuffix("ng"), toned[i] != syllable else { continue }
            var variant = words
            variant[i] = syllable.dropLast()
            variants.append(variant.joined())
        }
        return (standard, variants)
    }
}

struct SearchIndex: Sendable {
    static let extraRank = 5
    static let fuzzyPinyinRank = 6

    let primary: String
    let names: [String]
    let readings: [String]
    private let fuzzyReadings: [String]
    let words: [String]
    let extra: String

    init(names: [String], extra: [String], splitWords: Bool = false, fuzzyPinyin: Bool = false) {
        let normalized = names.map { Text.normalized(String($0.prefix(384))) }
        primary = normalized.first ?? ""
        let values = Set(normalized.filter { !$0.isEmpty })
        self.names = Array(values)
        let parts = splitWords ? Set(names).map(Text.codeWords).filter { $0.count > 1 } : []
        let pronunciations = values.map { Text.readings($0, fuzzyPinyin: fuzzyPinyin) }
        self.readings = pronunciations.flatMap(\.standard) + parts.map { String($0.compactMap(\.first)) }
        self.fuzzyReadings = pronunciations.flatMap(\.variants)
        self.words = values.flatMap { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).dropFirst().map(String.init) } + parts.flatMap { $0.dropFirst() }
        self.extra = Text.normalized(extra.joined(separator: " "))
    }

    func rank(_ query: Query, allowExtra: Bool = true) -> Int? {
        match(query, allowExtra: allowExtra)?.rank
    }

    // A fuzzy term can set the weakest rank even when another term needs metadata.
    func match(_ query: Query, allowExtra: Bool) -> (rank: Int, usesExtra: Bool)? {
        if names.contains(query.phrase) { return (1, false) }
        var worst = 2
        var usesExtra = false
        for word in query.words {
            if names.contains(where: { $0.hasPrefix(word) }) || readings.contains(where: { $0.hasPrefix(word) }) { continue }
            if words.contains(where: { $0.hasPrefix(word) }) {
                worst = max(3, worst)
            } else if names.contains(where: { $0.contains(word) }) || readings.contains(where: { $0.contains(word) }) {
                worst = max(4, worst)
            } else if allowExtra && extra.contains(word) {
                usesExtra = true
                worst = max(Self.extraRank, worst)
            } else if word.utf8.count >= 4 && fuzzyReadings.contains(where: { $0.contains(word) }) {
                worst = Self.fuzzyPinyinRank
            } else {
                return nil
            }
        }
        return (worst, usesExtra)
    }
}

struct Query: Sendable {
    static let extensions: Set<String> = [
        "pdf", "md", "txt", "rtf", "csv", "tsv", "xlsx", "xls", "doc", "docx", "ppt", "pptx", "pages", "key", "numbers",
        "png", "gif", "jpeg", "jpg", "heic", "webp", "svg", "ai", "psd", "tiff", "mov", "mkv", "mp4", "m4a", "mp3", "wav",
        "zip", "7z", "rar", "dmg", "json", "html", "xml", "yaml", "swift", "js", "ts", "py", "css", "log", "epub", "sketch",
    ]
    let raw: String
    let normalized: String
    let folderOnly: Bool
    let fullText: Bool
    let suffix: String?
    let words: [String]
    let phrase: String
    let scope: Scope
    let mode: Mode

    init(_ raw: String, scope: Scope = .root, mode: Mode = .mixed, pathComponent: Bool = false) {
        self.raw = raw
        self.scope = scope
        self.mode = mode
        normalized = Text.normalized(raw)
        let files = !pathComponent && scope.category?.searchesFiles == true
        let comma = files && normalized.hasPrefix(",")
        let quote = files && normalized.hasPrefix("'") && !scope.isSingleLevel
        folderOnly = comma || scope.category == .folders
        fullText = !folderOnly && (quote || scope.category == .contents)
        var pieces = normalized.dropFirst(comma || quote ? 1 : 0).split(separator: " ").map(String.init)
        if files && !folderOnly && !fullText, let token = pieces.first, Self.extensions.contains(token) {
            suffix = pieces.removeFirst()
        } else {
            suffix = nil
        }
        words = pieces
        phrase = pieces.joined(separator: " ")
    }

    var isPath: Bool {
        guard scope.category?.searchesFiles == true else { return false }
        return raw.hasPrefix("/") || raw == "~" || raw.hasPrefix("~/")
    }

    var wantsFiles: Bool {
        scope.category?.searchesFiles == true && (!normalized.isEmpty || scope.folder != nil || scope.category != .all)
    }

    var clipFeature: Builtin? {
        switch normalized {
        case "clip", "clipboard", "剪贴板", "剪切板": .clipboard
        case "snippet", "snippets", "片段": .snippets
        default: nil
        }
    }

    var entry: Category? {
        guard scope == .root || scope == .category(.all) else { return nil }
        if normalized == "kill" || normalized.hasPrefix("kill ") || normalized == "退出应用" || normalized == "关闭应用" { return .quitApps }
        if clipFeature != nil { return .clipboard }
        switch normalized {
        case "sq", "bmk": return .bookmarks
        case "tabs": return .tabs
        case "calc", "计算", "jisuan": return .calculator
        case "prj", "proj", "项目", "最近项目", "xm": return .recentProjects
        default: return nil
        }
    }

    var quitFilter: String {
        guard words.count > 1, entry == .quitApps else { return "" }
        return raw.split(maxSplits: 1, whereSeparator: \.isWhitespace).last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func match(_ item: Item, aliases: [String: String] = [:], bodyHit: Bool = false) -> Hit? {
        if folderOnly && item.kind != .folder { return nil }
        if !fullText && !normalized.isEmpty, let id = aliases[normalized], id == item.id { return Hit(item, rank: 0) }
        if let suffix, item.kind != .file || item.object.local?.url.pathExtension.lowercased() != suffix { return nil }
        if fullText { return bodyHit && item.kind == .file ? Hit(item, rank: 2) : nil }
        guard let match = item.index.match(self, allowExtra: !scope.isSingleLevel) else { return nil }
        return Hit(item, rank: match.rank, usesExtra: match.usesExtra)
    }

    var groupsBySource: Bool {
        guard mode == .mixed else { return false }
        if case .browser = scope { return true }
        return scope.category == .all && !isPath && !folderOnly && !fullText && suffix == nil
    }

    func ordered(_ results: [Hit], counts: [String: Int] = [:]) -> [Hit] {
        let grouped = groupsBySource
        let preferAppNames = mode == .mixed && scope.category == .all
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }.sorted { lhs, rhs in
            if !scope.isSingleLevel {
                if (lhs.rank == 0) != (rhs.rank == 0) { return lhs.rank == 0 }
                if (lhs.item.kind == .entry) != (rhs.item.kind == .entry) { return lhs.item.kind == .entry }
                if preferAppNames {
                    let left = lhs.item.kind == .app && !lhs.usesExtra
                    let right = rhs.item.kind == .app && !rhs.usesExtra
                    if left != right { return left }
                }
                if (lhs.rank == SearchIndex.fuzzyPinyinRank) != (rhs.rank == SearchIndex.fuzzyPinyinRank) {
                    return lhs.rank != SearchIndex.fuzzyPinyinRank
                }
                // Explicit priority modes keep match quality first. All modes share the same totals.
                if mode != .mixed && lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                if !counts.isEmpty {
                    let left = counts[lhs.id, default: 0], right = counts[rhs.id, default: 0]
                    if left != right { return left > right }
                }
                if !grouped && lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            }
            if lhs.item.kind != rhs.item.kind { return mode.priority(lhs.item.kind) < mode.priority(rhs.item.kind) }
            if grouped && lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            let order = lhs.item.title.localizedStandardCompare(rhs.item.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }
}
