import CryptoKit
import Foundation

enum BookmarkError: Error, Equatable {
    case missing, unsupported, size, changed, wrongSource, denied
}

// The system picker grants access to one browser's directory. Never follow a
// moved bookmark to a different location or add this folder to file search.
final class BrowserFolderAccess: Sendable {
    private let url: URL

    static func grant(for url: URL, browser: Browser, support: URL) throws -> Data {
        guard url.isFileURL, url.localPath == BookmarkSource.profileRoot(browser, support: support)?.localPath,
              url.resolvingSymlinksInPath().localPath == url.localPath,
              let disk = DiskObject.read(url), disk.kind == .folder, !disk.isPlaceholder else { throw BookmarkError.wrongSource }
        return try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                    includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    init?(grant: Data, browser: Browser, support: URL) {
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: grant, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale),
              resolved.isFileURL, resolved.localPath == BookmarkSource.profileRoot(browser, support: support)?.localPath,
              resolved.startAccessingSecurityScopedResource() else { return nil }
        url = resolved
    }

    deinit { url.stopAccessingSecurityScopedResource() }
}

extension BookmarkSource {
    // Existing preferences may carry the generated account suffix in either
    // language. Resolve it from the file, keeping custom profile names intact.
    var displayProfile: String {
        let folder = location.deletingLastPathComponent().lastPathComponent
        guard location.lastPathComponent == "AccountBookmarks",
              profile == folder || ["zh-Hans", "en"].contains(where: {
                  profile == folder + L.translation("bookmarks.accountBookmarks", in: $0)
              }) else { return profile }
        return folder + L.text("bookmarks.accountBookmarks")
    }

    static func profileRoot(_ browser: Browser, support: URL) -> URL? {
        guard browser != .safari else { return nil }
        return support.appendingPathComponent(browser == .chrome ? "Google/Chrome" : "Microsoft Edge", isDirectory: true)
    }

    static func profileFolders(_ browser: Browser, support: URL) throws -> [URL] {
        guard let root = profileRoot(browser, support: support),
              root.resolvingSymlinksInPath().localPath == root.localPath else { return [] }
        let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        return entries.sorted().compactMap { name in
            guard name == "Default" || name.wholeMatch(of: /Profile [0-9]+/) != nil else { return nil }
            return root.appendingPathComponent(name, isDirectory: true)
        }
    }

    static func profileFiles(_ browser: Browser, in profile: URL) -> [BookmarkSource] {
        guard browser != .safari, let folder = DiskObject.read(profile), folder.kind == .folder, !folder.isPlaceholder else { return [] }
        let name = profile.lastPathComponent
        return ["Bookmarks", "AccountBookmarks"].compactMap { file in
            let url = profile.appendingPathComponent(file, isDirectory: false)
            guard let disk = DiskObject.read(url), disk.kind == .file, !disk.isPlaceholder,
                  url.resolvingSymlinksInPath().localPath == url.localPath else { return nil }
            // Chromium atomically replaces the file. Bind aliases to the same
            // profile and file name across writes, independently of its inode.
            let digest = SHA256.hash(data: Data(url.localPath.utf8))
            let id = digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            return BookmarkSource(id: id, location: url, browser: browser,
                                  profile: name)
        }
    }
}

struct BookmarkReader {
    static let maximumBytes = 24 * 1024 * 1024
    let source: BookmarkSource
    private var items = [Item]()
    private var seen = Set<String>()
    private(set) var digest: Data?

    init(_ source: BookmarkSource) { self.source = source }

    mutating func read() throws -> [Item] {
        let data = try snapshot()
        let parsed = try parse(data)
        digest = Data(SHA256.hash(data: data))
        return parsed
    }

