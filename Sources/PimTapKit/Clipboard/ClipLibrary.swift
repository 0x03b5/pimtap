import Foundation

struct ClipOptions: Codable, Sendable {
    var recording = false
    var days = 7
    var count = 200
    var excluded = [String]()
    var shortcut: Shortcut? = .clipboard
    // Missing in existing preferences. This only changes recording, never paste targets.
    var unfiltered: Bool?
    var filtersCopies: Bool { unfiltered != true }

    func excludes(_ bundle: String) -> Bool {
        let name = bundle.lowercased()
        return name.isEmpty || ["com.apple.passwords", "com.apple.keychainaccess", "com.agilebits.", "com.1password.",
                                "com.bitwarden.", "org.keepassxc."].contains(where: name.hasPrefix) ||
            excluded.contains { $0.lowercased() == name }
    }
}

struct ClipGroup: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var color: Int
}

enum ClipScope: Equatable {
    case all, history, snippets, group(UUID)
}

struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var date = Date()
    var group: UUID?
    var title = ""
    var source = ""
    var sourceName: String?
    var text = ""
    var png: Data?
    var rtf: Data?
    var isSnippet: Bool { group != nil }
    var isLink: Bool { (text.hasPrefix("https://") || text.hasPrefix("http://")) && !text.contains(where: \.isWhitespace) }
    var kindKey: String {
        if png != nil { return "clipLibrary.image" }
        if rtf != nil { return "clipLibrary.richText" }
        if isLink { return "clipLibrary.link" }
        return "clipLibrary.text"
    }
    var kind: String { L.text(kindKey) }
    var summary: String {
        if let png { return L.text("clipLibrary.imageLabel", Int64(png.count).formatted(.byteCount(style: .file).locale(L.locale))) }
        return text.prefix(240).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    var bytes: Int { text.utf8.count + (png?.count ?? 0) + (rtf?.count ?? 0) }
    var valid: Bool {
        title.count <= 120 && text.utf8.count <= 512 * 1024 && (rtf?.count ?? 0) <= 1024 * 1024 &&
        (png.map { $0.count <= 6 * 1024 * 1024 && !$0.isEmpty && text.isEmpty && rtf == nil } ?? !text.isEmpty)
    }
    func sameContent(_ other: Clip) -> Bool {
        text.utf8.elementsEqual(other.text.utf8) && png == other.png && rtf == other.rtf
    }
}

struct Snippets: Codable {
    // Existing files may legitimately contain groups named All or Clipboard.
    // Reserve those labels only when creating or renaming a group.
    static func reservedGroupName(_ name: String) -> Bool {
        let normalized = Text.normalized(name)
        return ["en", "zh-Hans"].contains { language in
            ["clipSurface.all", "clipLibrary.clipboard"].contains { key in
                Text.normalized(L.translation(key, in: language)) == normalized
            }
        }
    }

    var groups = [ClipGroup(name: L.text("clipLibrary.favorites"), color: 0)]
    var items = [Clip]()

    var valid: Bool {
        let ids = Set(groups.map(\.id))
        return !groups.isEmpty && ids.count == groups.count && Set(items.map(\.id)).count == items.count &&
            Set(groups.map { Text.normalized($0.name) }).count == groups.count &&
            groups.allSatisfy { !["", "全部", "剪贴板"].contains(Text.normalized($0.name)) && $0.name.count <= 32 } &&
            items.allSatisfy { $0.valid && $0.group.map(ids.contains) == true && $0.source.isEmpty && $0.sourceName == nil }
    }

    mutating func removeGroup(_ id: UUID) {
        guard let fallback = groups.first(where: { $0.id != id }) else { return }
        groups.removeAll { $0.id == id }
        for i in items.indices where items[i].group == id { items[i].group = fallback.id }
    }

    mutating func move(_ id: UUID, to target: UUID) {
        guard let from = groups.firstIndex(where: { $0.id == id }), let to = groups.firstIndex(where: { $0.id == target }) else { return }
        groups.insert(groups.remove(at: from), at: to)
    }
}

