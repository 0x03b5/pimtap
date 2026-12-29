import AppKit
import Testing
import CryptoKit
@testable import PimTapKit
@testable import PluginLogic

@MainActor @Test func nativeFeaturesMigrateAndStayLocal() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    #expect(store.update { $0.searchHome = false; $0.directCalculation = true; $0.clips.recording = true })
    let legacy = try Preferences.read(from: store.file)
    #expect(Builtin.allCases.filter { !legacy.enabled($0) } == [.conversation])
    #expect(store.plugins.active.isEmpty)
    let session = SearchSession(store: store)
    session.type("2+2")
    #expect(session.calculating)
    let point = session.savePosition()
    session.suspend()
    store.update {
        for feature in Builtin.allCases { $0.setEnabled(false, for: feature) }
        $0.pluginStates = ["org.pimtap.json": true]
    }
    session.resume(point, previousMode: .mixed, previousStyle: false)
    #expect(session.isQuick && !session.calculating)
    for query in ["calc", "计算", "clip", L.text("clipController.snippets"), "> pwd", "2+2"] {
        session.type(query)
        #expect(session.results.rows.isEmpty && !session.inTerminal && !session.calculating)
    }
    session.enter(.category(.calculator))
    #expect(session.scope == .root)
    let restored = try Preferences.read(from: store.file)
    #expect(!restored.hasClips && !restored.clips.recording && restored.directCalculation == true)
    #expect(store.plugins.active.isEmpty)
    let export = SharedPreferences.Export(restored, applications: [], includeConfiguration: true)
    let encoded = try export.file(including: []).encoded()
    let text = String(decoding: encoded, as: UTF8.self)
    #expect(!text.contains("pluginStates") && !text.contains("disabledFeatures") && !text.contains("org.pimtap.json"))
    store.update { $0.setEnabled(true, for: .snippets) }
    session.type("clip")
    #expect(session.results.rows.isEmpty)
    session.type("snippet")
    #expect(session.results.selected?.title == L.text("clipController.snippets"))
    store.update { $0.setEnabled(false, for: .snippets); $0.setEnabled(true, for: .clipboard) }
    #expect(!store.value.clips.recording)
    session.type(L.text("clipController.snippets"))
    #expect(session.results.rows.isEmpty)
    session.type("clip")
    #expect(session.results.selected?.title == L.text("clipLibrary.clipboard"))
}

@MainActor @Test func pluginCommandsRequireExplicitActivationAndScope() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let session = SearchSession(store: store)
    let fixture = try TestMarket(store)
    let package = try fixture.package()
    let registry = store.plugins
    let release = try package.validated(key: registry.source.key)
    let command = release.command
    store.update { $0.searchHome = false; $0.pluginStates = [command.id: true] }
    try registry.install(package)
    session.type(command.keywords[0])
    #expect(session.results.rows.isEmpty)
    try registry.setEnabled(true, for: release)
    for term in command.keywords + [command.title] {
        session.type(term)
        #expect(session.results.selected?.object == .plugin(command))
        #expect(registry.match(Query(term, scope: .category(.files))) == nil)
        #expect(registry.match(Query(term + " other")) == nil)
    }
    let position = session.savePosition()
    session.suspend()
    try registry.remove(release)
    session.resume(position, previousMode: .mixed, previousStyle: false)
    #expect(session.results.selected == nil)
    #expect(Query("json report").suffix == "json")
}

@Test func jsonReformatPreservesLiteralsAndRejectsBadInput() throws {
    let input = #"{"x": 1234567890123456789012,"x":["a, } \" \\ b",null, {},[]],"n":1e-3}"#
    let pretty = try JSONFormat.format(input, pretty: true)
    #expect(pretty.contains("\n  \"x\": "))
    #expect(try JSONFormat.format(pretty, pretty: false) == #"{"x":1234567890123456789012,"x":["a, } \" \\ b",null,{},[]],"n":1e-3}"#)
    for invalid in ["", "{", "[1,]", "{a:1}", "1 2"] {
        #expect(throws: JSONFormat.Problem.invalid) { try JSONFormat.format(invalid, pretty: true) }
    }
    #expect(throws: JSONFormat.Problem.tooLarge) { try JSONFormat.format(String(repeating: "a", count: 524289), pretty: true) }
}

