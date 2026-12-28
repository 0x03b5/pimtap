import Darwin
import Foundation

enum Visibility: String, Codable, CaseIterable, Sendable {
    case off = "关闭", scope = "仅范围", direct = "主框直搜"

    var displayName: String {
        switch self {
        case .off: L.text("preferences.off")
        case .scope: L.text("preferences.scopeOnly")
        case .direct: L.text("preferences.mainSearch")
        }
    }

    func allows(_ scope: Scope, _ browser: Browser, category: Category) -> Bool {
        if self == .off { return false }
        if self == .direct && (scope == .root || scope == .category(.all)) { return true }
        return scope == .category(category) || scope == .browser(browser)
    }
}

struct BookmarkSource: Codable, Hashable, Sendable {
    let id: UUID
    let location: URL
    let browser: Browser
    let profile: String
}

struct SavedTarget: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let disk: DiskObject?
    let source: UUID?
    var automaticBrowser: Browser?

    init(_ item: Item) {
        id = item.id
        disk = item.object.local
        if case .bookmark(let mark) = item.object {
            source = mark.sourceID
            title = mark.browser.rawValue + " · " + mark.profile
        } else {
            source = nil
            title = item.title
        }
    }
}

struct Binding: Codable, Equatable, Sendable {
    let target: SavedTarget
    var alias: String?
    var shortcut: Shortcut?
}

struct Preferences: Codable, Sendable {
    static func read(from file: URL) throws -> Preferences {
        let loaded = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: file))
        guard loaded.schema == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return loaded
    }

    var schema = 1
    var configured = false
    var shortcut: Shortcut?
    var languageKeys: [String: Shortcut]?
    var languageServices: LanguageServices?
    var captureKey: Shortcut?
    var captureDirectory: URL?
    var captureAutoSnap: Bool?
    var autoSnapEnabled: Bool { captureAutoSnap ?? true }
    var mode: Mode = .mixed
    var expanded = false
    // Local display preference. Older configurations omit the key.
    var glassTransparency: Int?
    var mouseScreen = true
    var recentEnabled = false
    var recents: [DiskObject] = []
    var pins: [DiskObject] = []
    var bindings: [Binding] = []
    var searchHome = true
    var fileRoots: [URL] = []
    var appRoots: [URL] = []
    var chosenRoots: [DiskObject]?
    var excludedPaths: [URL] = []
    var excludedSuffixes = ""
    var excludedFolders = "node_modules, DerivedData, __pycache__"
    var bookmarkSources: [BookmarkSource] = []
    var webBrowserID: String?
    var searchEngineID: String?
    var websiteShortcuts: [WebsiteShortcut]?
    // Local-only, read-only security-scoped bookmarks for the standard browser folders.
    var browserFolderGrants: [Browser: Data]?
    var bookmarks: [Browser: Visibility] = [:]
    var tabs: [Browser: Visibility] = [:]
    var learning = true
    var showThumbnails = true
    var keyboardNavigation = false
    // Device-local. Missing keys preserve existing features and add no plugins.
    var disabledFeatures: Set<String>?
    var pluginStates: [String: Bool]?
    var pluginReceipts: [String: SignedPluginData]?
    var pluginAutoImport: Bool?
    var directCalculation: Bool?
    var terminalSettings: TerminalSettings?
    var terminal: TerminalSettings {
        get { terminalSettings ?? TerminalSettings() }
        set { terminalSettings = newValue }
    }
    var clipSettings: ClipOptions?
    var clips: ClipOptions {
        get { clipSettings ?? ClipOptions() }
        set { clipSettings = newValue }
    }
    var cloudBackup: CloudBackup?

    func discoversBookmarks(_ browser: Browser) -> Bool {
        browser != .safari && bookmarks[browser, default: .off] != .off && !bookmarkSources.contains { $0.browser == browser }
    }

    var aliases: [String: String] {
        var result: [String: String] = [:]
        for binding in bindings {
            if let name = binding.alias { result[Text.normalized(name)] = binding.target.id }
        }
        return result
    }

    var knownFiles: [DiskObject] {
        var seen = Set<String>()
        let roots = (chosenRoots ?? []).filter { fileRoots.contains($0.url) && filePolicy.allowed($0.url, folder: true) }
        return (pins + recents + bindings.compactMap(\.target.disk) + roots).filter { $0.kind != .app && seen.insert($0.id).inserted }
    }

    var applicationPolicy: FilePolicy {
        FilePolicy(roots: AppCatalog.defaults + appRoots, boundRoots: (chosenRoots ?? []).filter { appRoots.contains($0.url) })
    }

    var filePolicy: FilePolicy {
        func tokens(_ text: String) -> [String] {
            text.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return FilePolicy(roots: fileRoots + (searchHome ? [FilePolicy.home] : []), excludes: excludedPaths,
                          excludedSuffixes: Set(tokens(excludedSuffixes.lowercased()).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }),
                          excludedFolders: Set(tokens(excludedFolders)), boundRoots: (chosenRoots ?? []).filter { fileRoots.contains($0.url) },
                          access: searchHome ? .home : .selected)
    }

    mutating func addRoot(_ disk: DiskObject, to path: WritableKeyPath<Preferences, [URL]>) {
        guard disk.kind == .folder && !disk.isPlaceholder else { return }
        if !self[keyPath: path].contains(disk.url) { self[keyPath: path].append(disk.url) }
        guard path == \.fileRoots || path == \.appRoots else { return }
        var known = chosenRoots ?? []
        known.removeAll { $0.url == disk.url }
        known.append(disk)
        chosenRoots = known
    }

    mutating func editBinding(for item: Item, _ edit: (inout Binding) -> Void) {
        let index = bindings.firstIndex { $0.target.id == item.id }
        let saved = index.map { bindings[$0] }
        // Explicitly saving a verified item can renew its identity after an
        // application update. Keep the other binding and a stable row order.
        var target = SavedTarget(item)
        if case .bookmark(let mark) = item.object, discoversBookmarks(mark.browser) { target.automaticBrowser = mark.browser }
        var binding = Binding(target: target, alias: saved?.alias, shortcut: saved?.shortcut)
        edit(&binding)
        if binding.alias == nil && binding.shortcut == nil {
            if let index { bindings.remove(at: index) }
        } else if let index { bindings[index] = binding }
        else { bindings.append(binding) }
    }

    mutating func remember(_ object: DiskObject) {
        guard recentEnabled && object.canRemember && !pins.contains(where: { $0.id == object.id }) else { return }
        recents.removeAll { $0.id == object.id }
        recents.insert(object, at: 0)
        recents = Array(recents.prefix(5))
    }

    mutating func togglePin(_ object: DiskObject) -> Bool {
        if let index = pins.firstIndex(where: { $0.id == object.id }) {
            pins.remove(at: index)
        } else {
            guard pins.count < 20, object.canRemember else { return false }
            pins.append(object)
            recents.removeAll { $0.id == object.id }
        }
        return true
    }

    mutating func clearIneligible() {
        let retained = Set(fileRoots + appRoots)
        chosenRoots?.removeAll { !retained.contains($0.url) }
        let policy = filePolicy
        func permitted(_ disk: DiskObject) -> Bool {
            disk.kind == .app || policy.allowed(disk.url, folder: disk.kind == .folder)
        }
        pins.removeAll { !permitted($0) }
        recents.removeAll { !permitted($0) }
        if !recentEnabled { recents = [] }
        let sources = Set(bookmarkSources.filter { bookmarks[$0.browser, default: .off] != .off }.map(\.id))
        let automatic = Set(Browser.allCases.filter(discoversBookmarks))
        browserFolderGrants = browserFolderGrants?.filter { automatic.contains($0.key) }
        if browserFolderGrants?.isEmpty == true { browserFolderGrants = nil }
        bindings.removeAll {
            if let browser = $0.target.automaticBrowser { return !automatic.contains(browser) }
            if let disk = $0.target.disk { return !permitted(disk) }
            return $0.target.source.map { !sources.contains($0) } ?? true
        }
    }
}