// The two snapshots own their image bytes independently. Expiry and clearing
// history can never leave a dangling image reference in a saved snippet.
@MainActor
final class ClipLibrary {
    private let directory: URL
    static func hasHistory(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("Clipboard.noindex/History.plist").path)
    }
    private var historyFile: URL { directory.appendingPathComponent("History.plist") }
    private var snippetFile: URL { directory.appendingPathComponent("Snippets.plist") }
    private let snippetsEnabled: Bool
    private var loadedSnippets: Snippets?
    var saved: Snippets {
        if let loadedSnippets { return loadedSnippets }
        let saved: Snippets = snippetsEnabled ? read(snippetFile, valid: { $0.valid }) ?? Snippets() : Snippets()
        loadedSnippets = saved
        return saved
    }

    func unloadSnippets() {
        loadedSnippets = nil
        readings.removeAll()
    }
    private(set) var history = [Clip]()
    private(set) var problem: String?
    private var unreadable = Set<URL>()
    private var readings = [UUID: [String]]()

    init(directory: URL, historyEnabled: Bool = true, snippetsEnabled: Bool = true, deferSnippets: Bool = false) {
        self.directory = directory.appendingPathComponent("Clipboard.noindex", isDirectory: true)
        self.snippetsEnabled = snippetsEnabled
        if snippetsEnabled && !deferSnippets { _ = saved }
        if historyEnabled, let data: [Clip] = read(historyFile, valid: { clips in
            Set(clips.map(\.id)).count == clips.count && clips.allSatisfy { !$0.isSnippet && $0.valid }
        }) { history = data }
    }

    private func read<T: Decodable>(_ file: URL, valid: (T) -> Bool) -> T? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let value = try? Self.decode(T.self, from: file), valid(value) else {
            unreadable.insert(file)
            problem = L.text("clipLibrary.someItemsCouldnTBe")
            return nil
        }
        return value
    }

    static func decode<T: Decodable>(_ type: T.Type, from file: URL) throws -> T {
        guard file.localPath == file.resolvingSymlinksInPath().localPath,
              let disk = DiskObject.read(file), disk.kind == .file, !disk.isPlaceholder, disk.size <= 96 * 1024 * 1024 else {
            throw CocoaError(.fileReadUnknown)
        }
        return try PropertyListDecoder().decode(type, from: Data(contentsOf: file))
    }

    private func write(_ value: some Encodable, to file: URL) -> Bool {
        guard !unreadable.contains(file), directory.localPath == directory.resolvingSymlinksInPath().localPath else {
            problem = L.text("clipLibrary.canTReadTheFile")
            return false
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let bytes = try PropertyListEncoder().encode(value)
            guard bytes.count <= 96 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
            try PreferenceStore.writePrivate(bytes, to: file)
            problem = nil
            return true
        } catch {
            problem = L.text("clipLibrary.canTSaveCheckFolder")
            return false
        }
    }

    @discardableResult
    func edit(_ change: (inout Snippets) -> Void) -> Bool {
        guard snippetsEnabled else { return false }
        var next = saved
        change(&next)
        guard next.valid, Set(next.items.map(\.id)).isDisjoint(with: history.map(\.id)) else {
            problem = L.text("clipLibrary.checkContentSizeGroupNames")
            return false
        }
        guard write(next, to: snippetFile) else { return false }
        loadedSnippets = next
        readings.removeAll()
        return true
    }

    @discardableResult
    func save(_ clip: Clip, group: UUID, now: Date = Date()) -> UUID? {
        var copy = clip
        if !clip.isSnippet { copy.id = UUID() }
        copy.group = group
        copy.source = ""
        copy.sourceName = nil
        copy.date = now
        return edit { data in
            data.items.removeAll { $0.id == copy.id }
            data.items.insert(copy, at: 0)
        } ? copy.id : nil
    }

    @discardableResult
    func delete(_ clip: Clip) -> Bool {
        if clip.isSnippet { return edit { $0.items.removeAll { $0.id == clip.id } } }
        return replace(history.filter { $0.id != clip.id })
    }

    func clear() -> Bool { replace([]) }

    private func replace(_ next: [Clip]) -> Bool {
        guard write(next, to: historyFile) else { return false }
        history = next
        readings.removeAll()
        return true
    }

    @discardableResult
    func refresh(_ options: ClipOptions, adding clip: Clip? = nil, now: Date = Date()) -> Bool {
        var next = history
        let cutoff = now.addingTimeInterval(-Double(max(1, options.days)) * 86400)
        next.removeAll { $0.date <= cutoff }
        if var clip, clip.valid, !clip.isSnippet, options.recording {
            if let i = next.firstIndex(where: { $0.sameContent(clip) }) { clip.id = next.remove(at: i).id }
            clip.date = now
            next.insert(clip, at: 0)
        }
        var budget = 24 * 1024 * 1024
        next = Array(next.prefix(max(1, options.count)).prefix { budget -= $0.bytes; return budget >= 0 })
        guard next != history else { return false }
        if !replace(next) {
            // A failed disk cleanup must never make an expired row usable.
            let oldCount = history.count
            history.removeAll { $0.date <= cutoff }
            if history.count != oldCount { readings.removeAll(); return true }
            return false
        }
        return true
    }

    func rows(_ scope: ClipScope, search: String) -> [Clip] {
        let rows: [Clip] = switch scope {
        case .all: (history + saved.items).sorted { $0.date > $1.date }
        case .history: history
        case .snippets: saved.items.sorted { $0.date > $1.date }
        case .group(let id): saved.items.filter { $0.group == id }
        }
        let terms = Text.normalized(search).split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return rows }
        return rows.filter { row in
            let group = saved.groups.first { $0.id == row.group }?.name
            var fields = [row.title, row.source, row.sourceName ?? "", group ?? ""]
            for language in ["en", "zh-Hans"] {
                fields.append(L.translation(row.kindKey, in: language))
                if group == nil { fields.append(L.translation("clipLibrary.clipboard", in: language)) }
            }
            return terms.allSatisfy { term in
                if fields.contains(where: { $0.localizedStandardContains(term) }) || row.text.localizedStandardContains(term) { return true }
                if readings[row.id] == nil { readings[row.id] = (fields + [String(row.text.prefix(64))]).flatMap(Text.readings) }
                return readings[row.id]?.contains(where: { $0.contains(term) }) == true
            }
        }
    }
}
