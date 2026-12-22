import Darwin
import Foundation
import Security

// Length-prefixed Chrome Native Messaging frames, over a private Unix socket. The
// browser and the UI run separate copies of the same executable. Neither listens on IP.
final class LocalPipe: @unchecked Sendable {
    static let maxBytes = 768 * 1024
    let fd: Int32
    private let writer = DispatchQueue(label: "org.pimtap.local-writer", qos: .userInitiated)

    init(_ fd: Int32) {
        self.fd = fd
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }
    deinit { Darwin.close(fd) }
    func stop() { shutdown(fd, SHUT_RDWR) }

    static func address<T>(_ location: URL, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(location.path.utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { output in output.copyBytes(from: bytes) }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let length = socklen_t(addr.sun_len)
        return withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, length) }
        }
    }

    func sameExecutable() -> Bool {
        var uid = uid_t(), gid = gid_t()
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
              let mine = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        let count = proc_pidpath_audittoken(&token, &path, UInt32(path.count))
        guard count > 0 else { return false }
        let other = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return mine == URL(fileURLWithPath: other).resolvingSymlinksInPath().path
    }

    static func readExactly(_ fd: Int32, count: Int) -> Data? {
        var data = Data(count: count)
        let ok = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let start = bytes.baseAddress else { return false }
            var offset = 0
            while offset < count {
                let read = Darwin.read(fd, start.advanced(by: offset), count - offset)
                if read < 0 && errno == EINTR { continue }
                guard read > 0 else { return false }
                offset += read
            }
            return true
        }
        return ok ? data : nil
    }

    static func read(_ fd: Int32) -> Data? {
        guard let length = readExactly(fd, count: 4) else { return nil }
        let count = Int(length.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard count > 0 && count <= maxBytes else { return nil }
        return readExactly(fd, count: count)
    }

    static func write(_ data: Data, to fd: Int32) -> Bool {
        guard !data.isEmpty && data.count <= maxBytes else { return false }
        var length = UInt32(data.count).littleEndian
        let body = Data(bytes: &length, count: 4) + data
        return body.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let sent = Darwin.write(fd, start.advanced(by: offset), bytes.count - offset)
                if sent < 0 && errno == EINTR { continue }
                guard sent > 0 else { return false }
                offset += sent
            }
            return true
        }
    }

    func send(_ message: some Encodable) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        writer.async { [self] in
            if !Self.write(data, to: fd) { stop() }
        }
    }

    func readFrames(_ callback: @escaping @MainActor @Sendable (Data?) -> Void) {
        DispatchQueue.global(qos: .utility).async { [self] in
            while let data = Self.read(fd) { DispatchQueue.main.async { callback(data) } }
            DispatchQueue.main.async { callback(nil) }
        }
    }
}

public enum NativeMessaging {
    static let origin = "chrome-extension://cigcilenicedblccdhehicinjoiehnpm/"
    static let name = "org.pimtap.tabs"
    static let location = AppLocations.current.socket

    // The parent must be an official browser process. Caller-provided strings do not
    // establish a browser identity. A different PimTap build also cannot read the pipe.
    static func signedParent() -> Browser? {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: getppid())]
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess, let code else { return nil }
        for (browser, team) in [(Browser.chrome, "EQHXZ8M8AV"), (.edge, "UBF8T346G9")] {
            var requirement: SecRequirement?
            let rule = "anchor apple generic and identifier \"\(browser.bundleID)\" and certificate leaf[subject.OU] = \"\(team)\""
            if SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
               let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess { return browser }
        }
        return nil
    }

    public static func serveIfRequested() {
        guard let argument = CommandLine.arguments.dropFirst().first, argument.hasPrefix("chrome-extension://") else { return }
        guard argument == origin, let browser = signedParent() else { exit(2) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { exit(3) }
        let channel = LocalPipe(fd)
        guard LocalPipe.address(location, { connect(fd, $0, $1) }) == 0, channel.sameExecutable(),
              LocalPipe.write(Data(browser.rawValue.utf8), to: fd) else { exit(4) }
        signal(SIGPIPE, SIG_IGN)
        DispatchQueue.global(qos: .utility).async {
            while let message = LocalPipe.read(STDIN_FILENO), LocalPipe.write(message, to: channel.fd) {}
            exit(0)
        }
        while let reply = LocalPipe.read(fd), LocalPipe.write(reply, to: STDOUT_FILENO) {}
        exit(0)
    }
}
