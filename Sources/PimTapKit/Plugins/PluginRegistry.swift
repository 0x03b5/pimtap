import Darwin
import Foundation

struct MarketSource: Sendable {
    let key: Data?
    let directory: URL?
    var snapshot: URL?
    var request: @Sendable (URLRequest, Int) async throws -> Data = PluginHTTP.fetch
    static var application: MarketSource {
        let bundle = Bundle.main
        // Command-line builds use SwiftPM resources. Packaged apps pin their own source.
        if bundle.bundleURL.pathExtension != "app" { return github }
        let key = (bundle.object(forInfoDictionaryKey: "PimTapMarketKey") as? String).flatMap { Data(base64Encoded: $0) }
        let address = bundle.object(forInfoDictionaryKey: "PimTapMarketURL") as? String
        let snapshot = bundle.url(forResource: "PluginCatalog", withExtension: "json")
        let url = address == "local" ? localDirectory(for: bundle.bundleURL, snapshot: snapshot) : address.flatMap(URL.init(string:))
        return MarketSource(key: key, directory: url, snapshot: snapshot)
    }

    static var github: MarketSource {
        let resources = Bundle.module
        guard let config = resources.url(forResource: "GitHub", withExtension: "plist", subdirectory: "Market"),
              let data = try? Data(contentsOf: config),
              let values = try? PropertyListDecoder().decode([String: String].self, from: data),
              let encoded = values["publicKey"], let key = Data(base64Encoded: encoded), key.count == 32,
              let base = values["baseURL"], let url = URL(string: base) else {
            return MarketSource(key: nil, directory: nil)
        }
        let arch = PluginRelease.architecture
        return MarketSource(key: key, directory: url.appendingPathComponent(arch),
                            snapshot: resources.url(forResource: arch, withExtension: "json", subdirectory: "Market"))
    }

    // A development build can be one folder below the shared build products.
    // Only reuse a market with an identical catalog. The pinned key still verifies every package.
    static func localDirectory(for app: URL, snapshot: URL?) -> URL {
        let folder = app.deletingLastPathComponent()
        let adjacent = folder.appendingPathComponent("PluginMarket", isDirectory: true)
        let parent = folder.deletingLastPathComponent()
        guard let snapshot, parent.lastPathComponent == "build",
              !FileManager.default.fileExists(atPath: adjacent.path) else { return adjacent }
        let shared = parent.appendingPathComponent("PluginMarket", isDirectory: true)
        guard let bundled = try? read(snapshot, limit: 1024 * 1024),
              let catalog = try? read(shared.appendingPathComponent("catalog.json"), limit: 1024 * 1024),
              bundled == catalog else { return adjacent }
        return shared
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL, url.localPath == url.resolvingSymlinksInPath().localPath else { throw PluginError.malformed }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw PluginError.missing }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit,
              let bytes = try file.read(upToCount: limit + 1), bytes.count == info.st_size else { throw PluginError.malformed }
        return bytes
    }

    func fetch(_ filename: String, limit: Int) async throws -> Data {
        guard let directory, key != nil else { throw PluginError.unavailable }
        let url = directory.appendingPathComponent(filename)
        if directory.isFileURL { return try Self.read(url, limit: limit) }
        guard url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { throw PluginError.unavailable }
        return try await request(URLRequest(url: url), limit)
    }
}

@MainActor
final class PluginRegistry {
    unowned let store: PreferenceStore
    let source: MarketSource
    private(set) var catalog: PluginCatalog?
    private(set) var installed = [String: PluginRelease]()
    private(set) var problem: String?
    private var root: URL { store.directory.appendingPathComponent("Plugins.noindex", isDirectory: true) }
    private var cache: URL { root.appendingPathComponent("catalog.json") }
    var inbox: URL { root.appendingPathComponent("Inbox", isDirectory: true) }
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?
    var onImport: ((String) -> Void)?
    nonisolated static let packageLimit = PluginRelease.limit + 65536

