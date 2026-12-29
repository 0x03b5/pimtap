import AppKit
import Foundation
import Testing
@testable import PimTapKit

@MainActor private func waitUntil(_ condition: @escaping @MainActor () -> Bool, timeoutMs: Int = 2000) async -> Bool {
    let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

@MainActor @Test func appLaunchDismissesImmediatelyBeforeWorkspaceCompletes() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.recentEnabled = true }
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    let controller = PimTapController(store: store, projects: ProjectCatalog(home: f.root), faviconSupport: f.root)
    defer { controller.dismiss(restore: false) }
    controller.session.applications = [finder]
    controller.session.indexing = false

    var launchURL: URL?
    var launchContinuation: CheckedContinuation<NSRunningApplication, any Error>?
    controller.openApplication = { url in
        launchURL = url
        return try await withCheckedThrowingContinuation { continuation in
            launchContinuation = continuation
        }
    }

    var launchedApps: [NSRunningApplication] = []
    var openedItems: [String] = []
    var notices: [String] = []
    controller.didLaunch = { launchedApps.append($0) }
    controller.onOpen = { item, _ in openedItems.append(item.id) }
    controller.notifyAfterDismiss = { notices.append($0) }

    controller.hasSession = true
    controller.session.start()
    controller.session.type("finder")
    #expect(controller.selected?.id == finder.id)

    controller.runDefault()

    // Panel dismisses immediately after local validation without waiting for openApplication to finish.
    let dismissed = await waitUntil { !controller.hasSession && launchContinuation != nil }
    #expect(dismissed)
    #expect(!controller.executing)
    #expect(launchURL == AppCatalog.finder)
    // Usage recording waits until the launch succeeds.
    #expect(launchedApps.isEmpty && openedItems.isEmpty && store.value.recents.isEmpty)

    launchContinuation?.resume(returning: NSRunningApplication.current)
    let recorded = await waitUntil { launchedApps.count == 1 && openedItems == [finder.id] }
    #expect(recorded)
    #expect(store.value.recents.map(\.id) == [finder.id])
    #expect(notices.isEmpty)
}

@MainActor @Test func appLaunchFailureAfterDismissNotifiesWithoutRecordingUsage() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.recentEnabled = true }
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    let controller = PimTapController(store: store, projects: ProjectCatalog(home: f.root), faviconSupport: f.root)
    defer { controller.dismiss(restore: false) }
    controller.session.applications = [finder]
    controller.session.indexing = false

    var launchContinuation: CheckedContinuation<NSRunningApplication, any Error>?
    controller.openApplication = { _ in
        try await withCheckedThrowingContinuation { continuation in
            launchContinuation = continuation
        }
    }

    var opened = false
    var notices: [String] = []
    controller.onOpen = { _, _ in opened = true }
    controller.notifyAfterDismiss = { notices.append($0) }

    controller.hasSession = true
    controller.session.start()
    controller.session.type("finder")
    controller.runDefault()

    let dismissed = await waitUntil { !controller.hasSession && launchContinuation != nil }
    #expect(dismissed)

    launchContinuation?.resume(throwing: CocoaError(.fileReadNoPermission))
    let notified = await waitUntil { notices.count == 1 }
    #expect(notified)
    #expect(notices.first == L.text("execution.appOpenFailed", finder.title))
    #expect(!opened && store.value.recents.isEmpty)
}

@MainActor @Test func appLaunchPreservesPrivateSessionAcrossImmediateDismiss() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.recentEnabled = true }
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    let controller = PimTapController(store: store, projects: ProjectCatalog(home: f.root), faviconSupport: f.root)
    defer { controller.dismiss(restore: false) }
    controller.session.applications = [finder]
    controller.session.indexing = false

    var privateSession = true
    controller.isPrivateSession = { privateSession }
    controller.onEnd = { privateSession = false }

    var launchContinuation: CheckedContinuation<NSRunningApplication, any Error>?
    controller.openApplication = { _ in
        try await withCheckedThrowingContinuation { continuation in
            launchContinuation = continuation
        }
    }

    var launchedCount = 0
    var openedCount = 0
    controller.didLaunch = { _ in launchedCount += 1 }
    controller.onOpen = { _, _ in openedCount += 1 }

    controller.hasSession = true
    controller.session.start()
    controller.session.type("finder")
    controller.runDefault()

    // Dismissing triggers onEnd which resets privateSession before openApplication finishes.
    let dismissed = await waitUntil { !controller.hasSession && !privateSession && launchContinuation != nil }
    #expect(dismissed)

    launchContinuation?.resume(returning: NSRunningApplication.current)
    let finished = await waitUntil { launchedCount == 1 }
    #expect(finished)
    #expect(openedCount == 0)
}

@MainActor @Test func appLaunchKeepsPanelOpenWhenValidationFails() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let appURL = f.root.appendingPathComponent("Gone.app", isDirectory: true)
    let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.pimtap.fixture.gone</string></dict></plist>
    """
    try plist.write(to: contents.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

    let store = PreferenceStore(directory: f.root)
    let app = try #require(AppCatalog.application(at: appURL))
    let controller = PimTapController(store: store, projects: ProjectCatalog(home: f.root), faviconSupport: f.root)
    defer { controller.dismiss(restore: false) }
    controller.session.applications = [app]
    controller.session.indexing = false

    var launchCalled = false
    controller.openApplication = { _ in
        launchCalled = true
        return NSRunningApplication.current
    }

    controller.hasSession = true
    controller.session.start()
    controller.session.type("Gone")
    #expect(controller.selected?.id == app.id)

    // Remove the bundle before launching so revalidation catches it.
    try FileManager.default.removeItem(at: appURL)
    controller.runDefault()

    let done = await waitUntil { !controller.executing && controller.view.toast.stringValue == L.text("execution.targetChangedOrUnavailablePress") }
    #expect(done)
    #expect(controller.hasSession)
    #expect(!launchCalled)
}

@MainActor @Test func pinnedAppLaunchUpdatesPinnedNoticeOnFailure() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let store = PreferenceStore(directory: f.root)
    store.update { $0.recentEnabled = true }
    let finder = try #require(AppCatalog.application(at: AppCatalog.finder))
    let controller = PimTapController(store: store, projects: ProjectCatalog(home: f.root), faviconSupport: f.root)
    defer { controller.dismiss(restore: false) }
    controller.session.applications = [finder]
    controller.session.indexing = false
    controller.pinned = true

    var launchContinuation: CheckedContinuation<NSRunningApplication, any Error>?
    controller.openApplication = { _ in
        try await withCheckedThrowingContinuation { continuation in
            launchContinuation = continuation
        }
    }

    var receipts: [String] = []
    controller.notifyAfterDismiss = { receipts.append($0) }

    controller.hasSession = true
    controller.session.start()
    controller.session.type("finder")
    controller.runDefault()

    let started = await waitUntil { !controller.executing && launchContinuation != nil }
    #expect(started)
    #expect(controller.hasSession)
    #expect(controller.view.toast.stringValue == L.text("execution.openedPinned"))

    launchContinuation?.resume(throwing: CocoaError(.fileNoSuchFile))
    let updated = await waitUntil { controller.view.toast.stringValue == L.text("execution.appOpenFailed", finder.title) }
    #expect(updated)
    #expect(receipts.isEmpty)
}
