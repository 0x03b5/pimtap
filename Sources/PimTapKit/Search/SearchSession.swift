import Foundation

@MainActor
final class SearchSession {
    let store: PreferenceStore
    let projects: ProjectCatalog
    var applications: [Item] = []
    var runningApps: @MainActor () -> [Item] = RunningApp.list
    private var runningItems: [Item]?
    private var localQuitSearch = false
    private(set) var runningPreview = Results()
    var indexing = true
    var bookmarks: [Item] = [] { didSet { filterLiveBookmarks() } }
    var tabs: [Item] = []
    private var browserBookmarks: [Item] = []
    private var liveBookmarks: [Item] = []
    var browserApps: [DiskObject] = []
    var preferredBrowser: DiskObject? {
        guard let id = store.value.webBrowserID else { return nil }
        return browserApps.first { $0.bundleID == id }
    }
    var demandTabs: ((Scope?) -> Bool)?
    private(set) var tabScope: Scope?
    private var changingDemand = false
    private var tabPending = false
    private(set) var tabPartial = false
    private var tabHits = [Hit]()
    var ranking: ((Query) -> Learning.Ranking?)?
    private let files = FileSearch()
    private var debounce: Task<Void, Never>?
    private var mergeTimer: Task<Void, Never>?
    var historyHome = FilePolicy.home
    private var shellHistory: Task<ShellHistory, Never>?
    private(set) var commandInput: String?
    var inTerminal: Bool { commandInput != nil }
    private var matching: Task<[Hit], Never>?
    private var base: [Hit] = []
    private var online: [Hit] = []
    private var documents: [Hit] = []
    private var localPending = false
    private var limit = 100
    private(set) var scope: Scope = .root
    private(set) var text = ""
    private(set) var mode: Mode = .mixed
    private(set) var history: [ReturnPoint] = []
    private(set) var expanded = false
    private(set) var fromPath = false
    private(set) var pathParent: DiskObject?
    private(set) var pathFolder: DiskObject?
    var browsingPath: Bool { query.isPath || (fromPath && scope.folder != nil) }
    var filePolicy: FilePolicy {
        let policy = store.value.filePolicy
        return browsingPath ? policy.forPathBrowsing : policy
    }
    private(set) var filePending = false
    private(set) var fileState: FileBatch.State = .ready
    private(set) var issue = ""
    private(set) var webSearch: WebSearch?
    private(set) var calculating = false
    private var fillOrigin: (text: String, enteredScope: Bool)?
    var expressionBeforeFill: String? { fillOrigin?.text }
    var results = Results()
    var didUpdate: (() -> Void)?
    var scrollOffset: () -> CGFloat = { 0 }
    var restoreOffset: CGFloat?
    var isQuick: Bool { scope == .root && text.isEmpty }
    var query: Query { Query(text, scope: scope, mode: mode) }
    var pending: Bool { filePending || localPending || tabPending || (scope.inProjects && projects.loading) }
    var address: WebAddress? {
        guard scope.website == nil, scope.folder == nil, !scope.inProjects, !localQuitSearch, !calculating, !inTerminal, WebAddress.looksLikeAddress(text) else { return nil }
        return WebAddress(text)
    }
    var visible: Bool { !isQuick || expanded }

    init(store: PreferenceStore, projects: ProjectCatalog = ProjectCatalog()) {
        self.store = store
        self.projects = projects
        projects.didLoad = { [weak self] in
            guard let self else { return }
            if scope.inProjects && self.projects.source == scope.projectSource { displayProjects() }
            else { didUpdate?() }
        }
    }

    private func displayProjects() {
        if !projects.loading {
            let current = query
            results.mergeProjects(projects.snapshot.filtered(current), query: current)
        }
        didUpdate?()
    }

    func cancel() {
        debounce?.cancel()
        debounce = nil
        mergeTimer?.cancel()
        mergeTimer = nil
        matching?.cancel()
        matching = nil
        files.cancel()
        filePending = false
        localPending = false
        tabPending = false
    }

