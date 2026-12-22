import Darwin
import Foundation

/// Only fixed event names, object categories and numeric codes cross this boundary.
/// All mutable state and disk I/O are confined to the serial queue.
final class DiagnosticLog: @unchecked Sendable {
    enum Event: String, Codable, Sendable {
        case started, ready, terminated, appIndexEmpty, appWatchFailed
        case settingsReadFailed, settingsWriteFailed, settingsTransferFailed, backupFailed, loginItemFailed
        case shortcutConflict, shortcutRegistrationFailed, shortcutTargetUnavailable
        case fileSearchTimeout, fileSearchUnavailable, browserAccessDenied, browserReadFailed
        case targetChanged, openFailed, copyFailed, revealFailed, tabSwitchFailed, quitRejected
        case terminalUnavailable, terminalDenied, terminalDeliveryFailed
        case pluginLaunchFailed, pluginUnexpectedExit, pluginMarketFailed

        var level: String {
            switch self {
            case .started, .ready, .terminated: "INFO"
            case .shortcutConflict, .shortcutTargetUnavailable, .targetChanged, .fileSearchTimeout: "WARN"
            default: "ERROR"
            }
        }
    }

    private struct Entry: Codable, Sendable {
        let time: Date
        let event: Event
        let build: Int?
        let kind: Kind?
        let code: Int?
    }

    static let limit = 256
    static let lifetime: TimeInterval = 7 * 86400
    private let queue = DispatchQueue(label: "PimTap.diagnostics", qos: .utility)
    private let directory: URL?
    private let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)
    private var entries = [Entry]()
    private var loaded = false
    private var persistenceFailed = false

    // Tests and isolated controllers have no access to the real application's log.
    init(directory: URL? = nil) { self.directory = directory }

    func record(_ event: Event, kind: Kind? = nil, code: Int? = nil, at time: Date = Date()) {
        let entry = Entry(time: time, event: event, build: build, kind: kind, code: code)
        queue.async { [self] in
            load(at: time)
            if let last = entries.last, last.event == event, last.kind == kind, last.code == code,
               event.level != "INFO", time.timeIntervalSince(last.time) < 10 { return }
            entries.append(entry)
            if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
            do {
                if let file = try storageFile() {
                    try PreferenceStore.writePrivate(JSONEncoder().encode(entries), to: file)
                    persistenceFailed = false
                }
            } catch { persistenceFailed = true }
        }
    }

    func flush() { queue.sync {} }

    private func storageFile() throws -> URL? {
        guard let directory else { return nil }
        guard directory.resolvingSymlinksInPath().localPath == directory.localPath else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let file = directory.appendingPathComponent("events.json")
        if lstat(file.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1 else {
                throw CocoaError(.fileWriteNoPermission)
            }
        } else if errno != ENOENT { throw CocoaError(.fileReadUnknown) }
        return file
    }

    private func load(at now: Date) {
        if !loaded {
            loaded = true
            do {
                if let file = try storageFile(), FileManager.default.fileExists(atPath: file.path) {
                    // Never include raw disk bytes in an export, even for a damaged log.
                    let data = try SharedPreferences.readBytes(file)
                    entries = Array(try JSONDecoder().decode([Entry].self, from: data).suffix(Self.limit))
                }
            } catch { persistenceFailed = true }
        }
        entries.removeAll { $0.time > now || now.timeIntervalSince($0.time) > Self.lifetime }
    }

    func clear() async throws {
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                completion.resume(with: Result {
                    if let file = try storageFile(), unlink(file.path) != 0 && errno != ENOENT {
                        throw CocoaError(.fileWriteNoPermission)
                    }
                    entries.removeAll()
                    loaded = true
                    persistenceFailed = false
                })
            }
        }
    }

    private func report(at now: Date) -> Data {
        load(at: now)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let date = ISO8601DateFormatter()
        date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["PimTap \(version) build=\(build.map(String.init) ?? "unknown")",
                     "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) \(arch)",
                     "exported=\(date.string(from: now)) events=\(entries.count)"]
        if persistenceFailed { lines.append("WARN logStorageUnavailable") }
        for entry in entries {
            var line = "\(date.string(from: entry.time)) \(entry.event.level) \(entry.event.rawValue)"
            if let build = entry.build { line += " build=\(build)" }
            if let kind = entry.kind { line += " kind=\(kind.rawValue)" }
            if let code = entry.code { line += " code=\(code)" }
            lines.append(line)
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    @discardableResult
    func export(to url: URL, excluding settings: URL, crashesFrom reports: URL? = nil) async throws -> Int {
        let data = await withCheckedContinuation { completion in
            queue.async { [self] in completion.resume(returning: report(at: Date())) }
        }
        // A slow user-selected destination must not hold up local logging or termination.
        return try await Task.detached(priority: .userInitiated) { [directory] in
            guard ![directory, reports].compactMap({ $0 }).contains(where: { url.isInside($0, ignoringCase: true) }) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            var output = data
            let crashes = reports.map { CrashStack.recent(in: $0, now: Date()) } ?? []
            if reports != nil { output.append(contentsOf: "\ncrashStacks=\(crashes.count)\n".utf8) }
            for crash in crashes { output.append(contentsOf: (crash.text + "\n").utf8) }
            try SharedPreferences.writeExport(output, to: url, excluding: settings)
            return crashes.count
        }.value
    }
}
