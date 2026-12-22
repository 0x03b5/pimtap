import Foundation

/// Local four-function arithmetic. The input never reaches a script engine,
/// a search provider, a format string, or a floating-point conversion.
struct Calculation: Hashable, Sendable {
    enum Problem: String, Error {
        case syntax = "请检查算式与括号"
        case incomplete = "等待补全算式"
        case zero = "除数不能为零"
        case size = "算式过长或括号嵌套过深"
        case range = "数值超出范围或精度不足"

        var displayName: String {
            switch self {
            case .syntax: L.text("calculation.checkTheExpressionAndParentheses")
            case .incomplete: L.text("calculation.completeTheExpression")
            case .zero: L.text("calculation.canTDivideByZero")
            case .size: L.text("calculation.expressionTooLongOrDeeply")
            case .range: L.text("calculation.valueOutOfRangeOr")
            }
        }
    }
    let value: String
    let approximate: Bool

    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let limit = Decimal(1_000_000_000_000_000_000 as Int)

    private static func normalized(_ input: String) -> String {
        input.folding(options: .widthInsensitive, locale: locale)
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .trimmingCharacters(in: .whitespaces)
    }

    // Direct mode is intentionally conservative. Bare numbers, ordinary dates,
    // phone numbers, paths, version strings and unary signs stay searchable.
    static func directResult(_ input: String) -> Self? {
        guard input.utf8.count <= 640 else { return nil }
        let text = normalized(input)
        guard text.utf8.count <= 160, !text.hasPrefix("/"),
              text.utf8.allSatisfy({ "0123456789+-*/.() \t".utf8.contains($0) }),
              text.range(of: #"[0-9)]\s*[+*/-]"#, options: .regularExpression) != nil else { return nil }
        // Keep dates (including partial ones), serials and phone numbers in
        // search. Spaces or explicit math symbols disambiguate subtraction.
        let identifier = #"^\+?(?:\d{2,}(-\d+)+|\d{1,2}[-/]\d{1,2}[-/]\d{1,4}|(?:19|20|21)\d{2}/\d{1,2}(/\d{1,2})?|\d{2}/\d{2})$"#
        guard input.contains("÷") || input.contains("−") || text.range(of: identifier, options: .regularExpression) == nil else { return nil }
        return try? evaluate(text)
    }

    static func evaluate(_ input: String) throws -> Self {
        guard input.utf8.count <= 640 else { throw Problem.size }
        let bytes = Array(normalized(input).utf8)
        guard bytes.count <= 160 else { throw Problem.size }
        var parser = Parser(bytes: bytes)
        var number = try parser.sum(0)
        guard parser.peek() == nil else { throw Problem.syntax }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &number, 12, .plain)
        guard (rounded != 0 || number == 0), abs(rounded) < limit else { throw Problem.range }
        return Self(value: rounded == 0 ? "0" : NSDecimalString(&rounded, locale), approximate: number != rounded)
    }

    private struct Parser {
        let bytes: [UInt8]
        var position = 0
        var current: UInt8? { position < bytes.count ? bytes[position] : nil }
        var atDigit: Bool { current.map { (48...57).contains($0) } == true }

        mutating func peek() -> UInt8? {
            while current == 32 || current == 9 { position += 1 }
            return current
        }

        mutating func sum(_ depth: Int) throws -> Decimal {
            var left = try product(depth)
            while let op = peek(), op == 43 || op == 45 {
                position += 1
                left = try combine(left, op, product(depth))
            }
            return left
        }

        mutating func product(_ depth: Int) throws -> Decimal {
            var left = try atom(depth)
            while let op = peek(), op == 42 || op == 47 {
                position += 1
                left = try combine(left, op, atom(depth))
            }
            return left
        }

        mutating func atom(_ depth: Int) throws -> Decimal {
            guard depth <= 16 else { throw Problem.size }
            let sign = peek()
            if sign == 43 || sign == 45 { position += 1 }
            guard let next = peek() else { throw Problem.incomplete }
            let value: Decimal
            if next == 40 {
                position += 1
                value = try sum(depth + 1)
                guard peek() == 41 else { throw current == nil ? Problem.incomplete : Problem.syntax }
                position += 1
            } else {
                let start = position
                while atDigit { position += 1 }
                if current == 46 {
                    position += 1
                    guard atDigit else { throw current == nil ? Problem.incomplete : Problem.syntax }
                    let fraction = position
                    while atDigit { position += 1 }
                    guard position - fraction <= 12 else { throw Problem.range }
                }
                guard start < position else { throw Problem.syntax }
                guard position - start <= 31,
                      let number = Decimal(string: String(decoding: bytes[start..<position], as: UTF8.self), locale: locale),
                      number < limit else { throw Problem.range }
                value = number
            }
            return sign == 45 ? -value : value
        }

        func combine(_ lhs: Decimal, _ op: UInt8, _ rhs: Decimal) throws -> Decimal {
            var left = lhs, right = rhs, result = Decimal()
            let error: Decimal.CalculationError
            switch op {
            case 43: error = NSDecimalAdd(&result, &left, &right, .plain)
            case 45: error = NSDecimalSubtract(&result, &left, &right, .plain)
            case 42: error = NSDecimalMultiply(&result, &left, &right, .plain)
            default:
                guard right != 0 else { throw Problem.zero }
                error = NSDecimalDivide(&result, &left, &right, .plain)
            }
            guard error == .noError || error == .lossOfPrecision, !result.isNaN, abs(result) < limit else { throw Problem.range }
            return result
        }
    }
}
