import Foundation

// The path is a hint for the receiving Mac, never a file identity or a grant.
struct BackupLocation: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case search, file, folder, app }
    let kind: Kind
    let value: String

    var label: String {
        switch kind {
        case .search: L.text("backupLocations.searchFolder")
        case .file: L.text("backupLocations.pinnedFile")
        case .folder: L.text("backupLocations.pinnedFolder")
        case .app: L.text("backupLocations.pinnedApp")
        }
    }

    static func path(_ url: URL) -> String {
        let home = FilePolicy.home
        guard url.isInside(home) else { return url.localPath }
        return "~" + url.localPath.dropFirst(home.localPath.count)
    }

    var valid: Bool {
        if kind == .app { return SharedPreferences.validID(value) }
        guard value.utf8.count <= 4096,
              !value.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }) else { return false }
        if value == "~" || value == "/" { return kind != .file }
        guard value.hasPrefix("/") || value.hasPrefix("~/") else { return false }
        return value.dropFirst(value.hasPrefix("~/") ? 2 : 1).split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    var url: URL {
        let path = value.hasPrefix("~") ? FilePolicy.home.path + value.dropFirst() : value
        return URL(fileURLWithPath: String(path), isDirectory: kind != .file)
    }

    static func valid(_ entries: [Self]) -> Bool {
        let roots = entries.filter { $0.kind == .search }
        let pins = entries.filter { $0.kind != .search }
        return roots.count <= 256 && pins.count <= 20 && entries.allSatisfy(\.valid) &&
            Set(roots.map { $0.url.localPath }).count == roots.count &&
            Set(pins.map { $0.kind == .app ? $0.value.lowercased() : $0.url.localPath }).count == pins.count
    }

    static func export(_ prefs: Preferences, catalog: PreferenceImport.Catalog) -> [Self] {
        var result = prefs.fileRoots.compactMap { url -> Self? in
            guard url.isFileURL else { return nil }
            let entry = Self(kind: .search, value: path(url))
            return entry.valid ? entry : nil
        }
        // Keep the reference when a removable volume is offline. The receiver
        // resolves and verifies the selected target before it can become a pin.
        let policy = prefs.filePolicy
        for disk in prefs.pins where disk.canRemember {
            if disk.kind == .app, let id = disk.bundleID, SharedPreferences.validID(id),
               let app = catalog.apps[id.lowercased()]?.first, app.id == disk.id, app.identity == disk.identity, catalog.valid(app) {
                result.append(Self(kind: .app, value: id))
            } else if disk.kind == .file || disk.kind == .folder, policy.allowed(disk.url, folder: disk.kind == .folder) {
                let entry = Self(kind: disk.kind == .folder ? .folder : .file, value: path(disk.url))
                if entry.valid { result.append(entry) }
            }
        }
        return result
    }
}

struct LocationRestore {
    struct Row {
        let entry: BackupLocation
        let disk: DiskObject
        let mappedRoot: DiskObject?
        var isRoot: Bool { entry.kind == .search }
    }