    init(store: PreferenceStore, source: MarketSource) {
        self.store = store
        self.source = source
        for url in [source.snapshot, cache].compactMap({ $0 }) where FileManager.default.fileExists(atPath: url.path) {
            do {
                let next = try decodeCatalog(MarketSource.read(url, limit: 1024 * 1024))
                if next.revision > catalog?.revision ?? 0 { catalog = next }
            } catch { problem = L.text("pluginRegistry.marketplaceVerificationFailedRefreshThe") }
        }
        if store.value.pluginStates?.keys.contains(where: { store.value.pluginReceipts?[$0] == nil }) == true {
            problem = L.text("pluginRegistry.pluginsNowInstallSeparatelyReinstall")
        }
        for (id, receipt) in store.value.pluginReceipts ?? [:] {
            if let entry = try? receipt.verified(PluginRelease.self, key: source.key), entry.command.id == id,
               (try? entry.validate()) != nil { installed[id] = entry }
            else { problem = L.text("pluginRegistry.somePluginsFailedVerificationAnd") }
        }
    }

    func update(for installed: PluginRelease) -> PluginRelease? {
        catalog?.releases.first {
            $0.command.id == installed.command.id && $0.command.author == installed.command.author &&
            $0.command.version > installed.command.version && !revoked($0)
        }
    }

    func revoked(_ release: PluginRelease) -> Bool { catalog?.revoked.contains(release.digest) == true }
    var active: [PluginCommand] {
        installed.values.filter { store.value.pluginStates?[$0.command.id] == true && !revoked($0) }
            .map(\.command).sorted { $0.id < $1.id }
    }

    var registeredTerms: Set<String> {
        Set(installed.values.flatMap { ($0.command.searchTitles + $0.command.keywords).map(Text.normalized) })
    }

    func match(_ query: Query) -> Hit? {
        guard query.scope.category == .all, !query.normalized.isEmpty else { return nil }
        // A translated title must never take precedence over a signed command.
        let commands = active
        guard let command = commands.first(where: { terms($0).contains(query.normalized) }) ?? commands.first(where: {
            $0.searchTitles.dropFirst().contains { Text.normalized($0) == query.normalized }
        }) else { return nil }
        return Hit(Item(.plugin(command), title: command.displayTitle, subtitle: command.displayDetail), rank: 1)
    }

    private func terms(_ command: PluginCommand) -> Set<String> {
        Set(([command.title] + command.keywords).map(Text.normalized))
    }

    private func decodeCatalog(_ bytes: Data) throws -> PluginCatalog {
        let data = try JSONDecoder().decode(SignedPluginData.self, from: bytes)
        let next = try data.verified(PluginCatalog.self, key: source.key)
        try next.validate()
        return next
    }

    func refresh() async throws {
        let data = try await source.fetch("catalog.json", limit: 1024 * 1024)
        try Task.checkCancellation()
        let next = try decodeCatalog(data)
        guard next.revision >= catalog?.revision ?? 0 else { throw PluginError.stale }
        try ensureDirectory(root)
        try PreferenceStore.writePrivate(data, to: cache)
        catalog = next
        problem = nil
    }

    func download(_ release: PluginRelease) async throws {
        guard catalog?.releases.contains(release) == true else { throw PluginError.untrusted }
        let data = try await source.fetch(release.filename, limit: Self.packageLimit)
        try Task.checkCancellation()
        guard catalog?.releases.contains(release) == true else { throw PluginError.stale }
        try install(try PropertyListDecoder().decode(PluginPackage.self, from: data), expected: release)
    }

    func localPackage(_ url: URL) throws -> PluginPackage {
        try Self.localPackage(url, key: source.key)
    }

    nonisolated private static func localPackage(_ url: URL, key: Data?) throws -> PluginPackage {
        guard url.pathExtension.lowercased() == "pimtapplugin" else { throw PluginError.malformed }
        let bytes = try MarketSource.read(url, limit: Self.packageLimit)
        let package = try PropertyListDecoder().decode(PluginPackage.self, from: bytes)
        _ = try package.validated(key: key)
        return package
    }

    private func ensureDirectory(_ url: URL) throws {
        guard url.resolvingSymlinksInPath().localPath == url.localPath else { throw PluginError.storage }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else { throw PluginError.storage }
    }

    private func binary(_ release: PluginRelease) -> URL {
        root.appendingPathComponent(release.filename + ".bin")
    }

    func executable(for release: PluginRelease) throws -> URL {
        guard installed[release.command.id] == release, !revoked(release) else { throw PluginError.revoked }
        let url = binary(release)
        try release.verify(MarketSource.read(url, limit: PluginRelease.limit))
        return url
    }

