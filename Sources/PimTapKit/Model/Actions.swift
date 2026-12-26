import Foundation

enum Action: String, CaseIterable {
    case openWebsite, editWebsite, searchWebsite, searchRepositories
    case capture, setWake, endWake, cleanKeys, sleepDisplay
    case open = "打开", activate = "切换到", enter = "进入范围", level = "浏览本层", projects = "最近项目"
    case reveal = "访达中显示", copyPath = "复制路径", copyFile = "复制文件", copyURL = "复制网址"
    case alias = "设置别名", inspect = "快速查看", openWith = "打开方式…", switchTab = "切回原页"
    case forceQuit = "强制退出…"
    case quit = "退出应用…", source = "来源设置", chooseBrowser = "换浏览器…", access = "目录设置…"
    case managePlugin = "管理插件"
    case runCommand = "执行命令", editCommand = "回填编辑", copyCommand = "复制命令"
    case copyAnswer = "复制结果", reuseAnswer = "回填算式"
    case chooseEditor = "换编辑器…", editFolder = "用编辑器打开…"

    var displayName: String {
        switch self {
        case .openWebsite: L.text("website.open")
        case .editWebsite: L.text("website.edit")
        case .searchWebsite: L.text("website.search")
        case .searchRepositories: L.text("website.repos")
        case .capture: L.text("capture.title")
        case .setWake: L.text("power.wakeAction")
        case .endWake: L.text("power.stop")
        case .cleanKeys: L.text("power.keyboardAction")
        case .sleepDisplay: L.text("power.screenAction")
        case .open: L.text("actions.open")
        case .activate: L.text("actions.switchTo")
        case .enter: L.text("actions.enterScope")
        case .level: L.text("actions.browseHere")
        case .projects: L.text("actions.recentProjects")
        case .reveal: L.text("actions.showInFinder")
        case .copyPath: L.text("actions.copyPath")
        case .copyFile: L.text("actions.copyFile")
        case .copyURL: L.text("actions.copyUrl")
        case .alias: L.text("actions.setAlias")
        case .inspect: L.text("actions.quickLook")
        case .openWith: L.text("actions.openWith")
        case .switchTab: L.text("actions.goToTab")
        case .forceQuit: L.text("actions.forceQuit")
        case .quit: L.text("actions.quitApp")
        case .source: L.text("actions.sources")
        case .chooseBrowser: L.text("actions.browser")
        case .access: L.text("actions.folders")
        case .managePlugin: L.text("actions.managePlugin")
        case .runCommand: L.text("actions.runCommand")
        case .editCommand: L.text("actions.editCommand")
        case .copyCommand: L.text("actions.copyCommand")
        case .copyAnswer: L.text("actions.copyResult")
        case .reuseAnswer: L.text("actions.reuseFormula")
        case .chooseEditor: L.text("actions.editor")
        case .editFolder: L.text("actions.openInEditor")
        }
    }

    var symbol: String {
        switch self {
        case .openWebsite: "arrow.up.forward.app"
        case .editWebsite: "pencil"
        case .searchWebsite, .searchRepositories: "magnifyingglass"
        case .capture: "camera.viewfinder"
        case .setWake: "cup.and.saucer"
        case .endWake: "stop.circle"
        case .cleanKeys: "keyboard"
        case .sleepDisplay: "display"
        case .open: "arrow.up.forward.app"
        case .activate: "macwindow.on.rectangle"
        case .enter: "arrow.right.to.line"
        case .level: "folder"
        case .projects: "clock.arrow.circlepath"
        case .reveal: "magnifyingglass"
        case .runCommand: "terminal"
        case .editCommand: "pencil"
        case .copyPath, .copyAnswer, .copyCommand: "doc.on.doc"
        case .reuseAnswer: "equal.square"
        case .copyFile: "doc.on.clipboard"
        case .copyURL: "link"
        case .alias: "tag"
        case .inspect: "eye"
        case .openWith, .chooseBrowser, .chooseEditor, .editFolder: "square.and.arrow.up"
        case .switchTab: "rectangle.on.rectangle"
        case .quit: "power"
        case .forceQuit: "xmark.octagon"
        case .source: "slider.horizontal.3"
        case .managePlugin: "puzzlepiece.extension"
        case .access: "folder.badge.plus"
        }
    }

    static func available(for item: Item, in scope: Scope, running: Bool, isPath: Bool, canSave: Bool) -> [Action] {
        let alias: [Action] = canSave ? [.alias] : []
        switch item.object {
        case .website(let site, _):
            if scope.website != nil { return [site.searchAction] }
            return site.hasSearch ? [.openWebsite, site.searchAction, .editWebsite] : [.openWebsite, .editWebsite]
        case .command(let command): return command.source == nil ? [.runCommand, .copyCommand] : [.runCommand, .editCommand, .copyCommand]
        case .utility(let command): return command.action.map { [$0] } ?? []
        case .calculation: return [.copyAnswer, .reuseAnswer]
        case .running: return [.quit, .forceQuit, .reveal, .copyPath]
        case .plugin: return [.open, .managePlugin]
        case .entry(.calculator), .entry(.quitApps), .entry(.clipboard): return [.enter]
        case .entry(.recentProjects): return [.enter, .access]
        case .entry: return [.enter, .source]
        case .project(let project):
            return [.open, .copyPath, .reveal] + (project.target.kind == .folder ? [.chooseEditor] : [])
        case .local(let disk):
            if disk.kind == .app {
                let projects: [Action] = ProjectProvider.provider(for: disk) != nil ? [.projects] : []
                return [running ? .activate : .open] + projects + [.reveal, .copyPath] + alias
                    + (running && !disk.isCurrentApplication && disk.bundleID != "com.apple.finder" ? [.quit] : [])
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