    private func clearShellHistory() {
        shellHistory?.cancel()
        shellHistory = nil
    }

    func suspend() {
        cancel()
        webSearch = nil
        clearShellHistory()
        runningItems = nil
        localQuitSearch = false
        runningPreview.begin(.none)
        projects.clear()
        files.clearCache()
        base.removeAll()
        online.removeAll()
        tabHits.removeAll()
        browserBookmarks.removeAll()
        liveBookmarks.removeAll()
        tabs.removeAll()
        tabScope = nil
        tabPartial = false
        _ = demandTabs?(nil)
        documents.removeAll()
        pathParent = nil
        pathFolder = nil
        results.begin(.none)
    }

    func close() {
        suspend()
        text = ""
        calculating = false
        commandInput = nil
        fillOrigin = nil
        scope = .root
        history.removeAll()
        expanded = false
        fromPath = false
        restoreOffset = nil
        mode = store.value.mode
    }

    func start() {
        close()
        expanded = store.value.expanded
        search()
    }

    func fillCalculation() {
        guard store.value.enabled(.calculator), let item = results.selected, case let .calculation(answer) = item.object else { return }
        let enteredScope = scope != .category(.calculator)
        if enteredScope {
            history.append(savePosition())
            scope = .category(.calculator)
        }
        if text != answer.value { fillOrigin = (text, enteredScope) }
        text = answer.value
        expanded = true
        search()
    }

    func undoCalculation() {
        guard scope == .category(.calculator), let fillOrigin else { return }
        if fillOrigin.enteredScope { back() }
        else { type(fillOrigin.text) }
    }

    func type(_ value: String) {
        fillOrigin = nil
        text = value
        expanded = store.value.expanded
        restoreOffset = nil
        search()
    }

    func quick(_ open: Bool, last: Bool = false) {
        if !isQuick { text = ""; history = []; scope = .root; fromPath = false }
        expanded = open
        search(select: last ? .last : .first)
    }

    func changeMode(_ next: Mode) {
        mode = next
        search(select: results.selectedID.map(Selection.restore) ?? .first)
    }

    func savePosition() -> ReturnPoint {
        ReturnPoint(scope: scope, text: text, selected: results.selectedID, scroll: scrollOffset(), expanded: expanded,
                    fromPath: fromPath, followsPreferredBrowser: results.followsPreferredBrowser)
    }

    func enter(_ next: Scope, preserveText: Bool = false, viaPath: Bool = false, select: Selection = .first) {
        if let category = next.category, !store.value.allows(category) { return }
        if !preserveText || history.isEmpty || scope.folder != nil { history.append(savePosition()) }
        fromPath = fromPath || viaPath
        if !preserveText { text = next.inQuitApps ? query.quitFilter : "" }
        scope = next
        expanded = true
        search(select: select)
    }

    @discardableResult
    func back() -> Bool {
        guard let saved = history.popLast() else { return false }
        scope = saved.scope
        text = saved.text
        expanded = saved.expanded
        restoreOffset = saved.scroll
        fromPath = saved.fromPath
        search(select: saved.selected.map(Selection.restore) ?? .none)
        return true
    }

    func up() {
        let path = query.isPath
        guard let folder = path ? pathFolder : scope.folder else { return }
        let parent = folder.url.deletingLastPathComponent()
        if !path, history.last?.scope.folder?.url.path == parent.path { back(); return }
        guard folder.url.path != "/", parent.path != folder.url.path, let next = filePolicy.resolve(parent, showHidden: folder.isHidden),
              next.kind == .folder, next.identity.volume == folder.identity.volume else {
            issue = L.text("searchSession.reachedTheTopOfThe")
            didUpdate?()
            return
        }
        if path {
            enter(.directory(next, .current), viaPath: true, select: .restore(folder.id))
            return
        }
        scope = .directory(next, .current)
        text = ""
        search(select: .restore(folder.id))
    }