    // A newly chosen directory is bound to the object selected in NSOpenPanel.
    // Existing search scope can be reused without extending its permissions.
    static func folder(_ url: URL) -> DiskObject? {
        guard url.isFileURL, url.resolvingSymlinksInPath().localPath == url.localPath,
              let disk = DiskObject.read(url), disk.kind == .folder, !disk.isPlaceholder,
              (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == false else { return nil }
        return disk
    }

    let rows: [Row]
    let exclusions: [Exclusion]
    let skipped: [String]
    private let original: State

    init(_ entries: [BackupLocation], exclusions rules: [BackupExclusion], local: Preferences, catalog: PreferenceImport.Catalog,
         mappings: [String: DiskObject]) {
        original = State(local)
        var proposed = local
        var rows = [Row](), skipped = [String](), seen = Set<String>()
        var resolved = [String: DiskObject]()
        for entry in entries where entry.kind == .search {
            let existing = local.fileRoots.first { $0.localPath == entry.url.localPath }
            guard let choice = mappings[entry.value] ?? existing.flatMap(Self.folder),
                  let disk = Self.folder(choice.url), disk.identity == choice.identity,
                  !(local.chosenRoots ?? []).contains(where: { $0.url == disk.url && $0.identity != disk.identity }) else {
                skipped.append(L.text("backupLocations.unselectedOrUnavailable", entry.value)); continue
            }
            resolved[entry.value] = disk
            if !proposed.fileRoots.contains(where: { $0.localPath == disk.url.localPath }) {
                proposed.addRoot(disk, to: \.fileRoots)
                rows.append(Row(entry: entry, disk: disk, mappedRoot: nil))
            }
        }
        let roots = entries.filter { $0.kind == .search && resolved[$0.value] != nil }
            .sorted { $0.url.localPath.count > $1.url.localPath.count }
        func mapped(_ url: URL, folder: Bool) -> (url: URL, root: DiskObject?) {
            guard let parent = roots.first(where: { url.isInside($0.url) }), let root = resolved[parent.value] else { return (url, nil) }
            let suffix = url.localPath.dropFirst(parent.url.localPath.count).drop(while: { $0 == "/" })
            return (suffix.isEmpty ? root.url : root.url.appendingPathComponent(String(suffix), isDirectory: folder), root)
        }
        exclusions = Exclusion.changes(rules, local: local) { mapped($0, folder: true).url }
        let policy = proposed.filePolicy.verified()
        for entry in entries where entry.kind != .search {
            var target: DiskObject?, root: DiskObject?
            if entry.kind == .app {
                if let app = catalog.apps[entry.value.lowercased()]?.first, catalog.valid(app) { target = app }
            } else {
                let url: URL
                (url, root) = mapped(entry.url, folder: entry.kind == .folder)
                if let disk = policy.resolve(url), disk.kind == (entry.kind == .file ? .file : .folder) { target = disk }
            }
            guard let disk = target, disk.canRemember, seen.insert(disk.id).inserted,
                  !local.pins.contains(where: { $0.url == disk.url && $0.id != disk.id }) else {
                skipped.append(L.text("backupLocations.pinUnavailableDuplicatedOrOut", entry.value)); continue
            }
            rows.append(Row(entry: entry, disk: disk, mappedRoot: root))
        }
        if rows.filter({ !$0.isRoot }).map(\.disk.id) == local.pins.map(\.id) { rows.removeAll { !$0.isRoot } }
        self.rows = rows
        self.skipped = skipped
    }

    struct State: Equatable {
        let roots: [URL]
        let chosen: [DiskObject]?
        let pins: [DiskObject]
        let recents: [DiskObject]
        let excludedPaths: [URL]
        let excludedSuffixes: String
        let excludedFolders: String

        init(_ prefs: Preferences) {
            roots = prefs.fileRoots
            chosen = prefs.chosenRoots
            pins = prefs.pins
            recents = prefs.recents
            excludedPaths = prefs.excludedPaths
            excludedSuffixes = prefs.excludedSuffixes
            excludedFolders = prefs.excludedFolders
        }
    }

    struct Edit {
        let before: State
        let after: State
        let count: Int
        let removals: Removals?
        let restoring: Bool
        var reversed: Edit { Edit(before: after, after: before, count: count, removals: removals, restoring: true) }

        func apply(to prefs: inout Preferences, registrations: inout [(HotTarget, Shortcut?)]) throws {
            if before.excludedPaths != after.excludedPaths {
                guard prefs.excludedPaths == before.excludedPaths else { throw SharedPreferences.Problem.stale }
                prefs.excludedPaths = after.excludedPaths
            }
            if before.excludedSuffixes != after.excludedSuffixes {
                guard prefs.excludedSuffixes == before.excludedSuffixes else { throw SharedPreferences.Problem.stale }
                prefs.excludedSuffixes = after.excludedSuffixes
            }
            if before.excludedFolders != after.excludedFolders {
                guard prefs.excludedFolders == before.excludedFolders else { throw SharedPreferences.Problem.stale }
                prefs.excludedFolders = after.excludedFolders
            }
            if before.roots != after.roots {
                guard prefs.fileRoots == before.roots, prefs.chosenRoots == before.chosen else { throw SharedPreferences.Problem.stale }
                prefs.fileRoots = after.roots
                prefs.chosenRoots = after.chosen
            }
            if before.pins != after.pins {
                guard prefs.pins == before.pins else { throw SharedPreferences.Problem.stale }
                prefs.pins = after.pins
            }
            if before.recents != after.recents, prefs.recents == before.recents { prefs.recents = after.recents }
            if let removals, !removals.bindings.isEmpty {
                let policy = prefs.filePolicy.verified()
                for item in removals.bindings {
                    let binding = item.binding
                    if restoring {
                        guard let disk = binding.target.disk, policy.verifiedFile(disk) != nil,
                              !prefs.bindings.contains(where: { $0.target.id == binding.target.id }),
                              binding.alias.map({ prefs.claimedAliases[Text.normalized($0)] == nil }) ?? true else {
                            throw SharedPreferences.Problem.stale
                        }
                        if let key = binding.shortcut, prefs.shortcut == key || prefs.bindings.contains(where: { $0.shortcut == key }) {
                            throw SharedPreferences.Problem.conflict
                        }
                        prefs.bindings.insert(binding, at: min(item.index, prefs.bindings.count))
                    } else {
                        guard let index = prefs.bindings.firstIndex(of: binding) else { throw SharedPreferences.Problem.stale }
                        prefs.bindings.remove(at: index)
                    }
                    if let key = binding.shortcut { registrations.append((.item(binding.target.id), restoring ? key : nil)) }
                }
            }
            // Undo must not silently prune later bindings, pins or history that
            // now depend on the imported directory.
            var cleaned = prefs
            cleaned.clearIneligible()
            guard cleaned.pins == prefs.pins, cleaned.recents == prefs.recents,
                  cleaned.bindings == prefs.bindings else { throw SharedPreferences.Problem.stale }
        }
    }

    func edit(_ selection: IndexSet, exclusions rules: IndexSet, confirming consent: Removals?,
              local: Preferences, catalog: PreferenceImport.Catalog) throws -> Edit? {
        guard !selection.isEmpty || !rules.isEmpty else { return nil }
        guard selection.allSatisfy(rows.indices.contains), rules.allSatisfy(exclusions.indices.contains),
              local.fileRoots == original.roots, local.chosenRoots == original.chosen, local.pins == original.pins,
              local.excludedPaths == original.excludedPaths, local.excludedSuffixes == original.excludedSuffixes,
              local.excludedFolders == original.excludedFolders else { throw SharedPreferences.Problem.stale }
        var proposed = local
        for index in rules { exclusions[index].apply(to: &proposed) }
        let removals = impact(of: rules, in: local)
        guard removals == consent else { throw SharedPreferences.Problem.exclusionConflict }
        if removals != nil { proposed.clearIneligible() }
        var pins = [DiskObject]()
        for index in selection {
            let row = rows[index], disk = row.disk
            if row.isRoot {
                guard Self.folder(disk.url)?.identity == disk.identity else { throw SharedPreferences.Problem.stale }
                proposed.addRoot(disk, to: \.fileRoots)
            } else {
                if let root = row.mappedRoot, !proposed.fileRoots.contains(where: { $0.localPath == root.url.localPath }) { throw SharedPreferences.Problem.scope }
                if disk.kind == .app {
                    guard catalog.valid(disk) else { throw SharedPreferences.Problem.stale }
                } else {
                    guard proposed.filePolicy.allowed(disk.url, folder: disk.kind == .folder) else {
                        throw rules.isEmpty ? SharedPreferences.Problem.scope : SharedPreferences.Problem.excludedPin
                    }
                    guard proposed.filePolicy.verified().verifiedFile(disk) != nil else { throw SharedPreferences.Problem.stale }
                }
                pins.append(disk)
            }
        }
        let ids = Set(pins.map(\.id))
        proposed.pins = pins + proposed.pins.filter { !ids.contains($0.id) }
        guard proposed.pins.count <= 20 else { throw SharedPreferences.Problem.pinLimit }
        proposed.recents.removeAll { ids.contains($0.id) }
        return Edit(before: State(local), after: State(proposed), count: selection.count + rules.count, removals: removals, restoring: false)
    }
}
