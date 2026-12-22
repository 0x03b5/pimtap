import Foundation
import PowerSupport
import os

// All state changes, including disconnects and watchdog ticks, run on the main queue.
@MainActor private final class Guard {
    static let shared = Guard()
    private var lease: LidLease?
    private var user: uid_t?
    private var watcher: DispatchSourceTimer?
    private var consoleUser: uid_t? {
        var console = stat()
        return stat("/dev/console", &console) == 0 ? console.st_uid : nil
    }
    private func schedule() {
        guard lease != nil || pending else {
            watcher?.cancel()
            watcher = nil
            return
        }
        guard watcher == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { MainActor.assumeIsolated { Guard.shared.check() } }
        timer.resume()
        watcher = timer
    }
    private let record = URL(fileURLWithPath: "/private/var/db/org.pimtap.app.lid.restore")
    private var pending: Bool { FileManager.default.fileExists(atPath: record.path) }

    private func pmset(_ arguments: [String]) -> String? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        process.environment = ["LC_ALL": "C"]
        process.standardOutput = output
        let done = DispatchGroup()
        let result = OSAllocatedUnfairLock(initialState: Data())
        done.enter()
        process.terminationHandler = { _ in done.leave() }
        do { try process.run() } catch { done.leave(); return nil }
        done.enter()
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            let data = reader.readDataToEndOfFile()
            result.withLock { $0 = data }
            done.leave()
        }
        if done.wait(timeout: .now() + 1.5) == .timedOut {
            if process.isRunning { process.terminate() }
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return result.withLock { String(decoding: $0, as: UTF8.self) }
    }

    private var disabled: Bool? {
        guard let output = pmset(["-g"]) else { return nil }
        for line in output.split(separator: "\n") {
            let pair = line.split(whereSeparator: \.isWhitespace)
            if pair.count == 2, pair[0] == "SleepDisabled" {
                if pair[1] == "1" { return true }
                if pair[1] == "0" { return false }
            }
        }
        return nil
    }

    func apply(_ owner: UUID, user: uid_t, hours: Int) -> Bool {
        defer { schedule() }
        guard consoleUser == user,
              let hardware = LidPolicy.hardware,
              ProcessInfo.processInfo.environment["PIMTAP_LID_HOST"] == hardware,
              LidPolicy.safe, let next = LidLease(owner: owner, hours: hours, now: .now) else { return false }
        if let lease {
            guard lease.owner == owner, lease.valid(at: .now), pending, disabled == true else { return false }
        } else {
            guard !pending, disabled == false else { return false }
            // Root-only directory. A journal always denotes the same original value (0).
            do {
                try Data("0->1 \(owner.uuidString)".utf8).write(to: record, options: .atomic)
                let file = try FileHandle(forWritingTo: record)
                try file.synchronize()
                try file.close()
            } catch { return false }
            guard pmset(["-a", "disablesleep", "1"]) != nil, disabled == true, LidPolicy.safe else {
                _ = restore(nil)
                return false
            }
        }
        self.user = user
        lease = next
        return true
    }

    func renew(_ owner: UUID) -> Bool {
        guard lease?.owner == owner else { return false }
        guard consoleUser == user, LidPolicy.safe, disabled == true, lease?.renew(owner: owner, now: .now) == true else {
            _ = restore(owner)
            return false
        }
        return true
    }

    func restore(_ owner: UUID?) -> Bool {
        if let owner, let lease, owner != lease.owner { return false }
        defer { schedule() }
        lease = nil
        user = nil
        guard pending else { return true }
        guard let text = try? String(contentsOf: record, encoding: .utf8), text.hasPrefix("0->1 "),
              UUID(uuidString: String(text.dropFirst(5))) != nil, let value = disabled else { return false }
        if value {
            guard pmset(["-a", "disablesleep", "0"]) != nil, disabled == false else { return false }
        }
        do { try FileManager.default.removeItem(at: record); return true } catch { return false }
    }

    func check() {
        if let lease, lease.valid(at: .now), consoleUser == user, LidPolicy.safe { return }
        _ = restore(nil)
    }
}

private final class Client: NSObject, LidService, Sendable {
    let id = UUID()
    let user: uid_t
    init(user: uid_t) { self.user = user }
    func apply(hours: Int, reply: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.main.async { reply(Guard.shared.apply(self.id, user: self.user, hours: hours)) }
    }
    func renew(reply: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.main.async { reply(Guard.shared.renew(self.id)) }
    }
    func restore(reply: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.main.async { reply(Guard.shared.restore(self.id)) }
    }
}

private final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection client: NSXPCConnection) -> Bool {
        guard let requirement = LidPolicy.requirement(for: "org.pimtap.app") else { return false }
        let peer = Client(user: client.effectiveUserIdentifier)
        client.setCodeSigningRequirement(requirement)
        client.exportedInterface = NSXPCInterface(with: LidService.self)
        client.exportedObject = peer
        client.invalidationHandler = { DispatchQueue.main.async { _ = Guard.shared.restore(peer.id) } }
        client.interruptionHandler = { [weak client] in client?.invalidate() }
        client.resume()
        return true
    }
}

guard geteuid() == 0, LidPolicy.requirement(for: "org.pimtap.app") != nil else { exit(1) }
Guard.shared.check()
private let delegate = Listener()
let listener = NSXPCListener(machServiceName: LidPolicy.name)
listener.delegate = delegate
listener.resume()
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
    MainActor.assumeIsolated { _ = Guard.shared.restore(nil) }
    exit(0)
}
termination.resume()
dispatchMain()
