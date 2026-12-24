import AppKit

// No free-form destination filename, executable, command or argument list.
enum FinderCommand: Codable, Sendable {
    case catalog
    case create(FinderSelection, FinderFileType)
    case open(FinderSelection, FinderApplication)
}

enum FinderReply: Codable, Equatable, Sendable {
    case applications([FinderApplication])
    case created(URL)
    case opened
    case failure(FinderFailure)
}

struct FinderRequest: Codable, Sendable {
    var id = UUID()
    var time = ProcessInfo.processInfo.systemUptime
    let command: FinderCommand
}

package actor FinderWorker {
    package static let shared = FinderWorker()
    private var seen: [UUID: TimeInterval] = [:]

    package func process(_ bytes: Data) async -> Data? {
        guard bytes.count <= 64 * 1024,
              let request = try? PropertyListDecoder().decode(FinderRequest.self, from: bytes) else { return nil }
        let result = await run(request)
        return try? PropertyListEncoder().encode(result)
    }

    func run(_ request: FinderRequest) async -> FinderReply {
        let now = ProcessInfo.processInfo.systemUptime
        seen = seen.filter { now - $0.value <= 20 }
        guard request.time <= now, now - request.time <= 15, seen[request.id] == nil,
              seen.count < 256 else { return .failure(.changed) }
        seen[request.id] = now
        switch request.command {
        case .catalog: return .applications(FinderApplication.installed())
        case .create(let selection, let type):
            guard selection.items.count == 1, selection.unchanged else { return .failure(.changed) }
            do {
                return .created(try FinderFiles(selection: selection, type: type).create())
            } catch { return .failure(error as? FinderFailure ?? .write) }
        case .open(let selection, let app):
            guard selection.items.count == 1, selection.unchanged,
                  let target = app.target(in: selection) else { return .failure(.changed) }
            guard FinderApplication.role(for: app.bundleID) == app.role, app.isInstalled,
                  ApplicationIdentity.trusted(app.app.url, bundleID: app.bundleID),
                  app.isInstalled else { return .failure(.application) }
            guard selection.unchanged, ProcessInfo.processInfo.systemUptime - request.time <= 15 else { return .failure(.changed) }
            return await Self.deliver(target, to: app.app.url)
        }
    }

    @MainActor static func deliver(_ url: URL, to application: URL) async -> FinderReply {
        await withCheckedContinuation { reply in
            let config = NSWorkspace.OpenConfiguration()
            config.allowsRunningApplicationSubstitution = false
            config.addsToRecentItems = false
            config.promptsUserIfNeeded = false
            NSWorkspace.shared.open([url], withApplicationAt: application, configuration: config) { launched, error in
                // Launch Services may return /private/var for a /var URL.
                let delivered = error == nil && launched?.bundleURL?.resolvingSymlinksInPath().path == application.resolvingSymlinksInPath().path
                reply.resume(returning: delivered ? .opened : .failure(.opening))
            }
        }
    }
}