@MainActor
final class PreferenceStore {
    lazy var plugins = PluginRegistry(store: self, source: .application)
    let directory: URL
    let diagnostics: DiagnosticLog
    private(set) var value: Preferences
    private(set) var readOnly = false
    var file: URL { directory.appendingPathComponent("settings.json") }
    var didChange: (() -> Void)?
    var onError: ((String) -> Void)?

    convenience init(locations: AppLocations = .current, diagnostics: DiagnosticLog = DiagnosticLog()) {
        do {
            try locations.importPreviousSettings()
            self.init(directory: locations.data, diagnostics: diagnostics)
        } catch {
            self.init(directory: locations.data, readOnly: true, diagnostics: diagnostics)
        }
    }

    init(directory: URL, readOnly: Bool = false, diagnostics: DiagnosticLog = DiagnosticLog()) {
        self.directory = directory
        self.diagnostics = diagnostics
        value = Preferences()
        self.readOnly = readOnly
        guard !readOnly else { diagnostics.record(.settingsReadFailed); return }
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                value = try Preferences.read(from: file)
                value.clearIneligible()
            } catch {
                self.readOnly = true
                diagnostics.record(.settingsReadFailed, code: (error as NSError).code)
            }
        }
    }

    @discardableResult
    func update(_ change: (inout Preferences) -> Void) -> Bool {
        guard !readOnly else {
            onError?(L.text("preferences.canTReadSettingsThe"))
            return false
        }
        var next = value
        change(&next)
        next.clearIneligible()
        do {
            try Self.save(next, to: file)
            value = next
            didChange?()
            return true
        } catch {
            diagnostics.record(.settingsWriteFailed, code: (error as NSError).code)
            onError?(L.text("preferences.settingsWerenTSavedCheck"))
            return false
        }
    }

    static func save(_ value: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try writePrivate(JSONEncoder().encode(value), to: file)
    }

    // Publish only after the complete file has been written privately. A
    // permission error must not report failure after replacing settings.json.
    nonisolated static func writePrivate(_ bytes: Data, to file: URL, replace: Bool = true) throws {
        let temp = file.deletingLastPathComponent().appendingPathComponent(".pimtap-" + UUID().uuidString)
        let fd = open(temp.path, O_CREAT | O_EXCL | O_CLOEXEC | O_WRONLY, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: bytes)
            try handle.close()
            let result = replace ? rename(temp.path, file.path) : renamex_np(temp.path, file.path, UInt32(RENAME_EXCL))
            guard result == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            unlink(temp.path)
            throw error
        }
    }
}