    func install(_ package: PluginPackage, expected: PluginRelease? = nil) throws {
        let release = try package.validated(key: source.key, expected: expected)
        guard !revoked(release) else { throw PluginError.revoked }
        let command = release.command, id = command.id
        let previous = installed[id]
        if let previous {
            guard previous.command.author == command.author else { throw PluginError.conflict }
            guard command.version > previous.command.version else { throw PluginError.stale }
        }
        let names = terms(command)
        let prior = previous.map { Set(($0.command.searchTitles + $0.command.keywords).map(Text.normalized)) } ?? []
        let added = names.union(command.searchTitles.map(Text.normalized)).subtracting(prior)
        guard !names.contains(where: { Query($0).entry != nil }),
              added.isDisjoint(with: store.value.websites.map(\.normalizedAlias)),
              installed.values.allSatisfy({ $0.command.id == id || names.isDisjoint(with: terms($0.command)) }) else {
            throw PluginError.conflict
        }
        try ensureDirectory(root)
        let file = binary(release)
        try PreferenceStore.writePrivate(package.executable, to: file)
        guard chmod(file.path, 0o700) == 0, store.update({ prefs in
            var states = prefs.pluginStates ?? [:], receipts = prefs.pluginReceipts ?? [:]
            states[id] = false
            receipts[id] = package.receipt
            prefs.pluginStates = states
            prefs.pluginReceipts = receipts
        }) else { unlink(file.path); throw PluginError.storage }
        installed[id] = release
        if let previous { unlink(binary(previous).path) }
    }

    func setEnabled(_ enabled: Bool, for release: PluginRelease) throws {
        guard installed[release.command.id] == release else { throw PluginError.missing }
        if enabled { _ = try executable(for: release) }
        guard store.update({ $0.pluginStates?[release.command.id] = enabled }) else { throw PluginError.storage }
    }

    func remove(_ release: PluginRelease) throws {
        let id = release.command.id
        guard installed[id] == release else { throw PluginError.stale }
        try ensureDirectory(root)
        guard store.update({ prefs in
            prefs.pluginStates?[id] = nil
            prefs.pluginReceipts?[id] = nil
            if prefs.pluginStates?.isEmpty == true { prefs.pluginStates = nil }
            if prefs.pluginReceipts?.isEmpty == true { prefs.pluginReceipts = nil }
        }) else { throw PluginError.storage }
        installed[id] = nil
        if unlink(binary(release).path) != 0 && errno != ENOENT { throw PluginError.storage }
    }

    func prepareInbox() throws {
        try ensureDirectory(root)
        try ensureDirectory(inbox)
    }

    func watchInbox(_ enabled: Bool) throws {
        watcher?.cancel()
        watcher = nil
        pending?.cancel()
        guard enabled else { return }
        try prepareInbox()
        let fd = open(inbox.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
        guard fd >= 0 else { throw PluginError.storage }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in self?.scheduleScan() }
        watcher = source
        source.resume()
        scheduleScan()
    }

    private func scheduleScan() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self, store.value.pluginAutoImport == true else { return }
            await scanInbox()
        }
    }

    func scanInbox() async {
        let owner = store
        defer { withExtendedLifetime(owner) {} }
        guard store.value.pluginAutoImport == true else { return }
        do {
            try prepareInbox()
            let files = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            for file in files where file.pathExtension.lowercased() == "pimtapplugin" {
                do {
                    guard !Task.isCancelled else { return }
                    let package = try await Task.detached(priority: .utility) { [key = source.key] in
                        try Self.localPackage(file, key: key)
                    }.value
                    guard !Task.isCancelled, store.value.pluginAutoImport == true else { return }
                    let entry = try package.receipt.verified(PluginRelease.self, key: source.key)
                    guard installed[entry.command.id] == nil else { continue }
                    try install(package)
                    // Never overwrite a prior import.
                    let archive = inbox.appendingPathComponent(entry.filename + "." + UUID().uuidString + ".imported")
                    do { try FileManager.default.moveItem(at: file, to: archive) }
                    catch {
                        onImport?(L.text("pluginRegistry.pluginImportedArchivingFailedMove"))
                        continue
                    }
                    onImport?(L.text("pluginRegistry.automaticallyImportedEnableItManually", entry.command.displayTitle))
                } catch { onImport?(L.text("pluginRegistry.somePluginsCouldnTBe")) }
            }
        } catch { onImport?(L.text("pluginRegistry.canTReadTheAuto")) }
    }
}