@Test func currencyUsesOnePublicTableAndLocalCrossRates() throws {
    let table = try ExchangeRates(data: Data(#"[{"base":"USD","date":"2026-12-20","quote":"CNY","rate":7.2},{"base":"USD","date":"2026-12-19","quote":"EUR","rate":0.9},{"base":"USD","date":"2026-12-21","quote":"OTHER","rate":0.1}]"#.utf8))
    #expect(table.codes == ["CNY", "EUR", "USD"])
    let pair = try #require(table.convert("10.50", from: "EUR", to: "CNY"))
    #expect(pair.value == 84 && pair.dates == "2026-12-19 / 2026-12-20")
    #expect(table.convert("10oops", from: "USD", to: "EUR") == nil)
    #expect(table.convert("10", from: "USD", to: "JPY") == nil)
    #expect(throws: URLError.self) { try ExchangeRates(data: Data("[]".utf8)) }
}

@Test func chatUsesOnlyReviewedTextAndOneExplicitExchange() throws {
    let url = "https://example.org/v1/chat/completions"
    for invalid in ["http://example.org/v1", "https://user@example.org/v1", "https://example.org/v1?a=b", "https://example.org/v1#x"] {
        #expect(throws: ChatRequest.Problem.endpoint) { try ChatRequest(endpoint: invalid, model: "demo", key: "test", question: "hello") }
    }
    #expect(throws: ChatRequest.Problem.message) {
        try ChatRequest(endpoint: url, model: "demo", key: "test", question: String(repeating: "文", count: 4001))
    }
    let chat = try ChatRequest(endpoint: url, model: "demo", key: "fixture-only", question: "now", previous: ("before", "response"))
    #expect(chat.request.url?.absoluteString == url && chat.request.httpMethod == "POST")
    #expect(chat.request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only")
    let body = try #require(chat.request.httpBody)
    #expect(!chat.review.contains("fixture-only") && !String(decoding: body, as: UTF8.self).contains("fixture-only"))
    struct Body: Decodable { let messages: [ChatRequest.Message] }
    let messages = try JSONDecoder().decode(Body.self, from: body).messages
    #expect(messages.map(\.content) == ["before", "response", "now"])
    #expect(messages.allSatisfy { chat.review.contains($0.content) })
    #expect(try ChatRequest.answer(Data(#"{"choices":[{"message":{"role":"assistant","content":"done"}}]}"#.utf8)) == "done")
}

@MainActor @Test func disabledClipSourcesStayUnloadedAndRetainData() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let library = ClipLibrary(directory: f.root)
    let options = ClipOptions(recording: true)
    #expect(library.refresh(options, adding: Clip(text: "history")))
    #expect(library.save(Clip(text: "saved"), group: library.saved.groups[0].id) != nil)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    store.update { $0.clips = options; $0.setEnabled(false, for: .clipboard) }
    let snippets = ClipMonitor(store: store, board: board)
    snippets.start()
    #expect(snippets.stopped && snippets.library.history.isEmpty)
    #expect(snippets.library.rows(.all, search: "").map(\.text) == ["saved"])
    store.update { $0.setEnabled(true, for: .clipboard); $0.setEnabled(false, for: .snippets) }
    let history = ClipMonitor(store: store, board: board)
    history.start()
    defer { history.stop() }
    #expect(!store.value.clips.recording)
    #expect(history.library.rows(.all, search: "").map(\.text) == ["history"])
    #expect(!history.library.edit { $0.items = [] })
    let reloaded = ClipLibrary(directory: f.root)
    #expect(reloaded.saved.items.first?.text == "saved" && reloaded.history.first?.text == "history")
}

private struct TestMarket {
    let key = Curve25519.Signing.PrivateKey()
    let directory: URL

    @MainActor init(_ store: PreferenceStore) throws {
        directory = store.directory.appendingPathComponent("market")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store.plugins = PluginRegistry(store: store, source: MarketSource(key: key.publicKey.rawRepresentation, directory: directory))
    }
    func signed(_ value: some Encodable) throws -> SignedPluginData {
        let bytes = try JSONEncoder().encode(value)
        return SignedPluginData(payload: bytes, signature: try key.signature(for: bytes))
    }
    func package(version: Int = 1, id: String = "com.example.format", author: String = "Tester") throws -> PluginPackage {
        let command = PluginCommand(id: id, title: "格式化", symbol: "curlybraces", keywords: ["json", "format"], detail: "离线", author: author, version: version, network: false)
        let data = Data("non-executable test fixture \(version)".utf8)
        let entry = PluginRelease(schema: 1, architecture: PluginRelease.architecture, command: command, bytes: data.count, digest: Data(SHA256.hash(data: data)))
        return try PluginPackage(receipt: signed(entry), executable: data)
    }
    func catalog(_ revision: Int, releases: [PluginRelease], revoked: [Data] = []) throws {
        let catalog = PluginCatalog(revision: revision, releases: releases, revoked: revoked)
        try JSONEncoder().encode(signed(catalog)).write(to: directory.appendingPathComponent("catalog.json"))
    }
}

