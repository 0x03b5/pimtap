import Foundation

struct FileBatch: Sendable {
    enum State: Equatable {
        case ready, partial, timeout, unavailable, changed, noRoots, missing, notFound, emptyQuery, longQuery
        var message: String {
            switch self {
            case .ready: ""
            case .partial: L.text("fileSearch.partialResults")
            case .timeout: L.text("fileSearch.fileSearchTimedOut")
            case .unavailable: L.text("fileSearch.folderOrIndexUnavailable")
            case .changed: L.text("fileSearch.folderMovedOrReplacedSelect")
            case .noRoots: L.text("fileSearch.noSearchFoldersSelected")
            case .missing: L.text("fileSearch.pathInaccessibleOrExcluded")
            case .notFound: L.text("fileSearch.pathNotFound")
            case .emptyQuery: L.text("fileSearch.enterAFilenameOrExtension")
            case .longQuery: L.text("fileSearch.fullTextSearchSupportsUp")
            }
        }
    }
    var hits: [Hit] = []
    var state: State = .ready
    var listing: DirectoryListing?
    var pathParent: DiskObject?
}

// In-memory only, bound to one open directory and one visibility policy. Discarded on
// dismissal, explicit refresh, permission changes or replacement of the original folder.
struct DirectoryListing: Sendable {
    let folder: DiskObject
    let policy: FilePolicy
    let showHidden: Bool
    let limit: Int
    let partial: Bool
    let items: [Item]

    func filtered(_ query: Query) -> FileBatch {
        var matches = [Hit]()
        for item in items {
            if Task.isCancelled { return FileBatch() }
            if let hit = query.match(item) { matches.append(hit) }
        }
        return FileBatch(hits: query.ordered(matches), state: partial ? .partial : .ready, listing: self)
    }
}

enum LocalSearch {
    static func path(_ query: Query, policy: FilePolicy, limit: Int = 1000, cached: DirectoryListing? = nil) -> FileBatch {
        guard query.isPath, !query.raw.utf8.contains(0), !query.raw.contains(where: \.isNewline) else { return FileBatch(state: .missing) }
        let policy = policy.forPathBrowsing
        let value = (query.raw as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: value, isDirectory: value.hasSuffix("/")).standardizedFileURL
        let dot = query.raw.hasSuffix("/.")
        let parent = dot ? url : url.deletingLastPathComponent()
        func nearestFolder() -> DiskObject? {
            var candidate = parent
            while !Task.isCancelled && candidate.path.hasPrefix("/") {
                if let folder = policy.resolve(candidate, showHidden: true), folder.kind == .folder,
                   !folder.isPlaceholder, access(candidate.path, R_OK | X_OK) == 0 { return folder }
                if candidate.path == "/" { break }
                candidate.deleteLastPathComponent()
            }
            return nil
        }
        if !dot, let target = policy.resolve(url, showHidden: true) {
            if target.kind == .file && !query.raw.hasSuffix("/") { return FileBatch(hits: [Hit(Item(target))]) }
            if target.kind == .folder && !target.isPlaceholder {
                let level = Query("", scope: .directory(target, .current))
                var batch = children(level, policy: policy, limit: limit, cached: cached)
                if batch.hits.isEmpty && url.path != "/" { batch.pathParent = nearestFolder() }
                return batch
            }
            return FileBatch(state: .missing, pathParent: nearestFolder())
        }
        // Only an unfinished final component is a filter. Never substitute a
        // similarly named sibling for an excluded target or a missing directory.
        let ancestor = nearestFolder()
        var info = stat()
        guard policy.allowed(url, showHidden: true), policy.allowed(url, showHidden: true, folder: true),
              dot || (lstat(url.path, &info) != 0 && errno == ENOENT) else {
            return FileBatch(state: .missing, pathParent: ancestor)
        }
        guard let folder = ancestor, folder.url.localPath == parent.localPath, !query.raw.hasSuffix("/") else {
            return FileBatch(state: .notFound, pathParent: ancestor)
        }
        let filter = Query(dot ? "." : url.lastPathComponent, scope: .directory(folder, .current), pathComponent: true)
        var batch = children(filter, policy: policy, limit: limit, cached: cached)
        if batch.hits.isEmpty {
            if batch.state == .ready { batch.state = .notFound }
            batch.pathParent = ancestor
        }
        return batch
    }

