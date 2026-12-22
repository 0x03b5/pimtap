import Darwin
import Foundation
import Testing
@testable import PimTapKit

private struct TabFixture {
    static func connect(to socketURL: URL, profile: UUID) throws -> LocalPipe {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let channel = LocalPipe(fd)
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let status = LocalPipe.address(socketURL) { Darwin.connect(fd, $0, $1) }
        try #require(status == 0)
        try #require(channel.sameExecutable())
        try #require(LocalPipe.write(Data(Browser.chrome.rawValue.utf8), to: fd))
        let request = try receive(channel)
        try #require(request.kind == "hello")
        channel.send(BrowserMessage(kind: "hello", request: request.request, profile: profile, name: "工作", ok: true))
        return channel
    }
    static func receive(_ channel: LocalPipe) throws -> BrowserMessage {
        let data = try #require(LocalPipe.read(channel.fd))
        return try JSONDecoder().decode(BrowserMessage.self, from: data)
    }
}

@MainActor @Test func localBridgeFramingConsentAndIdentity() async throws {
    let scratch = URL(fileURLWithPath: "/private/tmp/PimTapTest-" + UUID().uuidString, isDirectory: true)
    let url = scratch.appendingPathComponent("fixture.sock")
    let bridge = TabBridge(location: url)
    defer { bridge.stop(); try? FileManager.default.removeItem(at: scratch) }
    var rows = [Item]()
    bridge.didChange = { rows = $0 }
    bridge.configure([.safari: .direct, .edge: .off])
    #expect(!bridge.connected)
    bridge.configure([.chrome: .scope])
    try #require(bridge.connected)
    let profile = UUID()
    let pipe = try await Task.detached { try TabFixture.connect(to: url, profile: profile) }.value
    defer { pipe.stop() }
    let until = ContinuousClock.now.advanced(by: .seconds(2))
    while bridge.count(.chrome) == 0 && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
    try #require(bridge.count(.chrome) == 1)
    #expect(rows.isEmpty)
    bridge.request([.chrome])
    let list = try await Task.detached { try TabFixture.receive(pipe) }.value
    try #require(list.kind == "list")
    let pages = [BrowserMessage.Page(number: 21, window: 8, title: "评审", url: "https://example.org/r#notes"),
                 BrowserMessage.Page(number: 31, window: 9, title: "评审", url: "https://example.org/r#notes"),
                 BrowserMessage.Page(number: 51, window: 8, title: "跳过", url: "javascript:alert(0)")]
    pipe.send(BrowserMessage(kind: "list", request: UUID(), tabs: pages, ok: true))
    try await Task.sleep(for: .milliseconds(20))
    #expect(rows.isEmpty)
    pipe.send(BrowserMessage(kind: "list", request: list.request, tabs: pages, ok: true))
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    while rows.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    try #require(rows.count == 2 && rows[0].id != rows[1].id)
    guard case let .tab(tab) = rows[0].object else { Issue.record("missing tab"); return }
    let check = Task.detached {
        let message = try TabFixture.receive(pipe)
        #expect(message.number == tab.number)
        #expect(message.window == tab.window)
        #expect(message.url == tab.address.original)
        #expect(message.kind == "activate" && message.session == tab.session)
        pipe.send(BrowserMessage(kind: "activate", request: message.request, ok: true))
    }
    #expect(await bridge.perform(tab, activate: true))
    try await check.value
    pipe.send(BrowserMessage(kind: "invalidate", session: tab.session, number: tab.number))
    let end = ContinuousClock.now.advanced(by: .seconds(1))
    while rows.count == 2 && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
    #expect(rows.count == 1)
    #expect(await bridge.perform(tab, activate: true) == false)
    bridge.request([])
    #expect(rows.isEmpty)
    bridge.configure([:])
    #expect(!bridge.connected && !FileManager.default.fileExists(atPath: url.path))
}