@MainActor @Test func defaultMarketPinsGitHubAndLoadsOnlySignedMetadata() throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let market = store.plugins
    let arch = PluginRelease.architecture
    #expect(market.source.directory?.absoluteString == "https://raw.githubusercontent.com/0x03b5/pimtap-plugins/main/\(arch)")
    #expect(market.source.key?.base64EncodedString() == "TEcynsBBCQYJuVGh+kz4S25U9a7aGdhdwDLONAjypPk=")
    let catalog = try #require(market.catalog)
    for id in ["org.pimtap.chat", "org.pimtap.currency", "org.pimtap.json"] {
        #expect(catalog.releases.contains { $0.command.id == id && $0.command.version >= 2 })
    }
    #expect(market.problem == nil && market.active.isEmpty && market.installed.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("Plugins.noindex").path))
}

@Test func bothMarketSnapshotsHaveVerifiedMatchingArchitecture() throws {
    let source = MarketSource.github
    let directory = try #require(source.snapshot?.deletingLastPathComponent())
    for arch in ["arm64", "x86_64"] {
        let data = try Data(contentsOf: directory.appendingPathComponent(arch + ".json"))
        let signed = try JSONDecoder().decode(SignedPluginData.self, from: data)
        let catalog = try signed.verified(PluginCatalog.self, key: source.key)
        #expect(catalog.releases.allSatisfy { $0.architecture == arch && $0.digest.count == 32 && $0.command.valid })
        let ids = Set(catalog.releases.map { $0.command.id })
        #expect(ids.isSuperset(of: ["org.pimtap.chat", "org.pimtap.json", "org.pimtap.currency"]))
        if arch != PluginRelease.architecture { #expect(throws: PluginError.incompatible) { try catalog.validate() } }
    }
}

#if arch(arm64)
// Explicit release check. Regular test runs stay offline. No downloaded code is executed.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PIMTAP_TEST_GITHUB_MARKET"] == "1"))
func githubMarketUpgradeFromFirstRelease() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let market = store.plugins
    let snapshot = try #require(market.catalog)
    try await market.refresh()
    let catalog = try #require(market.catalog)
    #expect(catalog.revision >= snapshot.revision)
    for id in ["org.pimtap.chat", "org.pimtap.json", "org.pimtap.currency"] {
        let data = try await market.source.fetch(id + "-1-arm64.pimtapplugin", limit: PluginRegistry.packageLimit)
        try market.install(PropertyListDecoder().decode(PluginPackage.self, from: data))
        let first = try #require(market.installed[id])
        #expect(first.command.version == 1)
        let target = try #require(market.update(for: first))
        try await market.download(target)
        #expect(target.command.version >= 2 && market.installed[id] == target && market.active.isEmpty)
        try target.verifyCode(at: market.executable(for: target))
        try market.remove(target)
        try await market.download(target)
        try market.setEnabled(true, for: target)
        #expect(market.match(Query(target.command.keywords[0]))?.item.object == .plugin(target.command))
        try market.remove(target)
    }
}
#endif

@MainActor @Test func nestedDevelopmentBuildUsesOnlyMatchingMarket() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let products = f.root.appendingPathComponent("build", isDirectory: true)
    let app = products.appendingPathComponent("Preview/PimTap.app", isDirectory: true)
    let shared = products.appendingPathComponent("PluginMarket", isDirectory: true)
    let adjacent = app.deletingLastPathComponent().appendingPathComponent("PluginMarket", isDirectory: true)
    let snapshot = app.appendingPathComponent("PluginCatalog.json")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let store = PreferenceStore(directory: f.root)
    let signer = try TestMarket(store)
    let package = try signer.package()
    let key = signer.key.publicKey.rawRepresentation
    let release = try package.validated(key: key)
    try signer.catalog(1, releases: [release])
    try FileManager.default.moveItem(at: signer.directory, to: shared)
    try FileManager.default.copyItem(at: shared.appendingPathComponent("catalog.json"), to: snapshot)
    func source() -> MarketSource {
        MarketSource(key: key, directory: MarketSource.localDirectory(for: app, snapshot: snapshot), snapshot: snapshot)
    }
    #expect(source().directory == shared)
    let market = PluginRegistry(store: store, source: source())
    await #expect(throws: PluginError.missing) { try await market.download(release) }
    try PropertyListEncoder().encode(package).write(to: shared.appendingPathComponent(release.filename))
    try await market.download(release)
    #expect(market.installed[release.command.id] == release && market.active.isEmpty)
    try Data("different".utf8).write(to: shared.appendingPathComponent("catalog.json"))
    #expect(source().directory == adjacent)
    try Data(contentsOf: snapshot).write(to: shared.appendingPathComponent("catalog.json"))
    try FileManager.default.createDirectory(at: adjacent, withIntermediateDirectories: true)
    #expect(source().directory == adjacent)
}

