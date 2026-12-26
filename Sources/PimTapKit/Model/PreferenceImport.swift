import Foundation

/// Re-resolve each bundle on this Mac. Values shown in a preview are also
/// preconditions for applying it, so a stale preview cannot overwrite edits.
struct PreferenceImport {
    enum Value: Equatable {
        case flag(Bool?), mode(Mode), alias(String?), key(Shortcut?, configured: Bool? = nil)

        var display: String? {
            switch self {
            case .flag(let on): on == true ? L.text("preferenceImport.on") : L.text("preferenceImport.off")
            case .mode(let mode): mode.displayName
            case .alias(let alias): alias
            case .key(let key, _): key?.display
            }
        }
    }

    enum Field: Equatable {
        case expanded, navigation, mode, mouseScreen, calculation, thumbnails, learning
        case alias(DiskObject), shortcut(DiskObject?)

        var title: String {
            switch self {
            case .expanded: L.text("preferenceImport.showQuickAccessOnLaunch")
            case .navigation: L.text("preferenceImport.useTabForKeyboardNavigation")
            case .mode: L.text("preferenceImport.defaultSearchMode")
            case .mouseScreen: L.text("preferenceImport.showOnTheScreenWith")
            case .calculation: L.text("preferenceImport.calculateInTheSearchField")
            case .thumbnails: L.text("preferenceImport.showThumbnails")
            case .learning: L.text("preferenceImport.learnFromSuccessfulOpens")
            case .alias(let disk): disk.title
            case .shortcut(let disk): disk.map { L.text("preferenceImport.shortcut", $0.title) } ?? L.text("preferenceImport.launcherShortcut")
            }
        }

        func current(in prefs: Preferences) -> Value {
            switch self {
            case .expanded: .flag(prefs.expanded)
            case .navigation: .flag(prefs.keyboardNavigation)
            case .mode: .mode(prefs.mode)
            case .mouseScreen: .flag(prefs.mouseScreen)
            case .calculation: .flag(prefs.directCalculation)
            case .thumbnails: .flag(prefs.showThumbnails)
            case .learning: .flag(prefs.learning)
            case .alias(let disk): .alias(prefs.bindings.first { $0.target.id == disk.id }?.alias)
            case .shortcut(nil): .key(prefs.shortcut, configured: prefs.configured)
            case .shortcut(let disk?): .key(prefs.bindings.first { $0.target.id == disk.id }?.shortcut)
            }
        }

        func set(_ value: Value, in prefs: inout Preferences) {
            switch (self, value) {
            case (.expanded, .flag(let on)): prefs.expanded = on == true
            case (.navigation, .flag(let on)): prefs.keyboardNavigation = on == true
            case (.mode, .mode(let mode)): prefs.mode = mode
            case (.mouseScreen, .flag(let on)): prefs.mouseScreen = on == true
            case (.calculation, .flag(let on)): prefs.directCalculation = on
            case (.thumbnails, .flag(let on)): prefs.showThumbnails = on == true
            case (.learning, .flag(let on)): prefs.learning = on == true
            case (.shortcut(nil), .key(let key, let configured?)):
                prefs.shortcut = key
                prefs.configured = configured
            case (.shortcut(let disk?), .key(let key, _)):
                edit(disk, in: &prefs) { $0.shortcut = key }
            case (.alias(let disk), .alias(let alias)):
                edit(disk, in: &prefs) { $0.alias = alias }
            default: assertionFailure("Incompatible preference value")
            }
        }

        // Changing an alias must not renew the identity of an unrelated hotkey.
        private func edit(_ disk: DiskObject, in prefs: inout Preferences, change: (inout Binding) -> Void) {
            if let index = prefs.bindings.firstIndex(where: { $0.target.id == disk.id }) {
                change(&prefs.bindings[index])
                if prefs.bindings[index].alias == nil && prefs.bindings[index].shortcut == nil {
                    prefs.bindings.remove(at: index)
                }
            } else { prefs.editBinding(for: Item(disk), change) }
        }
    }