@MainActor @Test func overlappingTabInvalidationRequiresOneFreshSnapshot() async throws {
    let scratch = URL(fileURLWithPath: "/private/tmp/PimTapTest-" + UUID().uuidString, isDirectory: true)
    let url = scratch.appendingPathComponent("fixture.sock")
    let bridge = TabBridge(location: url)
    defer { bridge.stop(); try? FileManager.default.removeItem(at: scratch) }
    var snapshots = [[String]]()
    bridge.didChange = { snapshots.append($0.map(\.title).sorted()) }
    bridge.configure([.chrome: .direct])
    bridge.request([.chrome])
    let pipe = try await Task.detached { try TabFixture.connect(to: url, profile: UUID()) }.value
    defer { pipe.stop() }
    func nextList() async throws -> BrowserMessage {
        let list = try await Task.detached { try TabFixture.receive(pipe) }.value
        try #require(list.kind == "list" && list.request != nil && list.session != nil)
        return list
    }
    func settle() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while bridge.isRefreshing && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(!bridge.isRefreshing && bridge.count(.chrome) == 1)
    }
    let address = "https://example.org/review"
    let stale = BrowserMessage.Page(number: 42, window: 8, title: "stale", url: address)
    let fresh = BrowserMessage.Page(number: 42, window: 8, title: "fresh", url: address)
    let other = BrowserMessage.Page(number: 77, window: 9, title: "other", url: address)
    func conflict(_ list: BrowserMessage) {
        // A load notification can be queued before the browser takes the snapshot,
        // or a navigation can invalidate that snapshot before the native reply.
        pipe.send(BrowserMessage(kind: "invalidate", session: list.session, number: stale.number))
        pipe.send(BrowserMessage(kind: "list", request: list.request, tabs: [stale, other], ok: true))
    }
    let first = try await nextList()
    conflict(first)
    let check = try await nextList()
    #expect(check.request != first.request && check.session == first.session)
    #expect(bridge.isRefreshing && snapshots.isEmpty)
    pipe.send(BrowserMessage(kind: "list", request: first.request, tabs: [stale], ok: true))
    pipe.send(BrowserMessage(kind: "list", request: check.request, tabs: [fresh, other], ok: true))
    try await settle()
    #expect(snapshots == [["fresh", "other"]] && !bridge.partial)

    // An unstable tab cannot keep the panel waiting forever or re-enter as stale.
    bridge.request([.chrome], force: true)
    conflict(try await nextList())
    conflict(try await nextList())
    try await settle()
    #expect(snapshots.last == ["other"] && bridge.partial)
    #expect(!snapshots.joined().contains("stale"))

    // Revocation during the recheck drops its late reply, even after a new demand.
    bridge.request([.chrome], force: true)
    conflict(try await nextList())
    let revoked = try await nextList()
    bridge.request([])
    #expect(snapshots.last == [] && !bridge.isRefreshing && !bridge.partial)
    bridge.request([.chrome])
    let active = try await nextList()
    pipe.send(BrowserMessage(kind: "list", request: revoked.request, tabs: [stale], ok: true))
    pipe.send(BrowserMessage(kind: "invalidate", session: active.session, number: stale.number))
    pipe.send(BrowserMessage(kind: "list", request: active.request, tabs: [other], ok: true))
    try await settle()
    #expect(snapshots.last == ["other"] && !bridge.partial)
    #expect(!snapshots.joined().contains("stale"))
}

@Test func setupOnlyChangesChosenFixture() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    defer { try? manager.removeItem(at: root) }
    let fixture = BrowserSetup(support: root, executable: resources.appendingPathComponent("fake"), resources: resources)
    try fixture.install(.edge)
    try fixture.install(.edge)
    #expect(!fixture.installed(.chrome))
    #expect(fixture.installed(.edge))
    #expect(throws: BrowserSetup.SetupError.unavailable) { try fixture.install(.safari) }
    try fixture.remove(.edge)
    #expect(!fixture.installed(.edge))
    let manifest = try fixture.manifest(.edge)
    try Data("unrelated".utf8).write(to: manifest)
    #expect(throws: BrowserSetup.SetupError.unrelated) { try fixture.install(.edge) }
    #expect(throws: BrowserSetup.SetupError.unrelated) { try fixture.remove(.edge) }
}

@Test func extensionSetupPreservesUnrelatedFilesAndRedirectedFolders() throws {
    let f = try Fixture()
    defer { f.remove() }
    let manager = FileManager.default
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let setup = BrowserSetup(support: f.root, executable: f.root.appendingPathComponent("PimTap"), resources: resources)
    let script = try f.file("PimTap/Bridge/worker.js", text: "keep")
    #expect(throws: BrowserSetup.SetupError.unrelated) { try setup.install(.chrome) }
    #expect(try String(contentsOf: script, encoding: .utf8) == "keep")
    #expect(!setup.installed(.chrome))
    try f.file("PimTap/Bridge/manifest.json", text: #"{"key":"foreign"}"#)
    #expect(throws: BrowserSetup.SetupError.unrelated) { try setup.install(.chrome) }
    #expect(try String(contentsOf: script, encoding: .utf8) == "keep")
    try manager.removeItem(at: setup.extensionFolder)
    let parent = try setup.manifest(.edge).deletingLastPathComponent()
    let other = try f.folder("Other").url
    try manager.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
    try manager.createSymbolicLink(at: parent, withDestinationURL: other)
    #expect(throws: BrowserSetup.SetupError.unavailable) { try setup.install(.edge) }
    #expect(try manager.contentsOfDirectory(atPath: other.path).isEmpty)
    let host = try setup.manifest(.chrome)
    try manager.createDirectory(at: host.deletingLastPathComponent(), withIntermediateDirectories: true)
    try manager.createSymbolicLink(atPath: host.path, withDestinationPath: "missing")
    #expect(throws: BrowserSetup.SetupError.unrelated) { try setup.install(.chrome) }
    #expect(try manager.destinationOfSymbolicLink(atPath: host.path) == "missing")
}