    func toggleDepth() {
        guard let folder = scope.folder else { return }
        let selection = results.selectedID.map(Selection.restore)
            ?? (results.rows.isEmpty && !pending && fileState == .ready ? .onlyIfSole : .none)
        scope = .directory(folder, scope.isSingleLevel ? .recursive : .current)
        if scope.isSingleLevel && text.first == "'" { text.removeFirst() }
        search(select: selection)
    }

    func refresh(keepSelection: Bool = true) {
        clearShellHistory()
        runningItems = nil
        projects.clear()
        files.clearCache()
        let initial: Selection = scope.inProjects && results.rows.isEmpty ? .first : .none
        let selection = results.followsPreferredBrowser ? Selection.preferredBrowser : results.idToRestore.map(Selection.restore) ?? initial
        search(select: keepSelection ? selection : .none)
    }

    func resume(_ point: ReturnPoint, previousMode: Mode, previousStyle: Bool) {
        files.clearCache()
        // Never re-submit a private command or expression to ordinary search.
        if (inTerminal && !store.value.enabled(.terminal)) || (calculating && !store.value.enabled(.calculator)) {
            start()
            return
        }
        if inTerminal, store.value.terminal.command(in: text, scope: scope) == nil {
            text = store.value.terminal.trigger.rawValue + " " + (commandInput ?? "")
        }
        if store.value.mode != previousMode { mode = store.value.mode }
        if isQuick && previousStyle != store.value.expanded { expanded = store.value.expanded }
        restoreOffset = point.scroll
        search(select: point.followsPreferredBrowser ? .preferredBrowser : point.selected.map(Selection.restore) ?? .none)
    }

    private func quickItems() -> [Hit] {
        let values = store.value
        var seen = Set<String>()
        return (values.pins + values.recents).compactMap { disk in
            guard seen.insert(disk.id).inserted else { return nil }
            if disk.kind == .app { return applications.first(where: { $0.id == disk.id }).map { Hit($0) } }
            return Hit(Item(disk))
        }
    }

    private func visibleBookmarks(_ items: [Item], in scope: Scope) -> [Item] {
        let prefs = store.value
        return items.filter {
            guard case let .bookmark(mark) = $0.object else { return false }
            return prefs.bookmarks[mark.browser, default: .off].allows(scope, mark.browser, category: .bookmarks)
        }
    }

    private func liveItems(in scope: Scope) -> [Item] {
        let prefs = store.value
        let windows = tabs.filter {
            guard case let .tab(tab) = $0.object else { return false }
            return prefs.tabs[tab.browser, default: .off].allows(scope, tab.browser, category: .tabs)
        }
        return windows + visibleBookmarks(liveBookmarks, in: scope)
    }

    func webItems(in scope: Scope) -> [Item] {
        liveItems(in: scope) + visibleBookmarks(bookmarks, in: scope)
    }

    // A partial disk read can overlap the browser snapshot. Keep the durable
    // row (with aliases), without merging tabs or distinct saved copies.
    private func filterLiveBookmarks() {
        guard !bookmarks.isEmpty, !browserBookmarks.isEmpty else { liveBookmarks = browserBookmarks; return }
        struct Key: Hashable {
            let browser: Browser
            let address: String
            let title: String
            let folder: String
            init?(_ item: Item) {
                guard case let .bookmark(mark) = item.object else { return nil }
                browser = mark.browser
                address = mark.address.original
                title = item.title
                folder = mark.folder.components(separatedBy: " / ").dropFirst().joined(separator: " / ")
            }
        }
        var copies = [Key: Int]()
        for item in bookmarks { if let key = Key(item) { copies[key, default: 0] += 1 } }
        liveBookmarks = browserBookmarks.filter { item in
            guard let key = Key(item), let count = copies[key], count > 0 else { return true }
            copies[key] = count - 1
            return false
        }
    }

