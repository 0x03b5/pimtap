import Foundation

/// A local path from a recent-projects source. Never resolve an executable,
/// command, custom protocol or environment variable from untrusted history.
struct ProjectRecord: Sendable {
    let path: String
    var name: String?
    var lastUsed: Date?

    func location(home: URL) -> URL? {
        var value = path
        for prefix in ["$USER_HOME$/", "~/"] where value.hasPrefix(prefix) {
            value = home.path + "/" + value.dropFirst(prefix.count)
            break
        }
        if value.hasPrefix("file:///") {
            guard let url = URL(string: value), url.isFileURL, (url.host ?? "").isEmpty,
                  url.query == nil, url.fragment == nil else { return nil }
            value = url.path
        }
        guard value.hasPrefix("/"), !value.hasPrefix("//"), value.utf8.count < 4096,
              value.rangeOfCharacter(from: .controlCharacters) == nil, !value.contains("$USER_HOME$"),
              !value.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return URL(fileURLWithPath: value, isDirectory: false)
    }
}

/// Each supported app maps to a family of editors. An aggregator such as Toolbox
/// can only collect recent items from editors in its own family.
enum ProjectProvider: Hashable, Sendable {
    case jetBrains, zed, code

    static func provider(for app: DiskObject) -> Self? {
        guard app.kind == .app, let id = app.bundleID?.lowercased() else { return nil }
        if JetBrainsHistory.supports(id) { return .jetBrains }
        if ZedHistory.channels[id] != nil { return .zed }
        if CodeHistory.directories[id] != nil { return .code }
        return nil
    }

    static func isAggregate(_ app: DiskObject) -> Bool {
        app.bundleID?.lowercased() == JetBrainsHistory.toolbox
    }

    static func installedEditors(in applications: [Item]) -> [DiskObject] {
        applications.compactMap(\.object.local).filter { !isAggregate($0) && provider(for: $0) != nil }
    }

    static func editors(for host: DiskObject, in applications: [Item]) -> [DiskObject] {
        guard let family = provider(for: host), let current = applications.first(where: { $0.id == host.id })?.object.local,
              current.identity == host.identity else { return [] }
        if isAggregate(host) {
            return installedEditors(in: applications).filter { provider(for: $0) == family }
        }
        return [current]
    }
}

enum ProjectSource: Equatable, Sendable {
    case host(DiskObject), all

    func editors(in applications: [Item]) -> [DiskObject] {
        switch self {
        case .host(let app): ProjectProvider.editors(for: app, in: applications)
        case .all: ProjectProvider.installedEditors(in: applications)
        }
    }
}

struct ProjectEditor: Hashable, Sendable {
    let provider: ProjectProvider
    let app: DiskObject
    let selector: String
    let name: String
    let version: String

    func accepts(_ disk: DiskObject) -> Bool {
        if disk.kind == .folder { return true }
        return provider == .jetBrains && disk.isSafeToOpen &&
            ["ipr", "sln", "slnx", "csproj", "fsproj"].contains(disk.url.pathExtension.lowercased())
    }

    static func identify(_ app: DiskObject) -> Self? {
        guard let provider = ProjectProvider.provider(for: app), !ProjectProvider.isAggregate(app),
              app.refreshed() != nil, app.url.resolvingSymlinksInPath().localPath == app.url.localPath else { return nil }
        switch provider {
        case .jetBrains: return JetBrainsHistory.editor(app)
        case .zed: return ZedHistory.editor(app)
        case .code: return CodeHistory.editor(app)
        }
    }
}

struct ProjectHistory: Sendable {
    let home: URL
    init(home: URL = FilePolicy.home) { self.home = home }

    func records(for editor: ProjectEditor) -> [ProjectRecord]? {
        switch editor.provider {
        case .jetBrains: JetBrainsHistory.records(for: editor, home: home)
        case .zed: ZedHistory.records(for: editor, home: home)
        case .code: CodeHistory.records(for: editor, home: home)
        }
    }
}
