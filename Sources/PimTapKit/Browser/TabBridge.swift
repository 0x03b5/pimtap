import Darwin
import Foundation

struct BrowserMessage: Codable, Sendable {
    struct Page: Codable, Sendable {
        let number: Int
        let window: Int
        let title: String
        let url: String
    }
    let kind: String
    var request: UUID?
    var session: UUID?
    var profile: UUID?
    var name: String?
    var tabs: [Page]?
    var partial: Bool?
    var ok: Bool?
    var window: Int?
    var number: Int?
    var url: String?
}

@MainActor
final class TabBridge {
    private final class Client {
        let pipe: LocalPipe
        let session = UUID()
        var browser: Browser?
        var profileID: UUID?
        var profile = ""
        var pending: UUID?
        var rechecking = false
        var invalidated = Set<Int>()
        var pages = [Item]()
        var partial = false
        var timeout: Task<Void, Never>?
        init(_ pipe: LocalPipe) { self.pipe = pipe }
    }
    private struct Operation {
        let tab: Tab
        let kind: String
        let callback: (Bool) -> Void
    }
    private var listener: DispatchSourceRead?
    private var clients: [UUID: Client] = [:]
    private var operations: [UUID: Operation] = [:]
    private var demand: Set<Browser> = []
    private var enabled: Set<Browser> = []
    private let location: URL
    var didChange: (([Item]) -> Void)?
    var statusChanged: (() -> Void)?
    private(set) var unavailable = false

    init(location: URL = NativeMessaging.location) { self.location = location }

    func count(_ browser: Browser) -> Int {
        clients.values.filter { $0.browser == browser && $0.profileID != nil }.count
    }
    var connected: Bool { listener != nil }
    var partial: Bool { clients.values.contains { $0.partial } }
    var isRefreshing: Bool { clients.values.contains { $0.pending != nil } }

    func configure(_ visibility: [Browser: Visibility]) {
        enabled = Set(visibility.compactMap { $0.value != .off && $0.key != .safari ? $0.key : nil })
        if enabled.isEmpty { stop(); return }
        for (id, client) in Array(clients) {
            if let browser = client.browser, !enabled.contains(browser) { remove(id) }
        }
        if listener == nil { start() }
    }

    func request(_ browsers: Set<Browser>, force: Bool = false) {
        let next = browsers.intersection(enabled)
        guard force || demand != next else { return }
        let previous = demand
        demand = next
        for client in clients.values {
            guard let browser = client.browser else { continue }
            if !next.contains(browser) {
                client.pending = nil
                client.invalidated = []
                client.pages = []
                client.partial = false
            } else if force || !previous.contains(browser) { query(client) }
        }
        if !previous.isSubset(of: next) { publish() }
    }

    private func start() {
        unavailable = true
        let folder = location.deletingLastPathComponent()
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { return }
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else { return }
        if lstat(location.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK && info.st_uid == geteuid() else { return }
            let probe = socket(AF_UNIX, SOCK_STREAM, 0)
            guard probe >= 0 else { return }
            let result = LocalPipe.address(location) { connect(probe, $0, $1) }
            let stale = result != 0 && errno == ECONNREFUSED
            close(probe)
            guard stale, unlink(location.path) == 0 else { return }
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        guard LocalPipe.address(location, { bind(fd, $0, $1) }) == 0 else { close(fd); return }
        guard chmod(location.path, 0o600) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0, listen(fd, 8) == 0 else {
            close(fd); unlink(location.path); return
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let incoming = accept(fd, nil, nil)
                guard incoming >= 0 else { return }
                _ = fcntl(incoming, F_SETFL, 0)
                self.acceptConnection(LocalPipe(incoming))
            }
        }
        listener = source
        source.resume()
        unavailable = false
    }

    func stop() {
        if let listener { listener.cancel(); self.listener = nil; unlink(location.path) }
        enabled.removeAll()
        demand.removeAll()
        for id in Array(clients.keys) { remove(id) }
    }

