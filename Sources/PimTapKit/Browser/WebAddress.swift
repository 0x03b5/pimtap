import Foundation

struct WebAddress: Sendable, Hashable {
    let original: String
    let url: URL
    let host: String
    let comparison: String
    let needsConfirmation: Bool

    static func looksLikeAddress(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.contains("://") { return true }
        return ["javascript:", "data:", "file:", "mailto:", "ftp:"].contains { lower.hasPrefix($0) }
    }

    init?(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 16384,
              value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !value.contains("\\"), !value.contains("\u{202e}"), value.removingPercentEncoding != nil,
              let start = value.range(of: "://"),
              let url = URL(string: value), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let rest = value[start.upperBound...]
        let authority = rest.prefix(while: { !"/?#".contains($0) })
        guard !authority.contains("@"), !authority.contains("%"), !authority.hasSuffix(":"),
              !host.hasPrefix("."), !host.contains(".."), host.utf8.count <= 255 else { return nil }
        var rawHost = String(authority)
        if let port = url.port {
            guard (1...65535).contains(port), let colon = rawHost.lastIndex(of: ":") else { return nil }
            rawHost = String(rawHost[..<colon])
        } else if rawHost.contains(":"), !rawHost.hasSuffix("]") { return nil }
        let canonicalHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if !host.contains(":") {
            guard host.split(separator: ".").allSatisfy({ label in
                label.count <= 63 && label.first != "-" && label.last != "-" && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            }) else { return nil }
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            if let end = parts.last(where: { !$0.isEmpty }), end.allSatisfy(\.isNumber) || end.hasPrefix("0x") {
                guard parts.count == 4, parts.allSatisfy({ part in
                    guard let number = UInt8(part) else { return false }
                    return String(number) == part
                }) else { return nil }
            }
        }
        let defaultPort = scheme == "https" ? 443 : 80
        let portPart = url.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? ""
        self.original = value
        self.url = url
        self.host = canonicalHost
        self.comparison = "\(scheme)://\(canonicalHost)\(portPart)" + rest.dropFirst(authority.count)
        needsConfirmation = scheme == "http" || rawHost.lowercased() != canonicalHost || host.contains("xn--")
    }
}
