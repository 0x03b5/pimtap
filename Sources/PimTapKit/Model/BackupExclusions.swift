import Foundation

// Exclusions narrow searches. They are plain settings and never confer access
// to the paths in the archive, even when those paths are currently offline.
struct BackupExclusion: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case directory, suffixes, folders }
    let kind: Kind
    let value: String

    var title: String {
        switch kind {
        case .directory: L.text("backupExclusions.excludedFolder")
        case .suffixes: L.text("backupExclusions.excludedExtensions")
        case .folders: L.text("backupExclusions.excludedFolderNames")
        }
    }

    static func display(_ text: String) -> String {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L.text("backupExclusions.none") }
        return text.components(separatedBy: .newlines).joined(separator: L.text("clipDialogs.comma"))
    }

    var valid: Bool {
        if kind == .directory { return BackupLocation(kind: .search, value: value).valid }
        // Keep comma variants, whitespace and empty fields intact. An explicit
        // empty rule and a field omitted from the backup have different meanings.
        return !value.unicodeScalars.contains { scalar in
            scalar.properties.isBidiControl || (CharacterSet.controlCharacters.contains(scalar) && !"\n\r\t".unicodeScalars.contains(scalar))
        }
    }

    static func valid(_ entries: [Self]) -> Bool {
        var paths = Set<String>(), rules = Set<Kind>()
        guard !entries.isEmpty, entries.count <= 258 else { return false }
        for entry in entries {
            guard entry.valid else { return false }
            if entry.kind == .directory {
                let path = BackupLocation(kind: .search, value: entry.value).url.localPath.lowercased()
                guard paths.insert(path).inserted else { return false }
            } else if !rules.insert(entry.kind).inserted { return false }
        }
        return paths.count <= 256
    }

    static func export(_ prefs: Preferences) -> [Self] {
        var seen = Set<String>()
        let paths = prefs.excludedPaths.compactMap { url -> Self? in
            guard url.isFileURL, seen.insert(url.localPath.lowercased()).inserted else { return nil }
            return Self(kind: .directory, value: BackupLocation.path(url))
        }
        return (paths + [Self(kind: .suffixes, value: prefs.excludedSuffixes),
                         Self(kind: .folders, value: prefs.excludedFolders)]).filter(\.valid)
    }
}

extension LocationRestore {
    struct Exclusion {
        let entry: BackupExclusion
        let directory: URL?
        let previous: String?

        var detail: String {
            if let directory { return BackupLocation.path(directory) }
            return BackupExclusion.display(previous ?? "") + "  →  " + BackupExclusion.display(entry.value)
        }

        static func changes(_ entries: [BackupExclusion], local: Preferences, resolve: (URL) -> URL) -> [Self] {
            var excluded = Set(local.excludedPaths.map { $0.localPath.lowercased() })
            return entries.compactMap { entry in
                if entry.kind == .directory {
                    let url = resolve(BackupLocation(kind: .search, value: entry.value).url)
                    guard excluded.insert(url.localPath.lowercased()).inserted else { return nil }
                    return Self(entry: entry, directory: url, previous: nil)
                }
                let previous = entry.kind == .suffixes ? local.excludedSuffixes : local.excludedFolders
                guard previous != entry.value else { return nil }
                return Self(entry: entry, directory: nil, previous: previous)
            }
        }

        func apply(to prefs: inout Preferences) {
            switch entry.kind {
            case .directory: if let directory { prefs.excludedPaths.append(directory) }
            case .suffixes: prefs.excludedSuffixes = entry.value
            case .folders: prefs.excludedFolders = entry.value
            }
        }
    }

    // Keep the exact affected objects in the in-memory receipt. Even if the
    // counts stay the same, a different set of removals needs fresh consent.
    struct Removals: Equatable {
        struct RemovedBinding: Equatable {
            let index: Int
            let binding: Binding
        }
        let pins: [DiskObject]
        let recents: [DiskObject]
        let bindings: [RemovedBinding]
        var isEmpty: Bool { pins.isEmpty && recents.isEmpty && bindings.isEmpty }
        var warning: String {
            var items = [String]()
            if !pins.isEmpty { items.append(L.text("backupExclusions.pins", pins.count)) }
            if !recents.isEmpty { items.append(L.text("backupExclusions.recentItems", recents.count)) }
            if !bindings.isEmpty { items.append(L.text("backupExclusions.aliasOrShortcutBindings", bindings.count)) }
            return L.text("backupExclusions.thisRemovesFilesWillBe", items.formatted(.list(type: .and).locale(L.locale)))
        }

        init(_ prefs: Preferences) {
            let policy = prefs.filePolicy
            func blocked(_ disk: DiskObject) -> Bool {
                disk.kind != .app && !policy.allowed(disk.url, folder: disk.kind == .folder)
            }
            pins = prefs.pins.filter(blocked)
            recents = prefs.recents.filter(blocked)
            bindings = prefs.bindings.enumerated().compactMap { index, binding in
                guard let disk = binding.target.disk, blocked(disk) else { return nil }
                return RemovedBinding(index: index, binding: binding)
            }
        }
    }

    func impact(of selection: IndexSet, in prefs: Preferences) -> Removals? {
        guard !selection.isEmpty, selection.allSatisfy(exclusions.indices.contains) else { return nil }
        var next = prefs
        for index in selection { exclusions[index].apply(to: &next) }
        let removed = Removals(next)
        return removed.isEmpty ? nil : removed
    }
}