@MainActor @Test func authenticatedCatalogAndVerifiedInstallation() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let fixture = try TestMarket(store)
    let market = store.plugins
    let package = try fixture.package()
    let release = try package.validated(key: market.source.key)
    try fixture.catalog(10, releases: [release])
    try await market.refresh()
    let catalogURL = fixture.directory.appendingPathComponent("catalog.json")
    let fake = SignedPluginData(payload: Data(), signature: Data(repeating: 0, count: 64))
    try JSONEncoder().encode(fake).write(to: catalogURL)
    await #expect(throws: PluginError.untrusted) { try await market.refresh() }
    #expect(market.catalog?.releases == [release])
    try fixture.catalog(9, releases: [])
    await #expect(throws: PluginError.stale) { try await market.refresh() }
    let url = fixture.directory.appendingPathComponent(release.filename)
    let altered = PluginPackage(receipt: package.receipt, executable: Data("wrong".utf8))
    try PropertyListEncoder().encode(altered).write(to: url)
    await #expect(throws: PluginError.damaged) { try await market.download(release) }
    #expect(market.installed.isEmpty)
    try PropertyListEncoder().encode(package).write(to: url)
    try await market.download(release)
    #expect(market.active.isEmpty)
    try market.setEnabled(true, for: release)
    let binary = try market.executable(for: release)
    #expect(throws: PluginError.damaged) { try release.verifyCode(at: binary) }
    let reloaded = PreferenceStore(directory: f.root)
    reloaded.plugins = PluginRegistry(store: reloaded, source: market.source)
    #expect(reloaded.plugins.active == [release.command])
    #expect(throws: PluginError.conflict) { try market.install(fixture.package(version: 2, author: "Another")) }
    #expect(throws: PluginError.conflict) { try market.install(fixture.package(id: "com.example.duplicate")) }
    #expect(throws: PluginError.malformed) { try market.install(fixture.package(id: "../invalid")) }
    try Data("replaced".utf8).write(to: binary)
    #expect(throws: PluginError.damaged) { try market.executable(for: release) }
    let update = try fixture.package(version: 2)
    let next = try update.validated(key: market.source.key)
    #expect(market.update(for: release) == nil)
    try fixture.catalog(11, releases: [next])
    try await market.refresh()
    #expect(market.update(for: release) == next)
    try market.install(update)
    #expect(market.active.isEmpty && !FileManager.default.fileExists(atPath: binary.path))
    #expect(market.update(for: next) == nil)
    try market.setEnabled(true, for: next)
    #expect(throws: PluginError.stale) { try market.install(package) }
    try fixture.catalog(12, releases: [], revoked: [next.digest])
    try await market.refresh()
    #expect(market.active.isEmpty)
    #expect(throws: PluginError.revoked) { try market.setEnabled(true, for: next) }
    try market.remove(next)
    #expect(market.installed.isEmpty && store.value.pluginReceipts == nil)
}

@MainActor @Test func inboxOnlyImportsCertifiedNewPackagesWhenEnabled() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let signer = try TestMarket(store)
    let market = store.plugins
    try market.prepareInbox()
    let url = market.inbox.appendingPathComponent("fixture.pimtapplugin")
    let package = try signer.package()
    try PropertyListEncoder().encode(package).write(to: url)
    await market.scanInbox()
    #expect(market.installed.isEmpty)
    store.update { $0.pluginAutoImport = true }
    let other = Curve25519.Signing.PrivateKey()
    let forged = try PluginPackage(receipt: SignedPluginData(payload: package.receipt.payload, signature: other.signature(for: package.receipt.payload)), executable: package.executable)
    try PropertyListEncoder().encode(forged).write(to: url)
    await market.scanInbox()
    #expect(market.installed.isEmpty)
    try PropertyListEncoder().encode(package).write(to: url)
    await market.scanInbox()
    let installed = try #require(market.installed.values.first)
    #expect(market.active.isEmpty && !FileManager.default.fileExists(atPath: url.path))
    try market.setEnabled(true, for: installed)
    try PropertyListEncoder().encode(signer.package(version: 2)).write(to: url)
    await market.scanInbox()
    #expect(market.active == [installed.command])
    let link = market.inbox.appendingPathComponent("link.pimtapplugin")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
    #expect(throws: PluginError.malformed) { try market.localPackage(link) }
}

