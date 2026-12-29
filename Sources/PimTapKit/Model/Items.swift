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
    case website = "website"
    case command = "终端命令"
    case running = "运行中应用"
    case tab = "已开标签", address = "打开网址", entry = "范围", calculation = "计算结果"

    var displayName: String {
        switch self {
        case .website: L.text("website.kind")
        case .app: L.text("kind.app")
        case .folder: L.text("items.folder")
        case .file: L.text("kind.file")
        case .bookmark: L.text("kind.bookmark")
        case .project: L.text("items.project")
        case .command: L.text("items.terminalCommand")
        case .running: L.text("kind.running")
        case .tab: L.text("kind.tab")
        case .address: L.text("kind.address")
        case .entry: L.text("items.scope")
        case .calculation: L.text("items.result")
        }
    }
}

enum Mode: String, CaseIterable, Codable, Sendable {
    case mixed = "混合搜索", apps = "应用优先", files = "文档优先"

    var displayName: String {
        switch self {
        case .mixed: L.text("items.mixed")
        case .apps: L.text("items.appsFirst")
        case .files: L.text("items.documentsFirst")
        }
    }

    func priority(_ kind: Kind) -> Int {
        let order: [Kind] = switch self {
        case .mixed: [.entry, .tab, .bookmark, .website, .app, .folder, .file]
        case .apps: [.entry, .app, .tab, .bookmark, .website, .folder, .file]
        case .files: [.entry, .folder, .file, .app, .tab, .bookmark, .website]
        }
        return order.firstIndex(of: kind) ?? order.count
    }
}

enum Category: String, CaseIterable, Sendable {
    case all = "全部来源", apps = "应用", files = "文件与目录", folders = "仅目录"
    case contents = "全文搜索", recentProjects = "最近项目", bookmarks = "书签", tabs = "已开标签"
    case calculator = "计算器", quitApps = "退出应用", clipboard = "剪贴板与片段"

    var displayName: String {
        switch self {
        case .all: L.text("items.allSources")
        case .apps: L.text("items.apps")
        case .files: L.text("items.filesFolders")
        case .folders: L.text("items.foldersOnly")
        case .contents: L.text("items.fullText")
        case .recentProjects: L.text("actions.recentProjects")
        case .bookmarks: L.text("browserAutomation.bookmarks")
        case .tabs: L.text("items.openTabs")
        case .calculator: L.text("featureSettings.calculator")
        case .quitApps: L.text("execution.quitApp")
        case .clipboard: L.text("clipController.clipboardSnippets")
        }
    }

    var searchesFiles: Bool {
        switch self {
        case .all, .files, .folders, .contents: true
        default: false
        }
    }
}

enum Depth: String, Sendable {
    case recursive = "含子目录", current = "仅本层"

    var displayName: String {
        switch self {
        case .recursive: L.text("items.subfolders")
        case .current: L.text("items.thisLevel")
        }
    }
}

enum Scope: Equatable, Sendable {
    case root, category(Category), browser(Browser), directory(DiskObject, Depth), projects(DiskObject)
    case website(WebsiteShortcut)

    var website: WebsiteShortcut? { if case .website(let site) = self { site } else { nil } }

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
    var inQuitApps: Bool { self == .category(.quitApps) }
    var combinesEditors: Bool { self == .category(.recentProjects) }

    // A folder picked by hand must have a single, explicit destination.
    var projectEditor: DiskObject? {
        guard let app = projectHost, ProjectProvider.provider(for: app) != nil,
              !ProjectProvider.isAggregate(app) else { return nil }
        return app
    }

    var name: String {
        switch self {
        case .website(let site): site.name
        case .root: L.text("items.allSources")
        case let .category(category): category.displayName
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
        case .browser, .projects, .website: nil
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
    case running(RunningApp)
    case bookmark(Bookmark)
    case tab(Tab)
    case website(WebsiteShortcut, WebAddress)
    case address(WebAddress, application: DiskObject)
    case utility(PowerCommand)
    case entry(Category)
    case plugin(PluginCommand)
    case project(EditorProject)
    case calculation(Calculation)
    case command(TerminalCommand)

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
        case .running: .running
        case .bookmark: .bookmark
        case .tab: .tab
        case .website: .website
        case .address: .address
        case .entry, .plugin: .entry
        case .project: .project
        case .utility: .entry
        case .calculation: .calculation
        case .command: .command
        }
    }

    var id: String {
        switch self {
        case let .local(object): object.id
        case let .running(app): app.id
        case let .project(project): project.id
        case let .command(command): "command/" + command.text
        case let .calculation(answer): "calculation/" + answer.value
        case let .bookmark(mark): "bookmark/\(mark.sourceID)/\(mark.key)"
        case let .tab(tab): "tab/\(tab.browser)/\(tab.session)/\(tab.window)/\(tab.number)/\(tab.address.original)"
        case let .website(site, _): site.resultID
        case let .address(address, app): "address/\(app.id)/\(address.original)"
        case let .plugin(command): "plugin/" + command.id
        case let .utility(command): "power/" + command.id
        case let .entry(category): "entry/\(category.rawValue)"
        }
    }

    var local: DiskObject? {
        if case let .local(file) = self { file } else { nil }
    }

    var runningApp: RunningApp? {
        if case let .running(app) = self { app } else { nil }
    }

    var fileURL: URL? { local?.url ?? project?.target.url ?? runningApp?.url }

    var webAddress: WebAddress? {
        switch self {
        case let .address(url, _), let .website(_, url): url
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
        case let .website(site, _) where site.hasSearch: .website(site)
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
        self.index = SearchIndex(names: [title] + alternatives, extra: object.kind == .website ? keywords : [subtitle] + keywords,
                                 splitWords: splitWords, fuzzyPinyin: object.kind == .app)
    }

    convenience init(_ disk: DiskObject, relativeTo folder: URL? = nil, alternatives: [String] = [], keywords: [String] = []) {
        let directory = disk.url.deletingLastPathComponent()
        let parent = directory.localPath
        let detail: String
        if let path = folder?.localPath, parent == path || parent.hasPrefix(path + "/") {
            detail = parent == path ? L.text("items.thisFolder") : String(parent.dropFirst(path.count + 1))
        } else {
            detail = (directory.path as NSString).abbreviatingWithTildeInPath
        }
        self.init(.local(disk), title: disk.title, subtitle: detail, alternatives: alternatives, keywords: keywords)
    }
}

struct Hit: Sendable {
    let item: Item
    let rank: Int
    let usesExtra: Bool
    var id: String { item.id }
    init(_ item: Item, rank: Int = 0, usesExtra: Bool = false) {
        self.item = item
        self.rank = rank
        self.usesExtra = usesExtra || rank == SearchIndex.extraRank
    }
}
