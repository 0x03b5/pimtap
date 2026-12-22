import Foundation

enum Browser: String, Codable, CaseIterable, Sendable {
    case chrome = "Chrome", safari = "Safari", edge = "Edge"

    var bundleID: String {
        switch self {
        case .chrome: "com.google.Chrome"
        case .safari: "com.apple.Safari"
        case .edge: "com.microsoft.edgemac"
        }
    }
}

enum Kind: String, Codable, Sendable {
    case app = "应用", folder = "目录", file = "文件", bookmark = "书签", project = "项目"
    case tab = "已开标签", address = "打开网址", entry = "范围", calculation = "计算结果"
}

enum Mode: String, CaseIterable, Codable, Sendable {
    case mixed = "混合搜索", apps = "应用优先", files = "文档优先"

    func priority(_ kind: Kind) -> Int {
        let order: [Kind] = switch self {
        case .mixed: [.entry, .tab, .bookmark, .app, .folder, .file]
        case .apps: [.entry, .app, .tab, .bookmark, .folder, .file]
        case .files: [.entry, .folder, .file, .app, .tab, .bookmark]
        }
        return order.firstIndex(of: kind) ?? order.count
    }
}

enum Category: String, CaseIterable, Sendable {
    case all = "全部来源", apps = "应用", files = "文件与目录", folders = "仅目录"
    case contents = "全文搜索", recentProjects = "最近项目", bookmarks = "书签", tabs = "已开标签"

    case calculator = "计算器"

    var searchesFiles: Bool {
        switch self {
        case .all, .files, .folders, .contents: true
        default: false
        }
    }
}

enum Depth: String, Sendable {
    case recursive = "含子目录", current = "仅本层"
}

enum Scope: Equatable, Sendable {
    case root, category(Category), browser(Browser), directory(DiskObject, Depth), projects(DiskObject)

    var projectHost: DiskObject? {
        if case let .projects(app) = self { return app }
        return nil
    }

    var projectSource: ProjectSource? {
        switch self {
        case .category(.recentProjects): .all
        case .projects(let app): .host(app)
        default: nil
        }
    }

    var inProjects: Bool { projectSource != nil }
    var combinesEditors: Bool { self == .category(.recentProjects) }

    // A folder picked by hand must have a single, explicit destination.
    var projectEditor: DiskObject? {
        guard let app = projectHost, ProjectProvider.provider(for: app) != nil,
              !ProjectProvider.isAggregate(app) else { return nil }
        return app
    }

    var name: String {
        switch self {
        case .root: "全部来源"
        case let .category(category): category.rawValue
        case let .browser(browser): browser.rawValue
        case let .directory(folder, _): folder.title
        case let .projects(app): app.title
        }
    }

    var folder: DiskObject? {
        if case let .directory(object, _) = self { object } else { nil }
    }

    var isSingleLevel: Bool {
        if case .directory(_, .current) = self { true } else { false }
    }

    var category: Category? {
        switch self {
        case .root: .all
        case let .category(value): value
        case .directory: .files
        case .browser, .projects: nil
        }
    }
}

struct Bookmark: Hashable, Sendable {
    struct Path: Hashable, Sendable {
        enum Root: Hashable, Sendable { case bar, other, indexed(Int32) }
        let root: Root
        let folders: [Int32]
        let index: Int32
    }
    let browser: Browser
    let sourceID: UUID
    let profile: String
    let key: String
    let folder: String
    let address: WebAddress
    var automationPath: Path?
}

struct Tab: Hashable, Sendable {
    let browser: Browser
    let session: UUID
    let profile: String
    let window: Int
    let number: Int
    let address: WebAddress
}

enum Object: Hashable, Sendable {
    case local(DiskObject)
    case bookmark(Bookmark)
    case tab(Tab)
    case address(WebAddress, application: DiskObject)
    case entry(Category)
    case project(EditorProject)
    case calculation(Calculation)

    var project: EditorProject? {
        if case .project(let project) = self { return project }
        return nil
    }

    var projectHost: DiskObject? {
        guard let app = local, ProjectProvider.provider(for: app) != nil else { return nil }
        return app
    }

    var kind: Kind {
        switch self {
        case let .local(object): object.kind
        case .bookmark: .bookmark
        case .tab: .tab
        case .address: .address
        case .entry: .entry
        case .project: .project
        case .calculation: .calculation
        }
    }

    var id: String {
        switch self {
        case let .local(object): object.id
        case let .project(project): project.id
        case let .calculation(answer): "calculation/" + answer.value
        case let .bookmark(mark): "bookmark/\(mark.sourceID)/\(mark.key)"
        case let .tab(tab): "tab/\(tab.browser)/\(tab.session)/\(tab.window)/\(tab.number)/\(tab.address.original)"
        case let .address(address, app): "address/\(app.id)/\(address.original)"
        case let .entry(category): "entry/\(category.rawValue)"
        }
    }

    var local: DiskObject? {
        if case let .local(file) = self { file } else { nil }
    }

    var webAddress: WebAddress? {
        switch self {
        case let .address(url, _): url
        case let .bookmark(bookmark): bookmark.address
        case let .tab(tab): tab.address
        default: nil
        }
    }

    var destination: Scope? {
        switch self {
        case let .local(disk) where disk.kind == .folder: .directory(disk, .recursive)
        case let .local(app) where ProjectProvider.provider(for: app) != nil: .projects(app)
        case let .local(app) where app.kind == .app:
            Browser.allCases.first { $0.bundleID == app.bundleID }.map(Scope.browser)
        case let .entry(category): .category(category)
        default: nil
        }
    }
}

// Rows, search tasks and frozen result batches all share an immutable snapshot.
final class Item: Sendable {
    let object: Object
    let title: String
    let subtitle: String
    let index: SearchIndex
    let id: String
    var kind: Kind { object.kind }

    init(_ object: Object, title: String, subtitle: String, alternatives: [String] = [], keywords: [String] = [], splitWords: Bool = false) {
        self.object = object
        self.id = object.id
        self.title = title
        self.subtitle = subtitle
        self.index = SearchIndex(names: [title] + alternatives, extra: [subtitle] + keywords, splitWords: splitWords)
    }

    convenience init(_ disk: DiskObject, relativeTo folder: URL? = nil, alternatives: [String] = [], keywords: [String] = []) {
        let directory = disk.url.deletingLastPathComponent()
        let parent = directory.localPath
        let detail: String
        if let path = folder?.localPath, parent == path || parent.hasPrefix(path + "/") {
            detail = parent == path ? "本层" : String(parent.dropFirst(path.count + 1))
        } else {
            detail = (directory.path as NSString).abbreviatingWithTildeInPath
        }
        self.init(.local(disk), title: disk.title, subtitle: detail, alternatives: alternatives, keywords: keywords)
    }
}

struct Hit: Sendable {
    let item: Item
    let rank: Int
    var id: String { item.id }
    init(_ item: Item, rank: Int = 0) {
        self.item = item
        self.rank = rank
    }
}
