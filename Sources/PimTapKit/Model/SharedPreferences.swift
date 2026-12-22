import Darwin
import Foundation

// A separate, positive list of fields. Never encode Preferences, SavedTarget,
// a folder grant or an application path into a file intended for another Mac.
struct SharedPreferences: Codable, Equatable, Sendable {
    static func validID(_ id: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        return !id.isEmpty && id.utf8.count <= 255 && id.unicodeScalars.allSatisfy(allowed.contains)
    }

    struct Configuration: Codable, Equatable, Sendable {
        let mode: Mode
        let mouseScreen: Bool
        let directCalculation: Bool
        let showThumbnails: Bool
        let learning: Bool
        let launcher: Shortcut?
        var shortcuts: [String: Shortcut] = [:]

        var valid: Bool {
            let keys = Array(shortcuts.values) + [launcher].compactMap { $0 }
            return shortcuts.keys.allSatisfy(SharedPreferences.validID) &&
                Set(shortcuts.keys.map { $0.lowercased() }).count == shortcuts.count &&
                keys.allSatisfy { $0.problem == nil } && Set(keys).count == keys.count
        }
    }

    struct AppAlias: Codable, Equatable, Sendable {
        let bundleID: String
        let alias: String

        var valid: Bool {
            let normalized = Text.normalized(alias)
            return SharedPreferences.validID(bundleID) &&
                !normalized.isEmpty && alias.count <= 64 && alias.utf8.count <= 256 &&
                alias == alias.trimmingCharacters(in: .whitespacesAndNewlines) &&
                !normalized.hasPrefix(",") && !normalized.hasPrefix("'") &&
                !normalized.contains(where: { "/\\:".contains($0) }) &&
                !alias.unicodeScalars.contains { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) } &&
                !Query(normalized).isPath && !WebAddress.looksLikeAddress(normalized)
        }
    }

    enum Problem: String, Error {
        case invalid = "文件格式不受支持，或包含重复、无效的项目。"
        case unavailable = "请选择不超过 256 KB 的本地 JSON 文件，不支持占位文件或符号链接。"
        case overflow = "配置过大或应用超过 256 个，请减少选择。"
        case stale = "本机应用或配置已变化，未写入任何设置。请重新预览。"
        case conflict = "快捷键已被占用或无法注册，请取消勾选冲突项再试。"
        case readOnly = "本机设置处于只读保护状态。"
        case pinLimit = "合并后超过 20 个固定项，请减少选择或先取消部分本机固定项。"
        case scope = "请同时勾选固定项所在的搜索目录，或取消该固定项。"
        case exclusionConflict = "所选排除设置会移除本机记录，请先确认影响范围。"
        case excludedPin = "所选固定项与排除设置冲突，请取消其中一项再试。"
        case save = "未能保存，请检查目录权限或磁盘空间。"

        var displayName: String {
            switch self {
            case .invalid: L.text("sharedPreferences.unsupportedFormatOrDuplicateOr")
            case .unavailable: L.text("sharedPreferences.chooseALocalJsonFile")
            case .overflow: L.text("sharedPreferences.settingsAreTooLargeOr")
            case .stale: L.text("sharedPreferences.appsOrSettingsChangedNothing")
            case .conflict: L.text("sharedPreferences.aShortcutIsUnavailableDeselect")
            case .readOnly: L.text("sharedPreferences.localSettingsAreReadOnly")
            case .pinLimit: L.text("sharedPreferences.thisWouldExceed20Pins")
            case .scope: L.text("sharedPreferences.selectTheSearchFolderContaining")
            case .exclusionConflict: L.text("sharedPreferences.theseExclusionsRemoveLocalRecords")
            case .excludedPin: L.text("sharedPreferences.aPinConflictsWithAn")
            case .save: L.text("sharedPreferences.canTSaveCheckFolder")
            }
        }
    }

    static let maxBytes = 256 * 1024
    static let maxAliases = 256
    let portableSchema: Int
    let expanded: Bool
    let keyboardNavigation: Bool
    let applications: [AppAlias]
    var configuration: Configuration?
    var locations: [BackupLocation]?
    var exclusions: [BackupExclusion]?

    // V1 remains available for sharing aliases without other configuration.
    struct Export: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            let app: DiskObject
            let bundleID: String
            let alias: AppAlias?
            let shortcut: Shortcut?
        }
        let expanded: Bool
        let keyboardNavigation: Bool
        let configuration: Configuration?
        let locations: [BackupLocation]
        let exclusions: [BackupExclusion]
        let rows: [Row]
        let skipped: Int

        init(_ prefs: Preferences, applications: [Item], includeConfiguration: Bool = false,
             includeLocations: Bool = true, includeExclusions: Bool = true) {
            expanded = prefs.expanded
            keyboardNavigation = prefs.keyboardNavigation
            configuration = includeConfiguration ? Configuration(mode: prefs.mode, mouseScreen: prefs.mouseScreen,
                directCalculation: prefs.directCalculation == true, showThumbnails: prefs.showThumbnails,
                learning: prefs.learning, launcher: prefs.shortcut) : nil
            let catalog = PreferenceImport.Catalog(prefs, applications)
            locations = includeConfiguration && includeLocations ? BackupLocation.export(prefs, catalog: catalog) : []
            exclusions = includeConfiguration && includeExclusions ? BackupExclusion.export(prefs) : []
            let bindings = prefs.bindings.filter { $0.target.disk?.kind == .app && ($0.alias != nil || includeConfiguration && $0.shortcut != nil) }
            // Count copies before pruning unsupported aliases. Otherwise a
            // private path-like alias on the second copy hides its existence.
            let copies = Dictionary(grouping: bindings, by: { $0.target.disk?.bundleID?.lowercased() ?? "" })
            rows = bindings.compactMap { binding -> Row? in
                guard let saved = binding.target.disk, let id = saved.bundleID, SharedPreferences.validID(id),
                      copies[id.lowercased()]?.count == 1, let app = catalog.apps[id.lowercased()]?.first,
                      app.id == saved.id, app.identity == saved.identity, catalog.valid(app) else { return nil }
                let alias = binding.alias.map { AppAlias(bundleID: id, alias: $0) }
                let shortcut = includeConfiguration ? binding.shortcut : nil
                guard alias?.valid != false, shortcut?.problem == nil else { return nil }
                return Row(app: app, bundleID: id, alias: alias, shortcut: shortcut)
            }.sorted { $0.bundleID < $1.bundleID }
            let locationCount = includeConfiguration && includeLocations ? prefs.fileRoots.count + prefs.pins.count : 0
            let exclusionCount = includeConfiguration && includeExclusions ? prefs.excludedPaths.count + 2 : 0
            skipped = bindings.count - rows.count + locationCount - locations.count + exclusionCount - exclusions.count
        }

        func file(including selection: IndexSet, locations selectedLocations: IndexSet? = nil,
                  exclusions selectedExclusions: IndexSet? = nil) throws -> SharedPreferences {
            guard selection.allSatisfy(rows.indices.contains) else { throw Problem.stale }
            guard selection.count <= maxAliases else { throw Problem.overflow }
            var options = configuration
            for index in selection { options?.shortcuts[rows[index].bundleID] = rows[index].shortcut }
            let indices = selectedLocations ?? IndexSet(locations.indices)
            guard indices.allSatisfy(locations.indices.contains) else { throw Problem.stale }
            let selected = indices.map { locations[$0] }
            let rules = selectedExclusions ?? IndexSet(exclusions.indices)
            guard rules.allSatisfy(exclusions.indices.contains) else { throw Problem.stale }
            let version = !rules.isEmpty ? 4 : (!selected.isEmpty ? 3 : (options == nil ? 1 : 2))
            let result = SharedPreferences(portableSchema: version, expanded: expanded, keyboardNavigation: keyboardNavigation,
                                           applications: selection.compactMap { rows[$0].alias }, configuration: options,
                                           locations: selected.isEmpty ? nil : selected,
                                           exclusions: rules.isEmpty ? nil : rules.map { exclusions[$0] })
            guard result.valid else { throw Problem.invalid }
            return result
        }
    }

    private var valid: Bool {
        if let locations {
            guard configuration != nil, !locations.isEmpty, BackupLocation.valid(locations) else { return false }
        }
        if let exclusions {
            guard portableSchema == 4, configuration != nil, BackupExclusion.valid(exclusions) else { return false }
        } else if portableSchema != (locations != nil ? 3 : (configuration == nil ? 1 : 2)) { return false }
        guard configuration?.valid != false,
              applications.count <= Self.maxAliases, applications.allSatisfy(\.valid) else { return false }
        let ids = Set(applications.map { $0.bundleID.lowercased() })
        let hotKeys = configuration?.shortcuts.keys.map { $0.lowercased() } ?? []
        return ids.union(hotKeys).count <= Self.maxAliases && ids.count == applications.count &&
            Set(applications.map { Text.normalized($0.alias) }).count == applications.count
    }

    func encoded() throws -> Data {
        guard valid else { throw Problem.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(self)
        guard data.count <= Self.maxBytes else { throw Problem.overflow }
        return data
    }

    static func decode(_ bytes: Data) throws -> Self {
        // Reject unknown fields, including nested fields, rather than silently
        // accepting a local settings file or a future interchange format.
        guard bytes.count <= maxBytes, let result = try? JSONDecoder().decode(Self.self, from: bytes), result.valid,
              let raw = try? JSONSerialization.jsonObject(with: bytes) as? NSDictionary,
              let expected = try? JSONSerialization.jsonObject(with: result.encoded()) as? NSDictionary,
              raw.isEqual(expected) else { throw Problem.invalid }
        return result
    }

    static func read(_ url: URL) throws -> Self {
        try decode(readBytes(url))
    }

    static func readBytes(_ url: URL, maxBytes: Int = Self.maxBytes) throws -> Data {
        guard url.isFileURL, url.resolvingSymlinksInPath().localPath == url.localPath,
              let file = DiskObject.read(url), file.kind == .file, !file.isPlaceholder,
              file.size > 0, file.size <= maxBytes else { throw Problem.unavailable }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw Problem.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              FileIdentity(url: url, info: info) == file.identity,
              let data = try handle.read(upToCount: maxBytes + 1), data.count == file.size,
              file.refreshed() == file else { throw Problem.unavailable }
        return data
    }

    func write(_ url: URL, excluding settings: URL) throws {
        try Self.writeExport(encoded(), to: url, excluding: settings)
    }

    static func writeExport(_ data: Data, to url: URL, excluding settings: URL) throws {
        let parent = url.deletingLastPathComponent()
        guard url.isFileURL, !url.isInside(settings, ignoringCase: true),
              parent.resolvingSymlinksInPath().localPath == parent.localPath,
              let folder = DiskObject.read(parent), folder.kind == .folder, !folder.isPlaceholder else { throw Problem.save }
        var info = stat()
        if lstat(url.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0 else { throw Problem.save }
        } else if errno != ENOENT { throw Problem.save }
        try PreferenceStore.writePrivate(data, to: url)
    }
}