    private func acceptConnection(_ pipe: LocalPipe) {
        guard pipe.sameExecutable(), clients.count < 16 else { pipe.stop(); return }
        let client = Client(pipe)
        let id = client.session
        clients[id] = client
        pipe.readFrames { [weak self] data in
            guard let self else { return }
            guard let data else { remove(id); return }
            receive(data, from: id)
        }
        client.timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled && self?.clients[id]?.profileID == nil { self?.remove(id) }
        }
    }

    private func remove(_ id: UUID) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.timeout?.cancel()
        client.pipe.stop()
        for (key, operation) in Array(operations) where operation.tab.session == id {
            operations.removeValue(forKey: key)?.callback(false)
        }
        publish()
        statusChanged?()
    }

    private func query(_ client: Client, rechecking: Bool = false) {
        guard client.profileID != nil else { return }
        let request = UUID()
        client.pending = request
        client.rechecking = rechecking
        client.invalidated = []
        client.pipe.send(BrowserMessage(kind: "list", request: request, session: client.session))
        client.timeout?.cancel()
        let id = client.session
        client.timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled && self?.clients[id]?.pending == request { self?.remove(id) }
        }
    }

    private func receive(_ data: Data, from id: UUID) {
        guard let client = clients[id] else { return }
        guard let browser = client.browser else {
            guard let browser = Browser(rawValue: String(decoding: data, as: UTF8.self)), enabled.contains(browser) else { remove(id); return }
            client.browser = browser
            client.pipe.send(BrowserMessage(kind: "hello", request: id))
            return
        }
        guard enabled.contains(browser), let reply = try? JSONDecoder().decode(BrowserMessage.self, from: data) else { remove(id); return }
        if client.profileID == nil {
            guard reply.kind == "hello", reply.ok == true, reply.request == id, let profile = reply.profile,
                  !clients.values.contains(where: { $0.browser == browser && $0.profileID == profile }) else { remove(id); return }
            client.profileID = profile
            let name = (reply.name ?? "").components(separatedBy: .controlCharacters).joined().prefix(40)
            client.profile = (name.isEmpty ? L.text("tabBridge.localProfile") : String(name)) + " · " + profile.uuidString.prefix(6)
            client.timeout?.cancel()
            if demand.contains(browser) { query(client) }
            statusChanged?()
            return
        }
        if reply.kind == "invalidate", reply.session == id, let number = reply.number {
            if client.pending != nil { client.invalidated.insert(number) }
            let before = client.pages.count
            client.pages.removeAll { item in
                if case .tab(let tab) = item.object { return tab.number == number }
                return false
            }
            if before != client.pages.count { publish() }
            return
        }
        guard let request = reply.request else { return }
        if reply.kind == "list" {
            guard client.pending == request, demand.contains(browser) else { return }
            client.pending = nil
            client.timeout?.cancel()
            guard reply.ok == true, let pages = reply.tabs, pages.count <= 1000 else { remove(id); return }
            // An invalidation can already be queued when we ask the extension
            // for a snapshot. If the reply also lists that tab, neither message
            // proves which came first. Re-read just this profile once, without
            // publishing the ambiguous snapshot or unblocking address selection.
            let overlap = !client.invalidated.isEmpty && pages.contains { client.invalidated.contains($0.number) }
            if overlap && !client.rechecking {
                query(client, rechecking: true)
                return
            }
            client.partial = reply.partial == true || overlap
            let label = client.profile
            let invalidated = client.invalidated
            let generation = UUID()
            client.pending = generation
            Task { [weak self] in
                let items = await Task.detached(priority: .userInitiated) { () -> [Item] in
                    var seen = Set<Int>()
                    return pages.compactMap { page in
                        guard page.number >= 0, page.window >= 0, !invalidated.contains(page.number),
                              seen.insert(page.number).inserted, let url = WebAddress(page.url) else { return nil }
                        let tab = Tab(browser: browser, session: id, profile: label, window: page.window, number: page.number, address: url)
                        return Item(.tab(tab), title: page.title.isEmpty ? url.host : String(page.title.prefix(512)),
                                    subtitle: L.text("tabBridge.windowSubtitle", browser.rawValue, label, page.window), keywords: [url.original])
                    }
                }.value
                guard let self, let current = clients[id], current.pending == generation && demand.contains(browser) else { return }
                current.pending = nil
                current.pages = items.filter { item in
                    if case .tab(let tab) = item.object { return !current.invalidated.contains(tab.number) }
                    return false
                }
                publish()
            }
        } else if let operation = operations[request], operation.tab.session == id && operation.kind == reply.kind {
            operations.removeValue(forKey: request)
            operation.callback(reply.ok == true && client.pages.contains { $0.object == .tab(operation.tab) })
        }
    }

    private func publish() {
        didChange?(clients.values.flatMap(\.pages).sorted { $0.id < $1.id })
    }

    func perform(_ tab: Tab, activate: Bool) async -> Bool {
        guard let client = clients[tab.session], client.browser == tab.browser, demand.contains(tab.browser),
              client.pages.contains(where: { $0.object == .tab(tab) }) else { return false }
        let request = UUID()
        let kind = activate ? "activate" : "verify"
        return await withCheckedContinuation { continuation in
            operations[request] = Operation(tab: tab, kind: kind, callback: { continuation.resume(returning: $0) })
            client.pipe.send(BrowserMessage(kind: kind, request: request, session: tab.session, window: tab.window, number: tab.number, url: tab.address.original))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                self?.operations.removeValue(forKey: request)?.callback(false)
            }
        }
    }
}
