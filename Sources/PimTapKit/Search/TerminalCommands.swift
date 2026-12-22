import Darwin
import Foundation

struct TerminalSettings: Codable, Equatable, Sendable {
    enum Trigger: String, Codable, CaseIterable { case angle = ">", dollar = "$", bang = "!", percent = "%" }
    enum Source: String, Codable, CaseIterable { case both = "Bash & Zsh", bash = "Bash", zsh = "Zsh" }

    var trigger: Trigger = .angle
    var application: TerminalApp = .ghostty
    var searchHistory = true
    var source: Source = .both

    func command(in text: String, scope: Scope) -> String? {
        guard scope.category == .all, text.hasPrefix(trigger.rawValue) else { return nil }
        return String(text.dropFirst().drop(while: { $0 == " " }))
    }
}

struct TerminalCommand: Hashable, Sendable {
    let text: String
    let source: TerminalSettings.Source?

    static func valid(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 4096 && !text.allSatisfy(\.isWhitespace) &&
            !text.unicodeScalars.contains { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
    }

    func hit(for app: TerminalApp) -> Hit {
        let detail = source.map { L.text("terminalCommands.history", $0.rawValue) } ?? L.text("terminalCommands.currentInput")
        return Hit(Item(.command(self), title: text, subtitle: detail + " · " + app.displayName))
    }
}

struct ShellHistory: Sendable {
    typealias Source = TerminalSettings.Source
    let commands: [TerminalCommand]

    init(home: URL, source: Source) {
        var rows = [TerminalCommand]()
        for shell in [Source.zsh, .bash] where source == .both || source == shell {
            let file = home.appendingPathComponent(shell == .zsh ? ".zsh_history" : ".bash_history")
            guard !Task.isCancelled, let data = Self.tail(file) else { continue }
            rows += Self.parse(data, shell: shell).reversed()
        }
        commands = rows
    }

    // Never follow a redirected history file, open a pipe for blocking I/O or
    // treat a partial tail as a command. History stays in this search session.
    private static func tail(_ file: URL) -> Data? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        let limit = 512 * 1024
        let start = max(0, info.st_size - off_t(limit))
        do {
            try handle.seek(toOffset: UInt64(start))
            guard var data = try handle.read(upToCount: limit) else { return nil }
            if start > 0 { data = data.drop(while: { $0 != 10 }).dropFirst() }
            return data
        } catch { return nil }
    }

    static func parse(_ data: Data, shell: Source) -> [TerminalCommand] {
        var result = [TerminalCommand]()
        var continuation = false
        for bytes in data.split(separator: 10, omittingEmptySubsequences: false) {
            if Task.isCancelled { return [] }
            let skip = continuation
            continuation = bytes.last == 92
            guard !skip, !continuation, !bytes.isEmpty, bytes.count <= 8256 else { continue }
            var line = String(data: bytes, encoding: .utf8)
            // Zsh escapes some bytes of multibyte characters with Meta (0x83).
            if line == nil && shell == .zsh && bytes.contains(0x83) {
                var decoded = [UInt8]()
                var iterator = bytes.makeIterator()
                while let byte = iterator.next() {
                    if byte == 0x83, let next = iterator.next() { decoded.append(next ^ 32) }
                    else { decoded.append(byte) }
                }
                line = String(bytes: decoded, encoding: .utf8)
            }
            guard var text = line else { continue }
            if shell == .zsh {
                if let header = text.prefixMatch(of: /^: [0-9]+:[0-9]+;/) { text.removeSubrange(header.range) }
                else if text.hasPrefix("\\:") { text.removeFirst() }
            } else if text.wholeMatch(of: /#[0-9]+/) != nil { continue }
            guard TerminalCommand.valid(text) else { continue }
            result.append(TerminalCommand(text: text, source: shell))
        }
        return result
    }

    func matches(_ input: String, app: TerminalApp) -> [Hit] {
        var seen: Set<String> = [input]
        let terms = input.lowercased().split(separator: " ")
        var hits = [Hit]()
        for command in commands {
            if Task.isCancelled || hits.count == 50 { break }
            let text = command.text.lowercased()
            if terms.allSatisfy({ text.contains($0) }), seen.insert(command.text).inserted {
                hits.append(command.hit(for: app))
            }
        }
        return hits
    }
}
