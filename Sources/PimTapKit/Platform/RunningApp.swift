import AppKit
import Darwin

/// An installed bundle can have several independent running instances.
struct RunningApp: Hashable, Sendable {
    let pid: pid_t
    let launched: Date
    let url: URL
    let bundleID: String?

    var id: String { "running/\(pid)/\(launched.timeIntervalSinceReferenceDate.bitPattern)" }

    private static func snapshot(_ app: NSRunningApplication) -> Self? {
        guard app.activationPolicy == .regular, !app.isTerminated, app.processIdentifier > 1,
              app != .current, app.bundleIdentifier != "com.apple.finder",
              let url = app.bundleURL, url.isFileURL, let launched = app.launchDate else { return nil }
        return Self(pid: app.processIdentifier, launched: launched, url: url, bundleID: app.bundleIdentifier)
    }

    @MainActor static func list() -> [Item] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            snapshot(app)?.item(name: app.localizedName)
        }
    }

    func item(name: String?) -> Item {
        let filename = url.deletingPathExtension().lastPathComponent
        let names = bundleID.map(AppCatalog.names) ?? []
        return Item(.running(self), title: name ?? filename, subtitle: "PID \(pid)",
                    alternatives: [filename] + names, keywords: [bundleID ?? ""], splitWords: true)
    }

    func resolve() -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: pid), Self.snapshot(app) == self else { return nil }
        return app
    }

    static func matches(_ items: [Item], query: Query) -> [Hit] {
        let term = query.normalized
        if !term.isEmpty && term.allSatisfy(\.isNumber) {
            return items.compactMap { item in
                guard case .running(let app) = item.object, String(app.pid) == term else { return nil }
                return Hit(item)
            }
        }
        return query.ordered(items.compactMap { query.match($0) })
    }
}

struct ProcessSample {
    private static let secondsPerTick: Double = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(scale.numer) / Double(scale.denom) / 1e9
    }()

    let time: TimeInterval
    let cpuTime: TimeInterval
    let memory: Int64

    init?(pid: pid_t) {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        time = ProcessInfo.processInfo.systemUptime
        cpuTime = Double(info.pti_total_user + info.pti_total_system) * Self.secondsPerTick
        memory = Int64(info.pti_resident_size)
    }

    func cpu(since previous: Self?) -> String {
        guard let previous, time > previous.time, cpuTime >= previous.cpuTime else { return "—" }
        return String(format: "%.1f%%", (cpuTime - previous.cpuTime) * 100 / (time - previous.time))
    }
}