private actor MockPluginServer {
    let files: [String: Data]
    private(set) var requests: [String] = []
    init(_ files: [String: Data]) { self.files = files }
    func respond(_ request: URLRequest, limit: Int) throws -> Data {
        guard let url = request.url?.absoluteString, let bytes = files[url], bytes.count <= limit else {
            throw PluginError.missing
        }
        requests.append(url)
        return bytes
    }
}

@MainActor @Test func marketFetchesOnlyRequestedFilesOverHTTPS() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let fixture = try TestMarket(store)
    let key = fixture.key.publicKey.rawRepresentation
    let package = try fixture.package()
    let release = try package.validated(key: key)
    let catalog = try fixture.signed(PluginCatalog(revision: 19, releases: [release], revoked: []))
    let base = "https://example.invalid/plugins/arm64/"
    let server = try MockPluginServer([base + "catalog.json": JSONEncoder().encode(catalog),
                                       base + release.filename: PropertyListEncoder().encode(package)])
    var source = MarketSource(key: key, directory: URL(string: base))
    source.request = { try await server.respond($0, limit: $1) }
    let registry = PluginRegistry(store: store, source: source)
    store.plugins = registry
    #expect(registry.match(Query("private words")) == nil)
    #expect(await server.requests.isEmpty)
    try await registry.refresh()
    #expect(registry.installed.isEmpty)
    #expect(await server.requests == [base + "catalog.json"])
    try await registry.download(release)
    #expect(registry.installed.count == 1 && registry.active.isEmpty)
    for address in ["http://example.invalid", "https://user@example.invalid", "https://example.invalid?a=1", "https://example.invalid#test"] {
        source = MarketSource(key: key, directory: URL(string: address))
        source.request = { try await server.respond($0, limit: $1) }
        await #expect(throws: PluginError.unavailable) { try await source.fetch("catalog.json", limit: 1024) }
    }
    #expect(await server.requests == [base + "catalog.json", base + release.filename])
}

@MainActor @Test func inboxWatcherInstallsOnArrivalAndStopsOnRequest() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    let fixture = try TestMarket(store)
    let market = store.plugins
    store.update { $0.pluginAutoImport = true }
    try market.watchInbox(true)
    defer { try? market.watchInbox(false) }
    // Allow the initial scan to finish before delivering the package.
    try await Task.sleep(for: .milliseconds(850))
    let url = market.inbox.appendingPathComponent("incoming.pimtapplugin")
    let bytes = try PropertyListEncoder().encode(fixture.package())
    try bytes.write(to: url, options: .atomic)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while market.installed.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    let installed = try #require(market.installed.values.first)
    #expect(market.active.isEmpty && !FileManager.default.fileExists(atPath: url.path))
    try market.watchInbox(false)
    try market.remove(installed)
    try bytes.write(to: url, options: .atomic)
    try await Task.sleep(for: .milliseconds(850))
    #expect(market.installed.isEmpty && FileManager.default.fileExists(atPath: url.path))
}

@Test func quickChatRequiresImageOptInAndReviewsOnlyCurrentImage() throws {
    let url = "https://example.invalid/v1/chat/completions"
    let bytes = Data("fixture image".utf8)
    #expect(throws: ChatRequest.Problem.imageUnsupported) {
        try ChatRequest(endpoint: url, model: "demo", key: "test", question: "hello", imagePNG: bytes)
    }
    let request = try ChatRequest(endpoint: url, model: "demo", key: "fixture-only", question: "", previous: ("old", "reply"),
                                  multimodal: true, imagePNG: bytes)
    typealias Object = [String: Any]
    let data = try #require(request.request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? Object)
    let messages = try #require(body["messages"] as? [Object])
    #expect(messages.first?["content"] as? String == "old")
    let parts = try #require(messages.last?["content"] as? [Object])
    #expect(parts.count == 1 && parts.first?["type"] as? String == "image_url")
    #expect((parts.first?["image_url"] as? Object)?["url"] as? String == "data:image/png;base64," + bytes.base64EncodedString())
    #expect(!request.review.contains("fixture-only") && !request.review.contains("base64"))
}
