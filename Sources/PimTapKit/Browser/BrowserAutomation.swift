import AppKit

/// Tab IDs belong to one running browser process. Keep them stable across refreshes.
@MainActor
final class BrowserAutomation {
    private struct Source: Hashable, Sendable {
        let browser: Browser
        let bookmarks: Bool
    }
    private struct Process {
        let app: NSRunningApplication
        let session = UUID()
    }
    private struct Snapshot: Sendable {
        var items: [Item] = []
        var partial = false
        var status: String
        var failure: DiagnosticLog.Event?
    }

    typealias Read = @Sendable (pid_t, Browser, UUID, Bool) throws -> (items: [Item], partial: Bool)
    private let readNative: Read
    private let running: (Browser) -> NSRunningApplication?
    private let legacy: TabBridge
    private let setup: BrowserSetup?
    private var processes = [Browser: Process]()
    private var snapshots = [Source: Snapshot]()
    private var reads = [Source: Task<Snapshot, Never>]()
    private var tokens = [Source: UUID]()
    private var statuses = [Source: String]()
    private var checking = Set<Browser>()
    private var demand = Set<Browser>()
    private var enabled = Set<Browser>()
    private var bookmarkDemand = Set<Browser>()
    private var automatic = Set<Browser>()
    private var legacyItems = [Item]()
    var didChange: (([Item], [Item]) -> Void)?
    var statusChanged: (() -> Void)?
    var accessIssue: ((String) -> Void)?
    var diagnostics: DiagnosticLog?
    var isRefreshing: Bool { !reads.isEmpty || legacy.isRefreshing }
    var partial: Bool { legacy.partial || snapshots.values.contains(where: \.partial) }

