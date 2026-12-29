import Foundation

enum MarkdownAlignment: Equatable, Sendable {
    case leading, center, trailing
}

enum MarkdownInline: Equatable, Sendable {
    case text(String)
    case bold([MarkdownInline])
    case italic([MarkdownInline])
    case strikethrough([MarkdownInline])
    case code(String)
    case link([MarkdownInline], URL)
}

struct MarkdownListItem: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case bullet
        case ordered(String)
        case task(Bool)
    }
    let kind: Kind
    let indent: Int
    let content: [MarkdownInline]
}

struct MarkdownTable: Equatable, Sendable {
    let alignments: [MarkdownAlignment]
    let headers: [[MarkdownInline]]
    let rows: [[[MarkdownInline]]]
}

enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, content: [MarkdownInline])
    case paragraph([MarkdownInline])
    case list([MarkdownListItem])
    case codeBlock(language: String?, code: String)
    case blockquote([MarkdownBlock])
    case table(MarkdownTable)
    case thematicBreak
}

enum MarkdownParser {
    private static let maxNesting = 6
    private static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    static func parse(_ source: String) -> [MarkdownBlock] {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return parseBlocks(lines, depth: 0)
    }

    private static func parseBlocks(_ lines: [String], depth: Int) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                i += 1
                continue
            }
            if let fence = parseFenceOpen(line) {
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    if isFenceClose(lines[i], char: fence.char, minCount: fence.count) {
                        i += 1
                        break
                    }
                    codeLines.append(stripIndent(lines[i], maxSpaces: fence.indent))
                    i += 1
                }
                blocks.append(.codeBlock(language: fence.language, code: codeLines.joined(separator: "\n")))
                continue
            }
            if isThematicBreak(line) {
                blocks.append(.thematicBreak)
                i += 1
                continue
            }
            if let heading = parseHeading(line) {
                blocks.append(.heading(level: heading.level, content: parseInlines(heading.text)))
                i += 1
                continue
            }
            if i + 1 < lines.count, let headerCells = parseTableHeader(line),
               let alignments = parseTableDelimiter(lines[i + 1], expectedColumns: headerCells.count) {
                i += 2
                var bodyRows: [[[MarkdownInline]]] = []
                while i < lines.count {
                    let rowLine = lines[i]
                    if rowLine.trimmingCharacters(in: .whitespaces).isEmpty || isBlockStart(rowLine) || !rowLine.contains("|") {
                        break
                    }
                    let rawCells = splitTableRow(rowLine)
                    var normalized = rawCells.prefix(headerCells.count).map { parseInlines($0) }
                    while normalized.count < headerCells.count { normalized.append([]) }
                    bodyRows.append(normalized)
                    i += 1
                }
                let headers = headerCells.map { parseInlines($0) }
                blocks.append(.table(MarkdownTable(alignments: alignments, headers: headers, rows: bodyRows)))
                continue
            }
            if depth < maxNesting, let quoteLine = stripBlockquote(line) {
                var quoteLines = [quoteLine]
                i += 1
                while i < lines.count, let next = stripBlockquote(lines[i]) {
                    quoteLines.append(next)
                    i += 1
                }
                let inner = parseBlocks(quoteLines, depth: depth + 1)
                if !inner.isEmpty { blocks.append(.blockquote(inner)) }
                continue
            }
            if parseListMarker(line) != nil {
                var items: [MarkdownListItem] = []
                var indentLevels: [Int] = []
                while i < lines.count {
                    let current = lines[i]
                    if current.trimmingCharacters(in: .whitespaces).isEmpty {
                        // Allow a single blank line between loose list items.
                        if i + 1 < lines.count, parseListMarker(lines[i + 1]) != nil {
                            i += 1
                            continue
                        }
                        break
                    }
                    guard let marker = parseListMarker(current) else { break }
                    let level = resolveIndentLevel(marker.indent, stack: &indentLevels)
                    var textLines = [marker.rest]
                    i += 1
                    while i < lines.count {
                        let next = lines[i]
                        if next.trimmingCharacters(in: .whitespaces).isEmpty { break }
                        if parseListMarker(next) != nil || isBlockStart(next) { break }
                        let leading = leadingSpaceCount(next)
                        if leading >= 2 {
                            textLines.append(next.trimmingCharacters(in: .whitespaces))
                            i += 1
                        } else {
                            break
                        }
                    }
                    items.append(MarkdownListItem(kind: marker.kind, indent: min(level, 4),
                                                  content: parseInlines(textLines.joined(separator: "\n"))))
                }
                if !items.isEmpty { blocks.append(.list(items)) }
                continue
            }
            var paragraphLines = [line]
            i += 1
            while i < lines.count {
                let next = lines[i]
                if next.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if isBlockStart(next) || parseListMarker(next) != nil { break }
                if i + 1 < lines.count, let headerCells = parseTableHeader(next),
                   parseTableDelimiter(lines[i + 1], expectedColumns: headerCells.count) != nil {
                    break
                }
                paragraphLines.append(next)
                i += 1
            }
            blocks.append(.paragraph(parseInlines(paragraphLines.joined(separator: "\n"))))
        }
        return blocks
    }

    private static func isBlockStart(_ line: String) -> Bool {
        parseFenceOpen(line) != nil || isThematicBreak(line) || parseHeading(line) != nil || stripBlockquote(line) != nil
    }

    private static func leadingSpaceCount(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 4 }
            else { break }
        }
        return count
    }

    private static func stripIndent(_ line: String, maxSpaces: Int) -> String {
        guard maxSpaces > 0 else { return line }
        var remaining = maxSpaces
        var index = line.startIndex
        while index < line.endIndex && remaining > 0 {
            if line[index] == " " {
                remaining -= 1
                index = line.index(after: index)
            } else {
                break
            }
        }
        return String(line[index...])
    }

    private struct FenceOpen {
        let char: Character
        let count: Int
        let indent: Int
        let language: String?
    }

    private static func parseFenceOpen(_ line: String) -> FenceOpen? {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex && line[index] == " " && indent < 3 {
            indent += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex, line[index] == "`" || line[index] == "~" else { return nil }
        let fenceChar = line[index]
        var count = 0
        while index < line.endIndex && line[index] == fenceChar {
            count += 1
            index = line.index(after: index)
        }
        guard count >= 3 else { return nil }
        let info = String(line[index...]).trimmingCharacters(in: .whitespaces)
        if fenceChar == "`" && info.contains("`") { return nil }
        let language = info.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
        return FenceOpen(char: fenceChar, count: count, indent: indent, language: language?.isEmpty == true ? nil : language)
    }

    private static func isFenceClose(_ line: String, char: Character, minCount: Int) -> Bool {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex && line[index] == " " && indent < 3 {
            indent += 1
            index = line.index(after: index)
        }
        var count = 0
        while index < line.endIndex && line[index] == char {
            count += 1
            index = line.index(after: index)
        }
        guard count >= minCount else { return false }
        return line[index...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex && line[index] == " " && indent < 3 {
            indent += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex else { return false }
        let marker = line[index]
        guard marker == "-" || marker == "*" || marker == "_" else { return false }
        var count = 0
        while index < line.endIndex {
            let ch = line[index]
            if ch == marker { count += 1 }
            else if ch != " " && ch != "\t" { return false }
            index = line.index(after: index)
        }
        return count >= 3
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex && line[index] == " " && indent < 3 {
            indent += 1
            index = line.index(after: index)
        }
        var level = 0
        while index < line.endIndex && line[index] == "#" && level < 7 {
            level += 1
            index = line.index(after: index)
        }
        guard (1...6).contains(level) else { return nil }
        if index < line.endIndex && line[index] != " " && line[index] != "\t" { return nil }
        var text = String(line[index...]).trimmingCharacters(in: .whitespaces)
        // Strip optional closing hash sequence preceded by whitespace.
        if text.hasSuffix("#") {
            let withoutTrailingHashes = text.reversed().drop(while: { $0 == "#" })
            if withoutTrailingHashes.isEmpty {
                text = ""
            } else if withoutTrailingHashes.first == " " || withoutTrailingHashes.first == "\t" {
                text = String(withoutTrailingHashes.reversed()).trimmingCharacters(in: .whitespaces)
            }
        }
        return (level, text)
    }

    private static func stripBlockquote(_ line: String) -> String? {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex && line[index] == " " && indent < 3 {
            indent += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex && line[index] == ">" else { return nil }
        index = line.index(after: index)
        if index < line.endIndex && line[index] == " " {
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    private struct ListMarker {
        let indent: Int
        let kind: MarkdownListItem.Kind
        let rest: String
    }

    private static func parseListMarker(_ line: String) -> ListMarker? {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex {
            if line[index] == " " { indent += 1; index = line.index(after: index) }
            else if line[index] == "\t" { indent += 4; index = line.index(after: index) }
            else { break }
        }
        guard index < line.endIndex else { return nil }
        let ch = line[index]
        if ch == "-" || ch == "*" || ch == "+" {
            let afterMarker = line.index(after: index)
            guard afterMarker < line.endIndex && (line[afterMarker] == " " || line[afterMarker] == "\t") else { return nil }
            var rest = String(line[line.index(after: afterMarker)...]).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("[ ] ") || rest == "[ ]" {
                rest = String(rest.dropFirst(min(rest.count, 4))).trimmingCharacters(in: .whitespaces)
                return ListMarker(indent: indent, kind: .task(false), rest: rest)
            }
            if rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") || rest == "[x]" || rest == "[X]" {
                rest = String(rest.dropFirst(min(rest.count, 4))).trimmingCharacters(in: .whitespaces)
                return ListMarker(indent: indent, kind: .task(true), rest: rest)
            }
            return ListMarker(indent: indent, kind: .bullet, rest: rest)
        }
        if ch.isASCII && ch.isNumber {
            var digitEnd = index
            var digits = 0
            while digitEnd < line.endIndex && line[digitEnd].isASCII && line[digitEnd].isNumber && digits < 9 {
                digits += 1
                digitEnd = line.index(after: digitEnd)
            }
            guard digitEnd < line.endIndex && (line[digitEnd] == "." || line[digitEnd] == ")") else { return nil }
            let afterDelim = line.index(after: digitEnd)
            guard afterDelim < line.endIndex && (line[afterDelim] == " " || line[afterDelim] == "\t") else { return nil }
            let number = String(line[index..<digitEnd])
            let rest = String(line[line.index(after: afterDelim)...]).trimmingCharacters(in: .whitespaces)
            return ListMarker(indent: indent, kind: .ordered(number), rest: rest)
        }
        return nil
    }

    private static func resolveIndentLevel(_ indent: Int, stack: inout [Int]) -> Int {
        while let last = stack.last, indent < last {
            stack.removeLast()
        }
        if let last = stack.last {
            if indent > last {
                stack.append(indent)
            }
        } else {
            stack.append(indent)
        }
        return stack.count - 1
    }

    private static func parseTableHeader(_ line: String) -> [String]? {
        guard line.contains("|") else { return nil }
        let cells = splitTableRow(line)
        return cells.isEmpty ? nil : cells
    }

    private static func parseTableDelimiter(_ line: String, expectedColumns: Int) -> [MarkdownAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.contains("-") else { return nil }
        // Require either a pipe or at least 2 columns so plain `---` under text isn't misread as a table.
        guard trimmed.contains("|") || expectedColumns > 1 else { return nil }
        let rawCells = splitTableRow(trimmed)
        guard rawCells.count == expectedColumns else { return nil }
        var alignments: [MarkdownAlignment] = []
        for cell in rawCells {
            let token = cell.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { return nil }
            let left = token.hasPrefix(":")
            let right = token.hasSuffix(":")
            let core = token.dropFirst(left ? 1 : 0).dropLast(right ? 1 : 0)
            guard !core.isEmpty && core.allSatisfy({ $0 == "-" }) else { return nil }
            if left && right { alignments.append(.center) }
            else if right { alignments.append(.trailing) }
            else { alignments.append(.leading) }
        }
        return alignments
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !hasUnescapedTrailingPipeEscape(trimmed) {
            trimmed.removeLast()
        }
        var cells: [String] = []
        var current = ""
        var inCode = false
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let ch = trimmed[index]
            if ch == "\\" && !inCode {
                let next = trimmed.index(after: index)
                if next < trimmed.endIndex && trimmed[next] == "|" {
                    current.append("|")
                    index = trimmed.index(after: next)
                    continue
                }
            }
            if ch == "`" {
                inCode.toggle()
                current.append(ch)
            } else if ch == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            index = trimmed.index(after: index)
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func hasUnescapedTrailingPipeEscape(_ text: String) -> Bool {
        guard text.hasSuffix("|") else { return false }
        var backslashes = 0
        var idx = text.index(before: text.endIndex)
        while idx > text.startIndex {
            idx = text.index(before: idx)
            if text[idx] == "\\" { backslashes += 1 } else { break }
        }
        return backslashes % 2 == 1
    }

    // MARK: - Inline Parsing

    static func parseInlines(_ source: String) -> [MarkdownInline] {
        parseInlines(Array(source), depth: 0)
    }

    private static func parseInlines(_ chars: [Character], depth: Int) -> [MarkdownInline] {
        guard depth < maxNesting else { return chars.isEmpty ? [] : [.text(String(chars))] }
        var result: [MarkdownInline] = []
        var buffer = ""
        var i = 0

        func flushText() {
            guard !buffer.isEmpty else { return }
            if case .text(let prev) = result.last {
                result[result.count - 1] = .text(prev + buffer)
            } else {
                result.append(.text(buffer))
            }
            buffer = ""
        }

        func appendNodes(_ nodes: [MarkdownInline]) {
            for node in nodes {
                if case .text(let value) = node, case .text(let prev) = result.last {
                    result[result.count - 1] = .text(prev + value)
                } else {
                    result.append(node)
                }
            }
        }

        while i < chars.count {
            let ch = chars[i]

            // Backslash escape for ASCII punctuation.
            if ch == "\\", i + 1 < chars.count, isEscapable(chars[i + 1]) {
                buffer.append(chars[i + 1])
                i += 2
                continue
            }

            // Inline code span.
            if ch == "`" {
                var ticks = 0
                while i + ticks < chars.count && chars[i + ticks] == "`" { ticks += 1 }
                if let closeStart = findClosingTicks(chars, from: i + ticks, count: ticks) {
                    flushText()
                    var raw = String(chars[(i + ticks)..<closeStart])
                    if raw.count >= 2 && raw.first == " " && raw.last == " " && !raw.allSatisfy({ $0 == " " }) {
                        raw.removeFirst()
                        raw.removeLast()
                    }
                    result.append(.code(raw))
                    i = closeStart + ticks
                    continue
                }
                buffer.append(contentsOf: repeatElement("`", count: ticks))
                i += ticks
                continue
            }

            // Image syntax ![alt](url) -> render alt text safely without remote fetching.
            if ch == "!", i + 1 < chars.count, chars[i + 1] == "[",
               let parsed = parseLink(chars, from: i + 1) {
                flushText()
                let alt = parseInlines(parsed.label, depth: depth + 1)
                appendNodes(alt)
                i = parsed.endIndex
                continue
            }

            // Link syntax [label](url).
            if ch == "[", let parsed = parseLink(chars, from: i) {
                flushText()
                let label = parseInlines(parsed.label, depth: depth + 1)
                if let url = safeURL(parsed.destination) {
                    result.append(.link(label.isEmpty ? [.text(url.absoluteString)] : label, url))
                } else {
                    appendNodes(label)
                }
                i = parsed.endIndex
                continue
            }

            // Autolink <https://...> / <mailto:...>.
            if ch == "<", let auto = parseAngleAutolink(chars, from: i) {
                flushText()
                result.append(.link([.text(auto.display)], auto.url))
                i = auto.endIndex
                continue
            }

            // Bare http:// or https:// autolink.
            if ch == "h", (i == 0 || !isASCIIAlphaNum(chars[i - 1])),
               let bare = parseBareURL(chars, from: i) {
                flushText()
                result.append(.link([.text(bare.display)], bare.url))
                i = bare.endIndex
                continue
            }

            // Strikethrough ~~...~~.
            if ch == "~", i + 1 < chars.count, chars[i + 1] == "~",
               i + 2 < chars.count, !chars[i + 2].isWhitespace,
               let close = findClosingDelimiter(chars, from: i + 2, delimiter: "~", count: 2, wordBoundary: false) {
                flushText()
                let inner = parseInlines(Array(chars[(i + 2)..<close]), depth: depth + 1)
                result.append(.strikethrough(inner))
                i = close + 2
                continue
            }

            // Emphasis: ***, **, *, ___, __, _.
            if ch == "*" || ch == "_" {
                let wordBoundary = (ch == "_")
                let prev: Character? = i > 0 ? chars[i - 1] : nil
                if wordBoundary, let prev, isASCIIAlphaNum(prev) {
                    while i < chars.count && chars[i] == "_" {
                        buffer.append("_")
                        i += 1
                    }
                    continue
                }
                if i + 2 < chars.count, chars[i + 1] == ch, chars[i + 2] == ch,
                   i + 3 < chars.count, !chars[i + 3].isWhitespace,
                   let close = findClosingDelimiter(chars, from: i + 3, delimiter: ch, count: 3, wordBoundary: wordBoundary) {
                    flushText()
                    let inner = parseInlines(Array(chars[(i + 3)..<close]), depth: depth + 1)
                    result.append(.bold([.italic(inner)]))
                    i = close + 3
                    continue
                }
                if i + 1 < chars.count, chars[i + 1] == ch,
                   i + 2 < chars.count, !chars[i + 2].isWhitespace,
                   let close = findClosingDelimiter(chars, from: i + 2, delimiter: ch, count: 2, wordBoundary: wordBoundary) {
                    flushText()
                    let inner = parseInlines(Array(chars[(i + 2)..<close]), depth: depth + 1)
                    result.append(.bold(inner))
                    i = close + 2
                    continue
                }
                if i + 1 < chars.count, !chars[i + 1].isWhitespace,
                   let close = findClosingDelimiter(chars, from: i + 1, delimiter: ch, count: 1, wordBoundary: wordBoundary) {
                    flushText()
                    let inner = parseInlines(Array(chars[(i + 1)..<close]), depth: depth + 1)
                    result.append(.italic(inner))
                    i = close + 1
                    continue
                }
            }

            buffer.append(ch)
            i += 1
        }

        flushText()
        return result
    }

    private static func isEscapable(_ ch: Character) -> Bool {
        #"\"`*_[]()#+-.!~|<>"#.contains(ch)
    }

    private static func isASCIIAlphaNum(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber)
    }

    private static func findClosingTicks(_ chars: [Character], from start: Int, count: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "`" {
                var run = 0
                while i + run < chars.count && chars[i + run] == "`" { run += 1 }
                if run == count { return i }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findClosingDelimiter(_ chars: [Character], from start: Int, delimiter: Character,
                                             count: Int, wordBoundary: Bool) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                i += 2
                continue
            }
            if chars[i] == "`" {
                var ticks = 0
                while i + ticks < chars.count && chars[i + ticks] == "`" { ticks += 1 }
                if let close = findClosingTicks(chars, from: i + ticks, count: ticks) {
                    i = close + ticks
                    continue
                }
                i += ticks
                continue
            }
            if chars[i] == delimiter {
                var run = 0
                while i + run < chars.count && chars[i + run] == delimiter { run += 1 }
                let canCloseCount = (run == count) || (count == 2 && run == 3) || (count == 1 && run == 3)
                if canCloseCount, i > start, !chars[i - 1].isWhitespace {
                    let closeStart = run > count ? i + (run - count) : i
                    let afterIdx = closeStart + count
                    let next: Character? = afterIdx < chars.count ? chars[afterIdx] : nil
                    if !wordBoundary || next == nil || !isASCIIAlphaNum(next!) {
                        return closeStart
                    }
                }
                i += run
                continue
            }
            i += 1
        }
        return nil
    }

    private struct ParsedLink {
        let label: [Character]
        let destination: String
        let endIndex: Int
    }

    private static func parseLink(_ chars: [Character], from start: Int) -> ParsedLink? {
        guard start < chars.count && chars[start] == "[" else { return nil }
        var i = start + 1
        var bracketDepth = 1
        while i < chars.count && bracketDepth > 0 {
            if chars[i] == "\\", i + 1 < chars.count { i += 2; continue }
            if chars[i] == "`" {
                var ticks = 0
                while i + ticks < chars.count && chars[i + ticks] == "`" { ticks += 1 }
                if let close = findClosingTicks(chars, from: i + ticks, count: ticks) {
                    i = close + ticks
                    continue
                }
                i += ticks
                continue
            }
            if chars[i] == "[" { bracketDepth += 1 }
            else if chars[i] == "]" { bracketDepth -= 1; if bracketDepth == 0 { break } }
            i += 1
        }
        guard bracketDepth == 0, i + 1 < chars.count, chars[i + 1] == "(" else { return nil }
        let label = Array(chars[(start + 1)..<i])
        var j = i + 2
        var parenDepth = 1
        while j < chars.count && parenDepth > 0 {
            if chars[j] == "\\", j + 1 < chars.count { j += 2; continue }
            if chars[j] == "(" { parenDepth += 1 }
            else if chars[j] == ")" { parenDepth -= 1; if parenDepth == 0 { break } }
            j += 1
        }
        guard parenDepth == 0 else { return nil }
        let rawDest = String(chars[(i + 2)..<j]).trimmingCharacters(in: .whitespacesAndNewlines)
        let dest = extractLinkDestination(rawDest)
        return ParsedLink(label: label, destination: dest, endIndex: j + 1)
    }

    private static func extractLinkDestination(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if raw.hasPrefix("<"), let close = raw.firstIndex(of: ">") {
            return String(raw[raw.index(after: raw.startIndex)..<close])
        }
        return String(raw.prefix { !$0.isWhitespace })
    }

    private static func parseAngleAutolink(_ chars: [Character], from start: Int) -> (display: String, url: URL, endIndex: Int)? {
        guard start < chars.count && chars[start] == "<" else { return nil }
        var i = start + 1
        while i < chars.count && chars[i] != ">" && !chars[i].isWhitespace && chars[i] != "<" {
            i += 1
        }
        guard i < chars.count && chars[i] == ">" else { return nil }
        let candidate = String(chars[(start + 1)..<i])
        guard let url = safeURL(candidate) else { return nil }
        return (candidate, url, i + 1)
    }

    private static func parseBareURL(_ chars: [Character], from start: Int) -> (display: String, url: URL, endIndex: Int)? {
        let prefix = String(chars[start..<min(chars.count, start + 8)])
        guard prefix.hasPrefix("https://") || prefix.hasPrefix("http://") else { return nil }
        var i = start
        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace || ch == "<" || ch == ">" || ch == "\"" || ch == "`" { break }
            if isCJKOrFullwidth(ch) { break }
            i += 1
        }
        var end = i
        while end > start {
            let last = chars[end - 1]
            if ".,;:!?".contains(last) {
                end -= 1
            } else if last == ")" {
                let slice = chars[start..<end]
                let opens = slice.count(where: { $0 == "(" })
                let closes = slice.count(where: { $0 == ")" })
                if closes > opens { end -= 1 } else { break }
            } else if last == "]" {
                let slice = chars[start..<end]
                let opens = slice.count(where: { $0 == "[" })
                let closes = slice.count(where: { $0 == "]" })
                if closes > opens { end -= 1 } else { break }
            } else {
                break
            }
        }
        let text = String(chars[start..<end])
        guard text.count > 8, let url = safeURL(text) else { return nil }
        return (text, url, end)
    }

    private static func isCJKOrFullwidth(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x3000...0x303F).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    static func safeURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              allowedSchemes.contains(scheme) else { return nil }
        if scheme == "mailto" {
            return !url.absoluteString.dropFirst(7).isEmpty ? url : nil
        }
        guard let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}
