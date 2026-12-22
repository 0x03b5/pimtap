import Foundation

struct EditorProject: Hashable, Sendable {
    let editor: ProjectEditor
    let target: DiskObject
    let lastUsed: Date?
    let group: String

    var id: String {
        let identity = editor.app.identity
        return "project/\(editor.app.id)/\(identity.volume)/\(identity.node)/\(identity.created).\(identity.nanos)/\(target.id)"
    }
}

struct ProjectSnapshot: Sendable {
    var items: [Item] = []
    var unavailable = 0
    var skipped = 0
    var editorCount = 0
    var message: String {
        if editorCount == 0 { return L.text("projectCatalog.noCompatibleEditorsFoundCheck") }
        if skipped > 0 { return L.text("projectCatalog.projectsMayHaveMovedOr") }
        if unavailable > 0 { return L.text("projectCatalog.canTReadRecentProjects") }
        return items.isEmpty ? L.text("projectCatalog.noLocalProjectsYetOpen") : ""
    }

    /// Compare reversed parent components so a single common tail, e.g. api,
    /// can be expanded to north/api and south/api without spelling the whole path.
    static func parentHints(for rows: [Hit]) -> [String: String] {
        var hints = [String: String]()
        let groups = Dictionary(grouping: rows) { $0.item.index.primary }
        for group in groups.values where group.count > 1 {
            let paths = Dictionary(grouping: group, by: { $0.item.subtitle })
            guard paths.count > 1 else { continue }
            let names = Set(paths.keys.map { ($0 as NSString).lastPathComponent })
            let components = paths.keys.map { path -> (path: String, parts: [Substring]) in
                let parts = path.split(separator: "/").dropLast(names.count == 1 ? 1 : 0)
                return (path, Array(parts.reversed()))
            }.sorted { $0.parts.lexicographicallyPrecedes($1.parts) }
            for (i, value) in components.enumerated() {
                var depth = 1
                for j in [i - 1, i + 1] where components.indices.contains(j) {
                    let neighbor = components[j].parts
                    let shared = zip(value.parts, neighbor).prefix(while: { $0 == $1 }).count
                    depth = max(depth, shared + 1)
                }
                let hint = value.parts.prefix(depth).reversed().joined(separator: "/")
                for row in paths[value.path] ?? [] { hints[row.id] = hint.isEmpty ? "/" : hint }
            }
        }
        return hints
    }

    func filtered(_ query: Query) -> [Hit] {
        let empty = query.normalized.isEmpty
        let hits = empty ? items.map { Hit($0) } : items.compactMap { query.match($0) }
        if !query.scope.combinesEditors {
            if empty { return hits }
            // Toolbox keeps the IDE groups from its preview. Rank within a group,
            // then place groups with a stronger match before the other editors.
            var groups = [[Hit]]()
            for hit in hits {
                guard let editor = hit.item.object.project?.editor.app.identity else { continue }
                if groups.last?.last?.item.object.project?.editor.app.identity != editor { groups.append([]) }
                groups[groups.count - 1].append(hit)
            }
            return groups.map { $0.sorted { $0.rank < $1.rank } }.sorted {
                ($0.first?.rank ?? 6) < ($1.first?.rank ?? 6)
            }.flatMap { $0 }
        }
        // Rank the hit itself, not an unrelated recent item in the same IDE.
        // Stable sorting preserves editor-provided order when dates are unavailable.
        return hits.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return ($0.item.object.project?.lastUsed ?? .distantPast) > ($1.item.object.project?.lastUsed ?? .distantPast)
        }
    }
}

extension ProjectHistory {
    func load(editors: [DiskObject], preferences: Preferences) -> ProjectSnapshot {
        var result = ProjectSnapshot()
        let policy = preferences.filePolicy.verified()
        let appPolicy = preferences.applicationPolicy.verified()
        let installed = editors.filter { appPolicy.allowed($0.url) }.compactMap(ProjectEditor.identify)
        result.editorCount = installed.count
        var groups = [[Item]]()
        for editor in installed {
            if Task.isCancelled { return ProjectSnapshot() }
            guard let records = records(for: editor) else { result.unavailable += 1; continue }
            let duplicates = installed.filter { $0.name == editor.name }
            let group = duplicates.count <= 1 ? editor.name : editor.name + " " + editor.version + "  ·  " + (editor.app.url.path as NSString).abbreviatingWithTildeInPath
            var seen = Set<String>()
            var items = [Item]()
            for record in records.sorted(by: { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }) {
                if Task.isCancelled { return ProjectSnapshot() }
                guard let url = record.location(home: home) else { result.skipped += 1; continue }
                guard seen.insert(url.localPath).inserted else { continue }
                guard let disk = policy.resolve(url), !disk.isHidden, !disk.isPlaceholder,
                      editor.accepts(disk) else {
                    result.skipped += 1
                    continue
                }
                let project = EditorProject(editor: editor, target: disk, lastUsed: record.lastUsed, group: group)
                let path = url.isInside(home) ? "~" + url.localPath.dropFirst(home.localPath.count) : url.path
                items.append(Item(.project(project), title: record.name ?? disk.title, subtitle: path,
                                  alternatives: [disk.title], keywords: [editor.name, editor.app.title, editor.selector, disk.url.path]
                                      + AppCatalog.names(for: editor.app.bundleID ?? ""), splitWords: true))
            }
            if !items.isEmpty { groups.append(items) }
        }
        result.items = groups.sorted {
            ($0.first?.object.project?.lastUsed ?? .distantPast) > ($1.first?.object.project?.lastUsed ?? .distantPast)
        }.flatMap { $0 }
        return result
    }

    func validate(_ project: EditorProject, preferences: Preferences) -> Bool {
        guard preferences.applicationPolicy.verified().allowed(project.editor.app.url),
              ProjectEditor.identify(project.editor.app) == project.editor,
              let rows = records(for: project.editor),
              rows.contains(where: { $0.location(home: home)?.localPath == project.target.url.localPath }),
              let current = preferences.filePolicy.verifiedFile(project.target), !current.isPlaceholder,
              current.isSafeToOpen, project.editor.app.refreshed() != nil else { return false }
        return true
    }
}

/// One in-memory snapshot for the selected application or its Tab scope. Editing
/// the filter reuses the same snapshot. Closing, changing hosts and refresh discard it.
@MainActor
final class ProjectCatalog {
    let history: ProjectHistory
    var didLoad: (() -> Void)?
    private var task: Task<ProjectSnapshot, Never>?
    private var editors: [DiskObject] = []
    private(set) var source: ProjectSource?
    var host: DiskObject? {
        if case .host(let app) = source { app } else { nil }
    }
    private(set) var token = UUID()
    private(set) var snapshot = ProjectSnapshot()
    var loading: Bool { task != nil }

    init(home: URL = FilePolicy.home) { history = ProjectHistory(home: home) }

    func clear() {
        guard source != nil || task != nil else { return }
        task?.cancel()
        task = nil
        token = UUID()
        source = nil
        editors = []
        snapshot = ProjectSnapshot()
    }

    func show(_ requested: ProjectSource?, applications: [Item], preferences: Preferences) {
        guard let requested else { clear(); return }
        let candidates = requested.editors(in: applications)
        guard requested != source || candidates != editors else { return }
        clear()
        source = requested
        editors = candidates
        let request = token
        let reader = history
        let job = Task.detached(priority: .userInitiated) {
            reader.load(editors: candidates, preferences: preferences)
        }
        task = job
        Task { [weak self] in
            let result = await job.value
            guard let self, request == token, !job.isCancelled else { return }
            task = nil
            snapshot = result
            didLoad?()
        }
    }
}
