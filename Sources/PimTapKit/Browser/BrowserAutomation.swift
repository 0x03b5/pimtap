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
        guard running(browser) != nil else { return "打开 \(browser.rawValue) 后可通过自动化搜索书签。" }
        return statuses[Source(browser: browser, bookmarks: true)] ?? "搜索时将通过自动化补查当前配置的书签。"
    }

    func summary(_ browser: Browser) -> String {
        guard enabled.contains(browser) else { return "" }
        let count = legacy.count(browser)
        if count > 0 { return "标签已连接 \(count) 份配置" + (legacy.partial ? " · 仅部分标签" : "") }
        guard running(browser) != nil else { return "\(browser.rawValue) 未运行，打开后即可搜索标签。" }
        if checking.contains(browser) { return "正在检查自动化权限…" }
        return statuses[Source(browser: browser, bookmarks: false)] ?? "首次搜索标签时，请允许 PimTap 控制 \(browser.rawValue)。"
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
            case .success: statuses[source] = "已获得自动化权限。"
            case .failure(ChromiumEvents.Failure.denied):
                statuses[source] = Self.denied(browser)
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            case .failure: statuses[source] = "暂时无法检查自动化权限，请稍后重试。"
            }
            statusChanged?()
        }
    }

    private nonisolated static func denied(_ browser: Browser) -> String {
        "请在系统设置 → 隐私与安全性 → 自动化中允许 PimTap 控制 \(browser.rawValue)。"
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
                    let message = result.partial ? "未能完整读取书签，请按 ⌘R 重试。" : "自动化返回 0 条网页书签。"
                    return Snapshot(partial: result.partial, status: message)
                }
                let status = source.bookmarks ? "通过浏览器读取 \(result.items.count) 条书签" : "已授权读取普通窗口标签"
                return Snapshot(items: result.items, partial: result.partial, status: status + (result.partial ? "（部分结果）" : "。"))
            } catch ChromiumEvents.Failure.denied {
                return Snapshot(partial: true, status: Self.denied(browser))
            } catch {
                let category = source.bookmarks ? "书签" : "标签"
                return Snapshot(partial: true, status: "无法读取 \(browser.rawValue) \(category)，请按 ⌘R 重试或检查自动化权限。")
            }
        }
        reads[source] = job
        Task { [weak self] in
            let snapshot = await job.value
            guard let self, tokens[source] == token, !job.isCancelled else { return }
            reads[source] = nil
            let current = running(browser) == app && processes[browser]?.session == session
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