    static func children(_ query: Query, policy: FilePolicy, limit: Int, cached: DirectoryListing? = nil) -> FileBatch {
        guard let folder = query.scope.folder?.refreshed(), !folder.isPlaceholder,
              folder.url.resolvingSymlinksInPath().localPath == folder.url.localPath,
              policy.allowed(folder.url, showHidden: true, folder: true) else { return FileBatch(state: .changed) }
        let includeHidden = query.normalized.hasPrefix(".")
        if let cached, cached.folder == folder && cached.policy == policy && cached.showHidden == includeHidden && cached.limit == limit {
            return cached.filtered(query)
        }
        var root = stat()
        guard lstat(folder.url.path, &root) == 0 && root.st_ino == folder.identity.node else { return FileBatch(state: .changed) }
        let parent = (root.st_dev, folder.identity.volume)
        var failure = false
        guard let children = FileManager.default.enumerator(
            at: folder.url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey],
            options: includeHidden ? [.skipsSubdirectoryDescendants] : [.skipsSubdirectoryDescendants, .skipsHiddenFiles],
            errorHandler: { _, _ in failure = true; return false }
        ) else { return FileBatch(state: .unavailable) }
        var items = [Item]()
        var partial = false
        var scanned = 0
        for case let url as URL in children {
            if Task.isCancelled { return FileBatch() }
            if scanned >= limit { partial = true; break }
            scanned += 1
            autoreleasepool {
                // This enumerator only yields direct children. lstat rejects links, and the device check
                // rejects a mounted subtree before the parent's verified volume UUID can be reused.
                guard policy.allowed(url, showHidden: includeHidden || folder.isHidden),
                      let disk = DiskObject.read(url, parent: parent) else { return }
                if disk.kind == .folder {
                    guard policy.allowed(url, showHidden: includeHidden || folder.isHidden, folder: true),
                          (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == false else { return }
                }
                items.append(Item(disk, relativeTo: folder.url))
            }
        }
        if failure { return FileBatch(state: .unavailable) }
        guard folder.refreshed() == folder else { return FileBatch(state: .changed) }
        return DirectoryListing(folder: folder, policy: policy, showHidden: includeHidden,
                                limit: limit, partial: partial, items: items).filtered(query)
    }

    static func resolve(_ paths: [String], query: Query, policy: FilePolicy, limit: Int, state: FileBatch.State) -> FileBatch {
        if let folder = query.scope.folder, folder.refreshed() == nil { return FileBatch(state: .changed) }
        var batch = FileBatch(state: state)
        for path in paths {
            if Task.isCancelled { return FileBatch() }
            if batch.hits.count >= limit { batch.state = .partial; break }
            autoreleasepool {
                let url = URL(fileURLWithPath: path, isDirectory: false)
                guard url.path != query.scope.folder?.url.path,
                      let disk = policy.resolve(url, within: query.scope.folder) else { return }
                let item = Item(disk, relativeTo: query.scope.folder?.url)
                if let match = query.match(item, bodyHit: query.fullText) { batch.hits.append(match) }
            }
        }
        return batch
    }
}

@MainActor
final class FileSearch: NSObject {
    private var metadata: NSMetadataQuery?
    private var timeout: Task<Void, Never>?
    private var work: Task<FileBatch, Never>?
    private var serial = UUID()
    private var completion: ((FileBatch) -> Void)?
    private var receivePaths: (([String], FileBatch.State) -> Void)?
    private var ceiling = 500
    private var listing: DirectoryListing?

    func clearCache() { listing = nil }

    func cancel() {
        serial = UUID()
        work?.cancel()
        work = nil
        completion = nil
        receivePaths = nil
        stopMetadata()
    }

    private func stopMetadata() {
        timeout?.cancel()
        timeout = nil
        if let metadata {
            NotificationCenter.default.removeObserver(self, name: nil, object: metadata)
            metadata.stop()
        }
        metadata = nil
    }

    private func run(_ job: @escaping @Sendable () -> FileBatch) {
        let requested = serial
        let work = Task.detached(priority: .userInitiated) { job() }
        self.work = work
        Task { [weak self] in
            let batch = await work.value
            guard let self, serial == requested, !work.isCancelled else { return }
            let callback = completion
            listing = batch.listing
            completion = nil
            self.work = nil
            callback?(batch)
        }
    }