    struct Change: Equatable {
        let field: Field
        let original: Value
        let proposed: Value
        var before: String? { original.display }
        var after: String? { proposed.display }
        var isReplacement: Bool {
            if case .alias = field { return before != nil }
            return false
        }
        var selectedByDefault: Bool {
            if case .alias = field { return before == nil }
            return false
        }
        var reversed: Change { Change(field: field, original: proposed, proposed: original) }
    }

    let changes: [Change]
    let locations: LocationRestore
    let skipped: [String]
    let unchanged: Int

    struct Catalog {
        let apps: [String: [DiskObject]]
        let policy: FilePolicy
        let aliases: [String: String]
        init(_ prefs: Preferences, _ items: [Item]) {
            apps = Dictionary(grouping: items.compactMap(\.object.local).filter { $0.kind == .app }, by: { $0.bundleID?.lowercased() ?? "" })
            policy = prefs.applicationPolicy.verified()
            aliases = prefs.claimedAliases
        }
        func valid(_ disk: DiskObject) -> Bool {
            guard let key = disk.bundleID?.lowercased(), apps[key] == [disk],
                  disk.url == AppCatalog.finder || (disk.bundleID == Browser.safari.bundleID && disk.url.path == AppCatalog.safariSystemPath) || policy.allowed(disk.url),
                  disk.url.resolvingSymlinksInPath().localPath == disk.url.localPath,
                  let current = disk.refreshed(), !current.isPlaceholder else { return false }
            return true
        }
        func available(_ value: String?, for disk: DiskObject) -> Bool {
            guard let value, let owner = aliases[Text.normalized(value)] else { return true }
            return owner == disk.id
        }
    }

    init(_ package: SharedPreferences, local: Preferences, applications: [Item], mappings: [String: DiskObject] = [:]) {
        let catalog = Catalog(local, applications)
        var changes = [Change](), skipped = [String](), unchanged = 0
        func offer(_ field: Field, _ value: Value) {
            let old = field.current(in: local)
            if old.display == value.display { unchanged += 1 }
            else { changes.append(Change(field: field, original: old, proposed: value)) }
        }
        func app(_ bundle: String, _ detail: String) -> DiskObject? {
            let matches = catalog.apps[bundle.lowercased()] ?? []
            let context = "\(bundle) · \(detail)"
            guard let disk = matches.first else { skipped.append(L.text("preferenceImport.missingOnThisMac", context)); return nil }
            guard matches.count == 1 else { skipped.append(L.text("preferenceImport.multipleAppCopies", context)); return nil }
            guard catalog.valid(disk) else { skipped.append(L.text("preferenceImport.targetUnavailable", context)); return nil }
            return disk
        }
        func shortcut(_ key: Shortcut?, _ disk: DiskObject?) {
            if let key, Self.occupied(key, except: disk, in: local) || key.matchesSystemShortcut() {
                skipped.append(L.text("preferenceImport.shortcutInUse", disk?.title ?? L.text("preferenceImport.launcherShortcut"), key.display))
                return
            }
            offer(.shortcut(disk), .key(key, configured: disk == nil ? true : nil))
        }
        offer(.expanded, .flag(package.expanded))
        offer(.navigation, .flag(package.keyboardNavigation))
        if let options = package.configuration {
            offer(.mode, .mode(options.mode))
            offer(.mouseScreen, .flag(options.mouseScreen))
            offer(.calculation, .flag(options.directCalculation))
            offer(.thumbnails, .flag(options.showThumbnails))
            offer(.learning, .flag(options.learning))
            shortcut(options.launcher, nil)
            for (bundle, key) in options.shortcuts.sorted(by: { $0.key < $1.key }) {
                if let disk = app(bundle, key.display) { shortcut(key, disk) }
            }
        }
        for entry in package.applications {
            guard let disk = app(entry.bundleID, entry.alias) else { continue }
            guard catalog.available(entry.alias, for: disk) else {
                skipped.append(L.text("preferenceImport.aliasConflict", entry.bundleID, entry.alias)); continue
            }
            offer(.alias(disk), .alias(entry.alias))
        }
        self.changes = changes
        locations = LocationRestore(package.locations ?? [], exclusions: package.exclusions ?? [], local: local, catalog: catalog, mappings: mappings)
        self.skipped = skipped + locations.skipped
        self.unchanged = unchanged + (package.exclusions?.count ?? 0) - locations.exclusions.count
    }

