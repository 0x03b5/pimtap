import Foundation

enum Action: String, CaseIterable {
    case open = "打开", activate = "切换到", enter = "进入范围", level = "浏览本层", projects = "最近项目"
    case reveal = "访达中显示", copyPath = "复制路径", copyFile = "复制文件", copyURL = "复制网址"
    case alias = "设置别名", inspect = "快速查看", openWith = "打开方式…", switchTab = "切回原页"
    case quit = "退出应用…", source = "来源设置", chooseBrowser = "换浏览器…", access = "目录设置…"
    case copyAnswer = "复制结果", reuseAnswer = "回填算式"
    case chooseEditor = "换编辑器…", editFolder = "用编辑器打开…"

    var symbol: String {
        switch self {
        case .open: "arrow.up.forward.app"
        case .activate: "macwindow.on.rectangle"
        case .enter: "arrow.right.to.line"
        case .level: "folder"
        case .projects: "clock.arrow.circlepath"
        case .reveal: "magnifyingglass"
        case .copyPath, .copyAnswer: "doc.on.doc"
        case .reuseAnswer: "equal.square"
        case .copyFile: "doc.on.clipboard"
        case .copyURL: "link"
        case .alias: "tag"
        case .inspect: "eye"
        case .openWith, .chooseBrowser, .chooseEditor, .editFolder: "square.and.arrow.up"
        case .switchTab: "rectangle.on.rectangle"
        case .quit: "power"
        case .source: "slider.horizontal.3"
        case .access: "folder.badge.plus"
        }
    }

    static func available(for item: Item, in scope: Scope, running: Bool, isPath: Bool, canSave: Bool) -> [Action] {
        let alias: [Action] = canSave ? [.alias] : []
        switch item.object {
        case .calculation: return [.copyAnswer, .reuseAnswer]
        case .entry(.calculator): return [.enter]
        case .entry(.recentProjects): return [.enter, .access]
        case .entry: return [.enter, .source]
        case .project(let project):
            return [.open, .copyPath, .reveal] + (project.target.kind == .folder ? [.chooseEditor] : [])
        case .local(let disk):
            if disk.kind == .app {
                let projects: [Action] = ProjectProvider.provider(for: disk) != nil ? [.projects] : []
                return [running ? .activate : .open] + projects + [.reveal, .copyPath] + alias
                    + (running && disk.bundleID != "com.apple.finder" ? [.quit] : [])
            }
            if disk.isPlaceholder { return [.copyPath, .reveal] }
            if disk.kind == .folder {
                return (scope.isSingleLevel || isPath ? [.level, .open, .enter] : [.open, .enter, .level]) + [.copyPath, .reveal, .editFolder] + alias
            }
            if !disk.isSafeToOpen { return [.reveal, .copyPath] + alias }
            return [.open, .inspect, .reveal, .copyPath, .openWith, .copyFile] + alias
        case .bookmark: return [.open, .copyURL, .chooseBrowser] + alias + [.source]
        case .address: return [.open, .copyURL, .chooseBrowser]
        case .tab: return [.switchTab, .copyURL, .chooseBrowser, .source]
        }
    }
}