    func start(_ query: Query, policy: FilePolicy, limit: Int, completion: @escaping (FileBatch) -> Void) {
        cancel()
        let explicit = query.isPath || (query.scope.folder != nil && policy.access == .path)
        guard !policy.roots.isEmpty || explicit else { completion(FileBatch(state: .noRoots)); return }
        if !policy.boundRoots.isEmpty {
            let requested = serial
            Task { [weak self] in
                let verified = await Task.detached(priority: .userInitiated) { policy.verified() }.value
                guard let self, serial == requested else { return }
                guard !verified.roots.isEmpty || explicit else { completion(FileBatch(state: .changed)); return }
                startVerified(query, policy: verified, limit: limit, completion: completion)
            }
            return
        }
        startVerified(query, policy: policy, limit: limit, completion: completion)
    }

    private func startVerified(_ query: Query, policy: FilePolicy, limit: Int, completion: @escaping (FileBatch) -> Void) {
        if !query.isPath, let folder = query.scope.folder, !policy.allowed(folder.url, showHidden: true, folder: true) {
            completion(FileBatch(state: .changed))
            return
        }
        self.completion = completion
        if query.isPath {
            let cached = listing
            return run { LocalSearch.path(query, policy: policy, limit: max(1000, limit * 10), cached: cached) }
        }
        if query.scope.isSingleLevel || (query.scope.folder != nil && query.normalized.isEmpty) {
            let cached = listing
            return run { LocalSearch.children(query, policy: policy, limit: max(1000, limit * 10), cached: cached) }
        }
        guard !query.words.isEmpty || query.suffix != nil else { self.completion = nil; completion(FileBatch(state: .emptyQuery)); return }
        guard !query.fullText || query.words.count <= Self.termLimit else {
            self.completion = nil
            completion(FileBatch(state: .longQuery))
            return
        }
        let search = NSMetadataQuery()
        let scopes = query.scope.folder.map { [$0.url] } ?? policy.roots
        search.searchScopes = scopes
        search.operationQueue = .main
        guard let predicate = Self.predicate(for: query) else {
            self.completion = nil
            completion(FileBatch(state: .emptyQuery))
            return
        }
        search.predicate = predicate
        search.notificationBatchingInterval = 0.05
        ceiling = max(limit * 5, 500)
        metadata = search
        receivePaths = { [weak self] paths, state in
            self?.run { LocalSearch.resolve(paths, query: query, policy: policy, limit: limit, state: state) }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(finished(_:)), name: .NSMetadataQueryDidFinishGathering, object: search)
        let requested = serial
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled, self?.serial == requested else { return }
            self?.finish(.timeout)
        }
        if !search.start() { finish(.unavailable) }
    }

    // Name results are always post-filtered locally. Full-text hits are accepted from Spotlight,
    // so never silently omit a term that we cannot check ourselves.
    private static let termLimit = 24
    static func predicate(for query: Query) -> NSPredicate? {
        guard !query.fullText || query.words.count <= termLimit else { return nil }
        let key = query.fullText ? "kMDItemTextContent" : "kMDItemFSName"
        var terms: [NSPredicate] = []
        if let suffix = query.suffix { terms.append(NSPredicate(format: "%K LIKE[cd] %@", key, "*." + suffix)) }
        if query.folderOnly { terms.append(NSPredicate(format: "kMDItemContentType == %@", "public.folder")) }
        for word in query.words.prefix(termLimit) {
            let safe = word.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?")
            terms.append(NSPredicate(format: "%K LIKE[cd] %@", key, "*" + safe + "*"))
        }
        // Spotlight raises an Objective-C exception for AND with fewer than two children.
        return terms.count < 2 ? terms.first : NSCompoundPredicate(andPredicateWithSubpredicates: terms)
    }

    @objc private func finished(_ note: Notification) {
        guard let search = note.object as? NSMetadataQuery, search === metadata else { return }
        finish(search.resultCount > ceiling ? .partial : .ready)
    }

    private func finish(_ state: FileBatch.State) {
        guard let metadata else { return }
        metadata.disableUpdates()
        var paths: [String] = []
        for index in 0..<min(metadata.resultCount, ceiling) {
            if let item = metadata.result(at: index) as? NSMetadataItem,
               let path = item.value(forAttribute: NSMetadataItemPathKey) as? String { paths.append(path) }
        }
        stopMetadata()
        let callback = receivePaths
        receivePaths = nil
        callback?(paths, state)
    }
}