    struct Receipt {
        let changes: [Change]
        let locations: LocationRestore.Edit?
        var count: Int { changes.count + (locations?.count ?? 0) }

        @MainActor
        func undo(in store: PreferenceStore, applications: [Item], keys: HotKeys? = nil) throws {
            try commit(changes.map(\.reversed), locations: locations?.reversed, in: store, applications: applications, keys: keys)
        }
    }

    @MainActor
    func apply(_ selection: IndexSet, locations locationSelection: IndexSet = [], exclusions: IndexSet = [],
               confirming removals: LocationRestore.Removals? = nil, in store: PreferenceStore,
               applications: [Item], keys: HotKeys? = nil) throws -> Receipt {
        guard !selection.isEmpty || !locationSelection.isEmpty || !exclusions.isEmpty,
              selection.allSatisfy(changes.indices.contains) else { throw SharedPreferences.Problem.stale }
        let selected = selection.map { changes[$0] }
        let edit = try locations.edit(locationSelection, exclusions: exclusions, confirming: removals,
                                      local: store.value, catalog: Catalog(store.value, applications))
        try Self.commit(selected, locations: edit, in: store, applications: applications, keys: keys)
        return Receipt(changes: selected, locations: edit)
    }

    private static func occupied(_ key: Shortcut, except disk: DiskObject?, in prefs: Preferences) -> Bool {
        (disk != nil && prefs.shortcut == key) || prefs.bindings.contains { $0.target.id != disk?.id && $0.shortcut == key }
    }

    @MainActor
    private static func commit(_ changes: [Change], locations: LocationRestore.Edit?, in store: PreferenceStore, applications: [Item], keys: HotKeys?) throws {
        guard !store.readOnly else { throw SharedPreferences.Problem.readOnly }
        let catalog = Catalog(store.value, applications)
        var registrations: [(HotTarget, Shortcut?)] = []
        for change in changes {
            guard change.field.current(in: store.value) == change.original else { throw SharedPreferences.Problem.stale }
            // Removing the exact binding we created is safe even after uninstall.
            if case .alias(let disk) = change.field, change.after != nil {
                guard catalog.valid(disk), catalog.available(change.after, for: disk) else { throw SharedPreferences.Problem.stale }
            }
            if case .shortcut(let disk) = change.field, case .key(let key, _) = change.proposed {
                if let key {
                    if let disk, !catalog.valid(disk) { throw SharedPreferences.Problem.stale }
                    guard !occupied(key, except: disk, in: store.value) else { throw SharedPreferences.Problem.conflict }
                }
                registrations.append((disk.map { .item($0.id) } ?? .launcher, key))
            }
        }
        var next = store.value
        for change in changes { change.field.set(change.proposed, in: &next) }
        try locations?.apply(to: &next, registrations: &registrations)
        var attempted = false
        func save() -> Bool {
            attempted = true
            return store.update { $0 = next }
        }
        if registrations.isEmpty {
            guard save() else { throw SharedPreferences.Problem.save }
        } else if let keys, keys.replace(registrations, commit: save) == nil {
            return
        } else {
            throw attempted ? SharedPreferences.Problem.save : SharedPreferences.Problem.conflict
        }
    }
}