    init(legacy: TabBridge = TabBridge(), setup: BrowserSetup? = .bundled,
         running: @escaping (Browser) -> NSRunningApplication? = { browser in
             NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).first { !$0.isTerminated && $0.isFinishedLaunching }
         }, readNative: @escaping Read = { pid, browser, session, bookmarks in
             let events = ChromiumEvents(pid: pid)
             try events.authorize()
             return try bookmarks ? events.bookmarks(browser: browser, session: session) : events.snapshot(browser: browser, session: session)
         }) {
        self.legacy = legacy
        self.setup = setup
        self.running = running
        self.readNative = readNative
        legacy.didChange = { [weak self] items in
            self?.legacyItems = items
            self?.publish()
        }
        legacy.statusChanged = { [weak self] in
            guard let self else { return }
            request(demand, bookmarks: bookmarkDemand)
            statusChanged?()
        }
    }

    func configure(_ preferences: Preferences) {
        let visibility = preferences.tabs
        automatic = Set(Browser.allCases.filter(preferences.discoversBookmarks))
        enabled = Set(visibility.compactMap { $0.value != .off && $0.key != .safari ? $0.key : nil })
        // Only listen for an existing installation. New users need no host,
        // extension folder or browser-side configuration.
        legacy.configure(visibility.filter { enabled.contains($0.key) && setup?.installed($0.key) == true })
        statuses = statuses.filter { ($0.key.bookmarks ? automatic : enabled).contains($0.key.browser) }
        processes = processes.filter { enabled.contains($0.key) || automatic.contains($0.key) }
        request(demand, bookmarks: bookmarkDemand)
    }

    func stop() {
        enabled = []
        automatic = []
        request([])
        legacy.stop()
        processes = [:]
        statuses = [:]
    }

    func bookmarkSummary(_ browser: Browser) -> String {
        guard running(browser) != nil else { return L.text("browserAutomation.openToSearchBookmarksUsing", browser.rawValue) }
        return statuses[Source(browser: browser, bookmarks: true)] ?? L.text("browserAutomation.searchWillAlsoCheckThe")
    }

    func summary(_ browser: Browser) -> String {
        guard enabled.contains(browser) else { return "" }
        let count = legacy.count(browser)
        if count > 0 { return legacy.partial ? L.text("browserAutomation.someTabsOnly", count) : L.text("browserAutomation.connectedTabProfiles", count) }
        guard running(browser) != nil else { return L.text("browserAutomation.openToSearchItsTabs", browser.rawValue) }
        if checking.contains(browser) { return L.text("browserAutomation.checkingAutomationAccess") }
        return statuses[Source(browser: browser, bookmarks: false)] ?? L.text("browserAutomation.allowPimtapToControlWhen", browser.rawValue)
    }

    func checkAccess(_ browser: Browser) {
        guard enabled.contains(browser) || automatic.contains(browser) else { return }
        guard let app = running(browser) else { statusChanged?(); return }
        guard checking.insert(browser).inserted else { return }
        let pid = app.processIdentifier
        statusChanged?()
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ChromiumEvents(pid: pid).authorize() }
            }.value
            guard let self else { return }
            checking.remove(browser)
            guard enabled.contains(browser) || automatic.contains(browser), !app.isTerminated else { statusChanged?(); return }
            let source = Source(browser: browser, bookmarks: !enabled.contains(browser))
            switch result {
            case .success: statuses[source] = L.text("browserAutomation.automationAccessGranted")
            case .failure(ChromiumEvents.Failure.denied):
                diagnostics?.record(.browserAccessDenied)
                statuses[source] = Self.denied(browser)
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            case .failure: statuses[source] = L.text("browserAutomation.canTCheckAutomationAccess")
            }
            statusChanged?()
        }
    }

    private nonisolated static func denied(_ browser: Browser) -> String {
        L.text("browserAutomation.inSystemSettingsPrivacySecurity", browser.rawValue)
    }

    func request(_ browsers: Set<Browser>, bookmarks: Set<Browser> = [], force: Bool = false) {
        demand = browsers.intersection(enabled)
        bookmarkDemand = bookmarks.intersection(automatic)
        let connected = demand.filter { legacy.count($0) > 0 }
        let native = demand.subtracting(connected).map { Source(browser: $0, bookmarks: false) } +
                     bookmarkDemand.map { Source(browser: $0, bookmarks: true) }
        var changed = false
        for source in Set(tokens.keys).subtracting(native) {
            reads.removeValue(forKey: source)?.cancel()
            tokens[source] = nil
            snapshots[source] = nil
            changed = true
        }
        for source in native where force || tokens[source] == nil {
            changed = true
            read(source)
        }
        legacy.request(connected, force: force)
        if changed { publish() }
    }

    private func read(_ source: Source) {
        let browser = source.browser
        reads.removeValue(forKey: source)?.cancel()
        let token = UUID()
        tokens[source] = token
        guard let app = running(browser) else {
            processes[browser] = nil
            statuses[source] = nil
            snapshots[source] = nil
            return
        }
        if processes[browser]?.app != app { processes[browser] = Process(app: app) }
        guard let process = processes[browser] else { return }
        let pid = app.processIdentifier, session = process.session
        // Prioritize tabs, and avoid presenting two consent requests together.
        let first = source.bookmarks ? reads[Source(browser: browser, bookmarks: false)] : nil
        let job = Task.detached(priority: .userInitiated) { [readNative] () -> Snapshot in
            do {
                _ = await first?.value
                try Task.checkCancellation()
                let result = try readNative(pid, browser, session, source.bookmarks)
                if source.bookmarks && result.items.isEmpty {
                    let message = result.partial ? L.text("browserAutomation.someBookmarksCouldnTBe") : L.text("browserAutomation.automationReturnedNoWebBookmarks")
                    return Snapshot(partial: result.partial, status: message)
                }
                let status: String
                if source.bookmarks {
                    status = result.partial ? L.text("browserAutomation.partialBookmarks", result.items.count) :
                        L.text("browserAutomation.bookmarksReadFromBrowser", result.items.count)
                } else {
                    status = result.partial ? L.text("browserAutomation.partialTabs") : L.text("browserAutomation.accessGrantedToTabsIn")
                }
                return Snapshot(items: result.items, partial: result.partial, status: status)
            } catch ChromiumEvents.Failure.denied {
                return Snapshot(partial: true, status: Self.denied(browser), failure: .browserAccessDenied)
            } catch {
                let category = source.bookmarks ? L.text("browserAutomation.bookmarks") : L.text("browserAutomation.tabs")
                return Snapshot(partial: true, status: L.text("browserAutomation.canTReadInPress", browser.rawValue, category), failure: .browserReadFailed)
            }
        }
        reads[source] = job
        Task { [weak self] in
            let snapshot = await job.value
            guard let self, tokens[source] == token, !job.isCancelled else { return }
            reads[source] = nil
            let current = running(browser) == app && processes[browser]?.session == session
            if current, let failure = snapshot.failure { diagnostics?.record(failure, kind: source.bookmarks ? .bookmark : .tab) }
            snapshots[source] = current ? snapshot : nil
            let warn = current && snapshot.partial && snapshot.items.isEmpty && statuses[source] != snapshot.status
            statuses[source] = current ? snapshot.status : nil
            publish()
            if warn { accessIssue?(snapshot.status) }
            statusChanged?()
        }
    }

    func applicationsChanged() {
        for browser in enabled.union(automatic) where processes[browser]?.app != running(browser) {
            processes[browser] = nil
            statuses = statuses.filter { $0.key.browser != browser }
            if demand.contains(browser) || bookmarkDemand.contains(browser) {
                request(demand, bookmarks: bookmarkDemand, force: true)
                break
            }
        }
        statusChanged?()
    }

    private func publish() {
        let tabs = snapshots.filter { !$0.key.bookmarks }.values.flatMap(\.items).sorted { $0.id < $1.id }
        let marks = snapshots.filter { $0.key.bookmarks }.values.flatMap(\.items)
        didChange?(legacyItems + tabs, marks)
    }

    func validate(_ bookmark: Bookmark) async -> Bool {
        let source = Source(browser: bookmark.browser, bookmarks: true)
        guard let process = processes[bookmark.browser], !process.app.isTerminated, process.session == bookmark.sourceID,
              snapshots[source]?.items.contains(where: { $0.object == .bookmark(bookmark) }) == true else { return false }
        let pid = process.app.processIdentifier, token = tokens[source]
        let valid = await Task.detached(priority: .userInitiated) {
            (try? ChromiumEvents(pid: pid).validate(bookmark)) == true
        }.value
        return valid && tokens[source] == token && !process.app.isTerminated
    }

    func perform(_ tab: Tab, activate: Bool) async -> Bool {
        guard demand.contains(tab.browser) else { return false }
        if legacy.count(tab.browser) > 0 { return await legacy.perform(tab, activate: activate) }
        guard let process = processes[tab.browser], process.session == tab.session, !process.app.isTerminated,
              snapshots[Source(browser: tab.browser, bookmarks: false)]?.items.contains(where: { $0.object == .tab(tab) }) == true else { return false }
        let pid = process.app.processIdentifier
        let job = Task.detached(priority: .userInitiated) {
            try ChromiumEvents(pid: pid).perform(tab, activate: activate)
        }
        do {
            try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled, demand.contains(tab.browser), !process.app.isTerminated else { return false }
            return !activate || process.app.isActive || process.app.activate()
        } catch {
            if !Task.isCancelled && demand.contains(tab.browser) { request(demand, bookmarks: bookmarkDemand, force: true) }
            return false
        }
    }
}