    func updateTabs(_ items: [Item], liveBookmarks: [Item] = [], pending: Bool, partial: Bool = false, refresh: Bool) {
        guard scope.website == nil, !scope.inProjects, !localQuitSearch, !calculating, !inTerminal else {
            browserBookmarks.removeAll()
            self.liveBookmarks.removeAll()
            tabs.removeAll()
            tabPending = false
            tabPartial = false
            return
        }
        browserBookmarks = liveBookmarks
        filterLiveBookmarks()
        tabs = items
        tabPending = pending
        tabPartial = partial
        guard refresh && !changingDemand && !isQuick else { return }
        if scope.folder == nil, WebAddress.looksLikeAddress(text) {
            if let address { displayAddress(address, in: webItems(in: scope)) }
            else { didUpdate?() }
            return
        }
        let q = query
        guard !q.isPath, !q.folderOnly, !q.fullText else { return }
        tabHits = liveItems(in: scope).compactMap { q.match($0) }
        merge(results.generation)
    }

    // Tab replies finish the same query. Starting another generation here would
    // discard the action and scroll position saved across the settings window.
    private func displayAddress(_ address: WebAddress, in web: [Item]) {
        if tabPending {
            issue = L.text("searchSession.checkingBrowserSources")
            didUpdate?()
            return
        }
        var matches = web.filter { $0.object.webAddress?.comparison == address.comparison }.map { Hit($0) }
        if matches.isEmpty && (scope == .root || scope == .category(.all)) {
            let browsers = WebBrowsers.ordered(browserApps, preferredID: store.value.webBrowserID)
            matches = browsers.map { Hit(Item(.address(address, application: $0), title: $0.title, subtitle: address.host)) }
        }
        results.mergeAddress(matches, partial: tabPartial)
        issue = matches.isEmpty ? (tabPartial ? L.text("searchSession.browserResultsIncompletePressR") : L.text("searchSession.noMatchingPagesInThis")) : ""
        didUpdate?()
    }

    func runningAppsChanged() {
        if runningItems != nil {
            runningItems = runningApps()
            displayRunningApps(query)
        }
        didUpdate?()
    }

    private func displayRunningApps(_ q: Query) {
        guard scope.inQuitApps || q.entry == .quitApps else {
            if runningItems != nil { runningItems = nil; runningPreview.begin(.none) }
            return
        }
        let items = runningItems ?? runningApps()
        runningItems = items
        if scope.inQuitApps {
            results.merge(RunningApp.matches(items, query: q), generation: results.generation)
            results.numberSelectsOnly = true
        } else {
            let filter = Query(q.quitFilter, scope: .category(.quitApps))
            runningPreview.begin(.none)
            runningPreview.merge(RunningApp.matches(items, query: filter), generation: runningPreview.generation)
        }
    }

    private var websiteCache: (sites: [WebsiteShortcut], conflicts: Set<String>, navigation: Bool, items: [Item])?

    private func websiteMatches(_ query: Query, preferences: Preferences, aliases: [String: String]) -> [Hit] {
        guard query.scope.category == .all, !query.normalized.isEmpty,
              !query.isPath, !query.folderOnly, !query.fullText else { return [] }
        let sites = preferences.websites
        let conflicts = store.plugins.registeredTerms.union(aliases.keys)
        let navigation = preferences.keyboardNavigation
        if websiteCache?.sites != sites || websiteCache?.conflicts != conflicts || websiteCache?.navigation != navigation {
            let items = sites.compactMap { $0.item(keyboardNavigation: navigation, aliasAvailable: !conflicts.contains($0.normalizedAlias)) }
            websiteCache = (sites, conflicts, navigation, items)
        }
        return (websiteCache?.items ?? []).compactMap { item in
            guard case .website(let site, _) = item.object else { return nil }
            if site.normalizedAlias == query.normalized {
                return conflicts.contains(query.normalized) ? nil : Hit(item, rank: 0)
            }
            return query.match(item)
        }
    }