    func snapshot() throws -> Data {
        let url = source.location
        guard let disk = DiskObject.read(url), disk.kind == .file, !disk.isPlaceholder,
              url.resolvingSymlinksInPath().localPath == url.localPath else { throw BookmarkError.missing }
        guard disk.size > 0 && disk.size <= Self.maximumBytes else { throw BookmarkError.size }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw errno == EPERM || errno == EACCES ? BookmarkError.denied : BookmarkError.missing }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.maximumBytes + 1), data.count == disk.size,
              disk.refreshed() == disk else { throw BookmarkError.changed }
        return data
    }

    mutating func parse(_ data: Data) throws -> [Item] {
        guard data.count <= Self.maximumBytes else { throw BookmarkError.size }
        items = []
        seen = []
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let roots = root["roots"] as? [String: [String: Any]] {
            guard source.browser != .safari else { throw BookmarkError.wrongSource }
            guard !roots.isEmpty else { throw BookmarkError.unsupported }
            for key in roots.keys.sorted() {
                guard let tree = roots[key], tree["children"] != nil else { throw BookmarkError.unsupported }
                try visit(tree, path: [], depth: 0, safari: false)
            }
        } else if let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], root["Children"] != nil {
            guard source.browser == .safari else { throw BookmarkError.wrongSource }
            try visit(root, path: [], depth: 0, safari: true)
        } else if let html = String(data: data, encoding: .utf8), html.prefix(4096).uppercased().contains("NETSCAPE-BOOKMARK-FILE") {
            try readHTML(html)
        } else { throw BookmarkError.unsupported }
        return items
    }

    private mutating func visit(_ node: [String: Any], path: [String], depth: Int, safari: Bool) throws {
        try Task.checkCancellation()
        guard depth < 64, items.count < 100_000 else { throw BookmarkError.size }
        let name = node[safari ? "Title" : "name"] as? String ?? ""
        if let nested = node[safari ? "Children" : "children"] {
            guard let children = nested as? [[String: Any]] else { throw BookmarkError.unsupported }
            if safari && ["com.apple.ReadingList", "com.apple.BookmarksFileVersion"].contains(name) { return }
            let folder = name.isEmpty ? path : path + [String(name.prefix(160))]
            for child in children { try visit(child, path: folder, depth: depth + 1, safari: safari) }
        } else if let value = node[safari ? "URLString" : "url"] as? String {
            let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? name
            let id = (node["WebBookmarkUUID"] ?? node["guid"] ?? node["id"]) as? String
            add(value, title: title, folders: path, id: id)
        } else if !safari || node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf" {
            throw BookmarkError.unsupported
        }
    }

    // Parse the exported text only. HTML rendering could fetch icons or other remote resources.
    private mutating func readHTML(_ html: String) throws {
        let links = try NSRegularExpression(pattern: #"(?i)<a\s+[^>]*?\bhref\s*=\s*["']([^"']+)["'][^>]*>([^<]*)</a\s*>"#)
        let headers = try NSRegularExpression(pattern: #"(?i)<h3\b[^>]*>([^<]*)</h3>"#)
        let lists = try NSRegularExpression(pattern: #"(?i)<(/?)dl\b[^>]*>"#)
        var depth = 0
        var hasList = false
        var path = [String]()
        for line in html.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            guard line.utf8.count < 256_000, items.count < 100_000 else { throw BookmarkError.size }
            let text = String(line) as NSString
            let range = NSRange(location: 0, length: text.length)
            // An export can be observed between writes. A partial list cannot
            // authoritatively remove any prior bindings, even if it has some links.
            for tag in lists.matches(in: text as String, range: range) {
                hasList = true
                depth += tag.range(at: 1).length == 0 ? 1 : -1
                guard (0...64).contains(depth) else { throw BookmarkError.unsupported }
            }
            if let match = headers.firstMatch(in: text as String, range: range), path.count < 64 {
                path.append(String(Self.unescape(text.substring(with: match.range(at: 1))).prefix(160)))
            }
            for match in links.matches(in: text as String, range: range) {
                add(Self.unescape(text.substring(with: match.range(at: 1))), title: Self.unescape(text.substring(with: match.range(at: 2))), folders: path, id: nil)
            }
            if line.localizedCaseInsensitiveContains("</DL>") && !path.isEmpty { path.removeLast() }
        }
        guard depth == 0, hasList || !items.isEmpty else { throw BookmarkError.unsupported }
    }

    static func unescape(_ text: String) -> String {
        var output = text
        for (key, value) in [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            output = output.replacingOccurrences(of: key, with: value)
        }
        return output
    }

    private mutating func add(_ raw: String, title: String, folders: [String], id: String?) {
        guard let url = WebAddress(raw) else { return }
        let folder = folders.joined(separator: " / ")
        let label = title.isEmpty ? url.host : String(title.prefix(512))
        let identity = [id ?? (folder + "\u{1f}" + label), url.original].joined(separator: "\u{0}")
        let key = Data(SHA256.hash(data: Data(identity.utf8))).base64EncodedString()
        guard seen.insert(key).inserted else { return }
        let bookmark = Bookmark(browser: source.browser, sourceID: source.id, profile: source.displayProfile, key: key, folder: folder, address: url)
        let subtitle = "\(source.browser.rawValue) · \(source.displayProfile) · \(url.host)"
        items.append(Item(.bookmark(bookmark), title: label, subtitle: subtitle, alternatives: [url.host], keywords: [url.original, folder]))
    }
}

@MainActor
final class Bookmarks {
    private(set) var items = [Item]()
    private(set) var failures = Set<UUID>()
    private(set) var restricted = Set<Browser>()
    private struct Snapshot: Sendable {
        var sources: [BookmarkSource]
        var access = [Browser: BrowserFolderAccess]()
        var items = [Item]()
        var failures = Set<UUID>()
        var restricted = Set<Browser>()
        var digests = [UUID: Data]()
    }
    private let support: URL?
    private var grants = [Browser: Data]()
    private var access = [Browser: BrowserFolderAccess]()
    private var automatic = [Browser]()
    private var reader: Task<Snapshot, Never>?
    private var digests: [UUID: Data] = [:]
    private var watchers = [DispatchSourceFileSystemObject]()
    private var delay: Task<Void, Never>?
    private var token = UUID()
    private(set) var sources = [BookmarkSource]()
    private var lastGoodIDs = [UUID: Set<String>]()
    var onChange: (() -> Void)?
    var onRemoved: ((Set<String>) -> Void)?
    var verifiedSources: Set<UUID> { Set(digests.keys) }
    var loading: Bool { reader != nil }

    func needsAutomation(_ browser: Browser) -> Bool {
        guard automatic.contains(browser), !loading else { return false }
        // Check each profile independently. An empty local file is normal if
        // that same profile also has readable account bookmarks.
        let profiles = Dictionary(grouping: sources.filter { $0.browser == browser }) { $0.location.deletingLastPathComponent() }
        return profiles.isEmpty || profiles.values.contains { files in
            files.contains { failures.contains($0.id) } || files.allSatisfy { lastGoodIDs[$0.id]?.isEmpty != false }
        }
    }

    init(support: URL? = nil) { self.support = support }

    func stop() {
        token = UUID()
        reader?.cancel(); reader = nil
        delay?.cancel(); delay = nil
        watchers.forEach { $0.cancel() }
        watchers = []
        items = []
        failures = []
        restricted = []
        digests = [:]
        lastGoodIDs.removeAll()
        sources = []
        automatic = []
        grants = [:]
        access = [:]
    }

    func update(_ preferences: Preferences) {
        let discover = support == nil ? [] : Browser.allCases.filter(preferences.discoversBookmarks)
        let requested = (preferences.browserFolderGrants ?? [:]).filter { discover.contains($0.key) }
        let manual = preferences.bookmarkSources.filter { preferences.bookmarks[$0.browser, default: .off] != .off }
        let active = manual + sources.filter { automatic.contains($0.browser) && discover.contains($0.browser) }
        if sources != active || discover != automatic || grants != requested {
            access = access.filter { requested[$0.key] == grants[$0.key] }
            grants = requested
            automatic = discover
            token = UUID()
            reader?.cancel(); reader = nil
            delay?.cancel(); delay = nil
            watchers.forEach { $0.cancel() }
            watchers.removeAll()
            let allowed = Set(active.map(\.id))
            var removed = Set<String>()
            for source in lastGoodIDs.keys.filter({ !allowed.contains($0) }) {
                removed.formUnion(lastGoodIDs.removeValue(forKey: source) ?? [])
            }
            items.removeAll { item in
                guard case .bookmark(let mark) = item.object else { return true }
                return !allowed.contains(mark.sourceID)
            }
            digests = digests.filter { allowed.contains($0.key) }
            failures.formIntersection(allowed)
            restricted.removeAll()
            sources = active
            if !removed.isEmpty { onRemoved?(removed) }
            onChange?()
        }
        guard !active.isEmpty || !automatic.isEmpty else { return }
        reload()
    }

    private func reload() {
        reader?.cancel()
        let request = UUID()
        let manual = sources.filter { !automatic.contains($0.browser) }
        token = request
        let job = Task.detached(priority: .utility) { [support, automatic, grants, access] in
            var result = Snapshot(sources: manual)
            result.access = access
            if let support {
                for browser in automatic {
                    if let grant = grants[browser], result.access[browser] == nil {
                        result.access[browser] = BrowserFolderAccess(grant: grant, browser: browser, support: support)
                    }
                    do {
                        for profile in try BookmarkSource.profileFolders(browser, support: support) {
                            if Task.isCancelled { break }
                            result.sources += BookmarkSource.profileFiles(browser, in: profile)
                        }
                    } catch CocoaError.fileReadNoPermission { result.restricted.insert(browser) }
                    catch { continue } // The browser may not be installed.
                }
            }
            for source in result.sources {
                if Task.isCancelled { break }
                var reader = BookmarkReader(source)
                do {
                    result.items += try reader.read()
                    result.digests[source.id] = reader.digest
                } catch {
                    if error as? BookmarkError == .denied { result.restricted.insert(source.browser) }
                    result.failures.insert(source.id)
                }
            }
            return result
        }
        reader = job
        Task { [weak self] in
            let result = await job.value
            guard let self, request == token, !job.isCancelled else { return }
            reader = nil
            access = result.access
            sources = result.sources
            items = result.items
            failures = result.failures
            restricted = result.restricted
            digests = result.digests
            // A missing or malformed snapshot disables actions but cannot establish
            // deletion. Only compare IDs when the same source was parsed successfully.
            var live = [UUID: Set<String>]()
            for item in items {
                guard case .bookmark(let mark) = item.object else { continue }
                live[mark.sourceID, default: []].insert(item.id)
            }
            var removed = Set<String>()
            for source in digests.keys {
                let current = live[source] ?? []
                removed.formUnion((lastGoodIDs[source] ?? []).subtracting(current))
                lastGoodIDs[source] = current
            }
            if !removed.isEmpty { onRemoved?(removed) }
            watch()
            onChange?()
        }
    }

    private func watch() {
        watchers.forEach { $0.cancel() }
        watchers = []
        for source in sources {
            let fd = open(source.location.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .attrib, .revoke], queue: .main)
            watcher.setCancelHandler { close(fd) }
            watcher.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.delay?.cancel()
                    self?.delay = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(350))
                        if !Task.isCancelled { self?.reload() }
                    }
                }
            }
            watchers.append(watcher)
            watcher.resume()
        }
    }

    func validate(_ item: Item) async -> Bool {
        guard case .bookmark(let bookmark) = item.object, let source = sources.first(where: { $0.id == bookmark.sourceID }),
              let digest = digests[source.id], items.contains(where: { $0.object == item.object }) else { return false }
        let expected = token
        let valid = await Task.detached(priority: .userInitiated) {
            guard let data = try? BookmarkReader(source).snapshot() else { return false }
            return Data(SHA256.hash(data: data)) == digest
        }.value
        guard token == expected else { return false }
        if !valid { reload() }
        return valid
    }
}
