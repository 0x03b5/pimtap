import Foundation

enum JSONFormat {
    enum Problem: Error { case invalid, tooLarge }

    // Validate first, then change whitespace only. Re-encoding a dictionary can
    // drop duplicate keys, reorder fields and round numbers.
    static func format(_ input: String, pretty: Bool) throws -> String {
        guard input.utf8.count <= 512 * 1024 else { throw Problem.tooLarge }
        let data = Data(input.utf8)
        guard !data.contains(0), (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else {
            throw Problem.invalid
        }
        var output = [UInt8]()
        var quoted = false, escaped = false, depth = 0
        var last: UInt8?
        func newline() {
            if pretty {
                output.append(10)
                output.append(contentsOf: repeatElement(32, count: depth * 2))
            }
        }
        for byte in data {
            guard output.count < 2 * 1024 * 1024 else { throw Problem.tooLarge }
            if quoted {
                output.append(byte)
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
                continue
            }
            if byte == 32 || byte == 10 || byte == 13 || byte == 9 { continue }
            let opened = last == 123 || last == 91
            if byte == 125 || byte == 93 {
                guard depth > 0, last != 44 else { throw Problem.invalid }
                depth -= 1
                if !opened { newline() }
            } else if opened || last == 44 { newline() }
            output.append(byte)
            if byte == 34 { quoted = true }
            if byte == 123 || byte == 91 { depth += 1 }
            if byte == 58 && pretty { output.append(32) }
            last = byte
        }
        return String(decoding: output, as: UTF8.self)
    }
}