    func search(select: Selection = .first) {
        cancel()
        // An update can replace the application bundle at the same installation
        // path. Refresh its metadata but never carry the previous project ID
        // to a different editor, a relocated copy or a new installation.
        if let host = scope.projectHost,
           let current = applications.first(where: { $0.id == host.id })?.object.projectHost, current != host {
            scope = .projects(current)
        }
        let terminal = store.value.terminal
        if scope == .category(.calculator) && !store.value.enabled(.calculator) {
            close()
        }
        commandInput = store.value.terminalInput(text, in: scope)
        if !inTerminal || !terminal.searchHistory { clearShellHistory() }
        let token = results.begin(commandInput?.isEmpty == true && select == .first ? .none : select)
        issue = ""
        webSearch = nil
        fileState = .ready
        pathParent = nil
        pathFolder = nil
        limit = 100
        base = []
        online = []
        tabHits = []
        documents = []
        let prefs = store.value
        if let site = scope.website {
            calculating = false
            localQuitSearch = false
            fillOrigin = nil
            projects.clear()
            tabScope = nil
            _ = demandTabs?(nil)
            updateTabs([], pending: false, refresh: false)
            if !prefs.websites.contains(site) { issue = L.text("website.changed") }
            else if let address = site.search(text) {
                let item = Item(.website(site, address), title: site.name, subtitle: address.host)
                results.merge([Hit(item)], generation: token)
            } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issue = L.text("website.invalidQuery") }
            didUpdate?()
            return
        }
        let q = query
        let aliases = prefs.aliases
        // Only the explicit filter is local to the running-app list. A bare
        // command and existing exact aliases still participate in mixed search.
        localQuitSearch = scope.inQuitApps || (!q.quitFilter.isEmpty && aliases[q.normalized] == nil)
        let allowDirect = !inTerminal && scope.category == .all && prefs.enabled(.calculator) && prefs.directCalculation == true && !isQuick && !q.isPath
        let direct = allowDirect && prefs.claimedAliases[q.normalized] == nil ? Calculation.directResult(text) : nil
        calculating = scope == .category(.calculator) || direct != nil
        if scope != .category(.calculator) { fillOrigin = nil }
        changingDemand = true
        let utilities = !inTerminal && aliases[q.normalized] == nil ? PowerCommand.matches(q, captureEnabled: prefs.enabled(.capture)) : []
        let needsWeb = utilities.isEmpty && !inTerminal && !calculating && !scope.inProjects && !localQuitSearch && !isQuick && !q.isPath && !q.folderOnly && !q.fullText && q.suffix == nil
        tabScope = needsWeb ? scope : nil
        if tabScope == nil { tabPartial = false }
        tabPending = demandTabs?(tabScope) ?? false
        changingDemand = false
        if !utilities.isEmpty {
            projects.clear()
            tabs.removeAll()
            tabPending = false
            results.numberSelectsOnly = true
            if utilities.count > 1, select == .first { results.select(nil) }
            base = utilities.map { Hit(Item(.utility($0), title: $0.title, subtitle: $0.detail), rank: 1) }
            results.merge(base, generation: token)
            didUpdate?()
            return
        }
        displayRunningApps(q)
        if let commandInput {
            tabs.removeAll()
            tabPending = false
            displayCommands(commandInput, settings: terminal, token: token)
            return
        }
        if localQuitSearch {
            tabs.removeAll()
            tabPending = false
            if !scope.inQuitApps { results.merge([quitEntry], generation: token) }
            didUpdate?()
            return
        }
        if calculating {
            projects.clear()
            tabs.removeAll()
            tabPending = false
            if !text.isEmpty {
                do {
                    let result = try direct ?? Calculation.evaluate(text)
                    let item = Item(.calculation(result), title: result.value, subtitle: L.text("searchSession.localCalculation"))
                    results.merge([Hit(item)], generation: token)
                } catch { issue = (error as? Calculation.Problem)?.displayName ?? L.text("searchSession.checkTheExpression") }
            }
            didUpdate?()
            return
        }
        if let source = scope.projectSource {
            tabs.removeAll()
            tabPending = false
            projects.show(source, applications: applications, preferences: prefs)
            displayProjects()
            return
        }
        if projects.source == .all { projects.clear() }
        if isQuick {
            results.merge(expanded ? quickItems() : [], generation: token)
            didUpdate?()
            return
        }
        if scope.folder == nil, WebAddress.looksLikeAddress(text) {
            guard let address else { issue = L.text("searchSession.invalidUrlCheckTheScheme"); didUpdate?(); return }
            displayAddress(address, in: webItems(in: scope))
            return
        }
        if !q.isPath && !q.fullText && !q.folderOnly && (q.suffix == nil || aliases[q.normalized] != nil) {
            tabHits = liveItems(in: scope).compactMap { q.match($0) }
            let web = visibleBookmarks(bookmarks, in: scope)
            if scope.category == .all || scope.category == .apps {
                base = applications.compactMap { q.match($0, aliases: aliases) }
            }
            if q.entry == .quitApps { base.append(quitEntry) }
            else if q.entry == .clipboard, let feature = q.clipFeature {
                if prefs.enabled(feature) {
                    let detail = feature == .snippets ? L.text("searchSession.findAndManageSnippets") : L.text("searchSession.searchLocalClipboardHistory")
                    base.append(Hit(Item(.entry(.clipboard), title: prefs.clipTitle, subtitle: detail), rank: 1))
                }
            } else if let entry = q.entry, prefs.allows(entry) {
                let tab = prefs.keyboardNavigation ? "⌃Tab" : "Tab"
                let label = entry == .recentProjects ? L.text("searchSession.allEditorsPressToLoad", tab) : L.text("searchSession.toEnterScope", tab)
                let command = Item(.entry(entry), title: entry == .calculator ? L.text("searchSession.localCalculator") : L.text("clipController.search", entry.displayName), subtitle: label)
                base.append(Hit(command, rank: 1))
            }
            if !web.isEmpty {
                if let id = aliases[q.normalized], let exact = web.first(where: { $0.id == id }) {
                    base.append(Hit(exact, rank: 0))
                }
                localPending = true
                let usage = ranking?(q)
                let work = Task.detached(priority: .userInitiated) { () -> [Hit] in
                    var hits = [Hit]()
                    for item in web {
                        if Task.isCancelled { return [] }
                        if let hit = q.match(item, aliases: aliases) { hits.append(hit) }
                    }
                    // The final merge sorts every source together. Only pre-sort to enforce the cap.
                    guard hits.count > 200 else { return hits }
                    return Array(q.ordered(hits, counts: usage?.counts(in: hits) ?? [:]).prefix(200))
                }
                matching = work
                Task { [weak self] in
                    let rows = await work.value
                    guard let self, token == results.generation, !work.isCancelled else { return }
                    online = rows
                    matching = nil
                    localPending = false
                    merge(token)
                }
            }
        } else if scope.category == .all, let suffix = q.suffix, suffix == q.normalized {
            // A bare extension can double as an editor shortcut (py → PyCharm).
            // Keep suffix filtering for files and never broaden a scoped or multiword query.
            base = applications.compactMap { item in
                guard let id = item.object.projectHost?.bundleID, AppCatalog.names(for: id).contains(suffix) else { return nil }
                return Hit(item, rank: 1)
            }
        }
        base += websiteMatches(q, preferences: prefs, aliases: aliases)
        // A bare “json” can offer the command alongside the file extension filter.
        if let command = store.plugins.match(q) { base.append(command) }
        else { webSearch = WebSearch(q, preferences: prefs) }
        if q.wantsFiles {
            if !q.isPath && scope.folder == nil {
                base += prefs.knownFiles.compactMap { q.match(Item($0), aliases: aliases) }
            }
            if !browsingPath && prefs.fileRoots.isEmpty && !prefs.searchHome {
                if scope.category != .all { fileState = .noRoots }
            } else { startFiles(q, token: token) }
        }
        let exactScope = base.contains { $0.rank == 1 && ($0.item.kind == .entry || $0.item.object.projectHost != nil) }
        let preferFiles = !exactScope && q.mode == .files && filePending && !base.contains { $0.item.kind == .file || $0.item.kind == .folder }
        if pending && !base.isEmpty && !base.contains(where: { $0.rank == 0 }) &&
            (preferFiles || !base.contains(where: { $0.rank <= 2 })) {
            didUpdate?()
            mergeTimer = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(preferFiles ? 90 : 40))
                guard !Task.isCancelled else { return }
                self?.merge(token)
            }
        } else {
            merge(token)
        }
    }

    private func displayCommands(_ input: String, settings: TerminalSettings, token: UUID) {
        results.numberSelectsOnly = true
        guard input.isEmpty || TerminalCommand.valid(input) else {
            issue = L.text("searchSession.useASingleLineUp")
            didUpdate?()
            return
        }
        let current = input.isEmpty ? [] : [TerminalCommand(text: input, source: nil).hit(for: settings.application)]
        results.merge(current, generation: token, complete: !settings.searchHistory)
        if settings.searchHistory {
            let history = shellHistory ?? Task.detached(priority: .userInitiated) { [historyHome] in
                ShellHistory(home: historyHome, source: settings.source)
            }
            shellHistory = history
            localPending = true
            let work = Task.detached(priority: .userInitiated) {
                await history.value.matches(input, app: settings.application)
            }
            matching = work
            Task { [weak self] in
                let hits = await work.value
                guard let self, !work.isCancelled, token == results.generation else { return }
                matching = nil
                localPending = false
                results.merge(current + hits, generation: token)
                didUpdate?()
            }
        }
        didUpdate?()
    }

    private var quitEntry: Hit {
        let tab = store.value.keyboardNavigation ? "⌃Tab" : "Tab"
        return Hit(Item(.entry(.quitApps), title: L.text("execution.quitApp"), subtitle: L.text("searchSession.killPressOrReturnTo", tab)), rank: 1)
    }

    func retryFiles() {
        if fileState == .partial { limit += 100 }
        startFiles(query, token: results.generation)
        didUpdate?()
    }

    private func startFiles(_ query: Query, token: UUID) {
        debounce?.cancel()
        files.cancel()
        fileState = .ready
        filePending = true
        debounce = Task { [weak self] in
            if !query.scope.isSingleLevel && !query.isPath { try? await Task.sleep(for: .milliseconds(35)) }
            guard let self, !Task.isCancelled, token == results.generation else { return }
            files.start(query, policy: filePolicy, limit: limit) { [weak self] batch in
                guard let self, token == self.results.generation else { return }
                self.documents = batch.hits
                self.fileState = batch.state
                self.pathParent = batch.pathParent
                self.pathFolder = query.isPath ? batch.listing?.folder : nil
                if batch.state == .timeout { self.store.diagnostics.record(.fileSearchTimeout) }
                if batch.state == .unavailable { self.store.diagnostics.record(.fileSearchUnavailable) }
                self.filePending = false
                if batch.state == .changed { self.results.select(nil); self.results.numberSelectsOnly = true }
                self.merge(token)
            }
        }
    }

    private func merge(_ token: UUID) {
        guard token == results.generation else { return }
        let q = query
        let hits = base + online + documents + tabHits
        let ordered = q.ordered(hits, counts: ranking?(q)?.counts(in: hits) ?? [:])
        results.merge(ordered, generation: token, complete: !pending && fileState == .ready, grouped: q.groupsBySource)
        didUpdate?()
    }
}
