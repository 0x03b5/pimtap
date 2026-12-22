import AppKit

extension PimTapController {
    var isWebScope: Bool {
        if case .browser = session.scope { return true }
        return session.scope == .category(.tabs) || session.scope == .category(.bookmarks)
    }

    func updateStatus() {
        let state = session.fileState
        let issue = session.issue
        let loading = session.pending || (session.indexing && !isWebScope)
        let quick = session.isQuick
        let folder = session.scope.folder != nil
        let empty = session.results.rows.isEmpty
        let status = view.status
        status.isEnabled = true
        if session.calculating {
            view.help.stringValue = "本机计算，不保存算式    ·    Esc 返回"
            return
        }
        if session.scope.inProjects {
            let source = session.projects.snapshot
            let filtering = !source.items.isEmpty && !session.text.isEmpty
            view.emptyTitle.stringValue = loading ? "正在读取最近项目…" : filtering ? "没有匹配的项目" : "暂无可用项目"
            view.emptyBody.stringValue = loading ? "可以继续输入" : filtering ? "试试项目名、路径、拼音或编辑器名称。" : source.message
            if filtering { view.emptyButton.title = "清除关键词" }
            else if source.editorCount == 0 || source.skipped > 0 { view.emptyButton.title = "文件与目录设置…" }
            else { view.emptyButton.title = session.scope.projectEditor == nil ? "刷新最近项目" : "选择项目文件夹…" }
            if !empty && selected == nil {
                view.help.stringValue = session.results.numberSelectsOnly ? "有多个同名项目，请用 ↑ ↓ 选择编辑器和目录" : "请用 ↑ ↓ 重新选择项目"
            } else {
                view.help.stringValue = session.scope.projectEditor == nil ? "↑ ↓ 选择项目    ·    ↩ 用对应的编辑器打开    ·    Esc 返回" :
                    "⌘O 选择项目文件夹    ·    ⌘R 刷新    ·    Esc 返回"
            }
            return
        }
        if session.filePending {
            status.title = "正在搜索文件…"
            status.isEnabled = false
        } else if state == .timeout || state == .unavailable || state == .changed {
            status.title = "文件未完成 · 重试"
        } else if state == .partial {
            status.title = "部分结果 · 更多"
        } else if [.noRoots, .chooseRoot].contains(state) {
            status.title = "选择目录…"
        } else if !session.results.added.isEmpty {
            status.title = "新增 \(session.results.added.count) 项 ↓"
        } else if quick {
            status.title = preferences.pins.isEmpty ? "浏览全部来源" : "整理固定项"
        } else if isWebScope {
            status.title = "管理来源"
        } else {
            status.title = "排序依据"
        }
        guard empty else {
            view.help.stringValue = session.tabPartial && session.address != nil ?
                "仅显示部分标签    ·    ↑ ↓ 选择目标    ·    ⌘R 刷新" : "↑ ↓ 选择对象      ← → 切换动作      ↩ 执行"
            return
        }
        if state == .emptyQuery && !folder {
            if session.query.folderOnly {
                view.emptyTitle.stringValue = "输入目录名开始搜索"
                view.emptyBody.stringValue = "选中目录后按 \(preferences.keyboardNavigation ? "⌃Tab" : "Tab") 进入，再输入名称查找其中的文件。"
                view.emptyButton.title = "试搜「设计」"
            } else if session.query.fullText {
                view.emptyTitle.stringValue = "输入要在正文中查找的内容"
                view.emptyBody.stringValue = "通过 Spotlight 在已选目录的文档正文中搜索。"
                view.emptyButton.title = "试搜「会议」"
            } else {
                view.emptyTitle.stringValue = "输入文件名或后缀开始搜索"
                view.emptyBody.stringValue = "输入 pdf 限定文件类型，半角逗号只找目录。\n用单引号开头可搜索正文。"
                view.emptyButton.title = "试搜 PDF"
            }
            view.help.stringValue = "⌘,  搜索目录设置    ·    Esc 返回"
            return
        }
        view.emptyTitle.stringValue = loading ? "正在搜索…" : !issue.isEmpty ? "请检查输入" : quick ? "还没有固定项" : "没有找到匹配项"
        view.emptyBody.stringValue = !issue.isEmpty ? issue : loading ? "可以继续输入" : quick ? "搜索应用或文件后按 ⌘D，\n下次在空框按 ↓ 就能找到。" :
            !state.message.isEmpty ? state.message : isWebScope ? "在浏览器来源中检查书签数量和自动化权限。" :
            folder ? (session.scope.isSingleLevel ? "本层只按名称筛选。试试清除关键词。" : "Spotlight 可能没有收录。按 ⌃↩ 浏览本层。") :
            "试试更短的关键词，或在设置中添加常用目录。"
        view.emptyButton.title = quick ? "浏览全部来源" : isWebScope ? "管理浏览器来源…" :
            state == .chooseRoot || state == .noRoots ? "选择搜索目录…" : folder && !session.scope.isSingleLevel ? "浏览本层  ⌃↩" :
            !session.text.isEmpty ? "清除关键词" : "搜索设置…"
        view.help.stringValue = quick ? "搜索后按 ⌘D 固定    ·    ⌘↑  ⌘↓ 调整顺序" : isWebScope ? "Esc 返回上一级" : "⌘,  搜索设置    ·    Esc 返回"
    }

    func emptyAction() {
        if session.scope.inProjects {
            let source = session.projects.snapshot
            if !source.items.isEmpty && !session.text.isEmpty { navigate { session.type("") } }
            else if source.skipped > 0 || source.editorCount == 0 { showSettings(.files) }
            else if session.scope.projectEditor != nil { chooseProjectFolder() }
            else { refreshFromKeyboard() }
        } else if session.isQuick { navigate { session.enter(.category(.all)) } }
        else if isWebScope { showSettings(.browsers) }
        else if session.fileState == .emptyQuery && session.scope.folder == nil {
            let q = session.query
            let sample = q.folderOnly ? (q.scope.category == .folders ? "设计" : ",设计") :
                q.fullText ? (q.scope.category == .contents ? "会议" : "'会议") : "pdf "
            navigate { session.type(sample) }
        }
        else if [.chooseRoot, .noRoots].contains(session.fileState) { showSettings(.files) }
        else if session.scope.folder != nil && !session.scope.isSingleLevel { navigate { session.toggleDepth() } }
        else if !session.text.isEmpty { navigate { session.type("") } }
        else { showSettings(.files) }
    }

    func statusAction() {
        if [.timeout, .unavailable, .partial, .changed].contains(session.fileState) { session.retryFiles() }
        else if [.noRoots, .chooseRoot].contains(session.fileState) { showSettings(.files) }
        else if !session.results.added.isEmpty { session.results.jumpToNew(); render() }
        else if session.isQuick && preferences.pins.isEmpty { emptyAction() }
        else if session.isQuick { organize() }
        else if isWebScope { showSettings(.browsers) }
        else { rankingMenu() }
    }

    func enterSelection() {
        guard let item = selected, let next = item.object.destination else {
            if session.scope.inProjects { view.notice("已进入最近项目，输入关键词筛选，按 Esc 返回。") }
            else if selected == nil && (session.indexing || session.pending) { view.notice("搜索中，选中结果后再按 Tab。") }
            else { view.notice("请先选中带有范围提示的应用、目录或搜索来源。") }
            return
        }
        view.notice("")
        if let disk = item.object.local, !isCurrent(disk) || disk.isPlaceholder {
            view.notice("对象已变化或未下载，请重新选择。")
            return
        }
        let path = session.query.isPath
        navigate { session.enter(next, viaPath: path) }
    }

    func chooseScope() {
        if session.calculating { showSettings(.general); return }
        if session.scope.inProjects { refreshFromKeyboard(); panel.focus(); return }
        if session.scope.folder != nil { navigate { session.toggleDepth() }; return }
        let menu = NSMenu()
        if !session.history.isEmpty {
            menu.addItem(MenuItem("返回上一级", icon: "chevron.backward") { [weak self] in self?.goBack() })
            menu.addItem(.separator())
        }
        for category in Category.allCases {
            let title = switch category {
            case .recentProjects: "最近项目    prj"
            case .calculator: "本地计算器    calc"
            case .all where session.text.isEmpty: "浏览全部来源"
            default: category.rawValue
            }
            menu.addItem(MenuItem(title, checked: session.scope.category == category && session.scope != .root) { [weak self] in
                guard let self else { return }
                let submittedCommand = session.query.entry == category
                navigate { session.enter(.category(category), preserveText: !submittedCommand) }
            })
        }
        menu.addItem(.separator())
        for browser in Browser.allCases {
            menu.addItem(MenuItem(browser.rawValue, checked: session.scope == .browser(browser)) { [weak self] in
                guard let self else { return }
                navigate { session.enter(.browser(browser), preserveText: true) }
            })
        }
        if session.mode != .mixed {
            let next: Mode = session.mode == .apps ? .files : .apps
            menu.addItem(.separator())
            menu.addItem(MenuItem("本次改为" + next.rawValue) { [weak self] in self?.session.changeMode(next) })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.filter.bounds.maxY), in: view.filter)
    }

    func isCurrent(_ disk: DiskObject) -> Bool {
        disk.kind == .app ? disk.refreshed() != nil : preferences.filePolicy.verifiedFile(disk) != nil
    }

    func pinSelected() {
        guard let item = selected, let disk = item.object.local, canSave(item), isCurrent(disk) else {
            view.notice("请选择可用的本地应用、文件或目录。")
            return
        }
        let removing = preferences.pins.contains { $0.id == disk.id }
        if !removing && preferences.pins.count >= 20 { view.notice("最多固定 20 项，请先移除一项。"); return }
        guard store.update({ _ = $0.togglePin(disk) }) else { return }
        if session.isQuick { session.search(select: removing ? .none : .restore(disk.id)) }
        else { render() }
        view.notice(removing ? "已取消固定" : "已添加到快捷访问")
    }

    func movePin(_ delta: Int) {
        guard let item = selected, let index = preferences.pins.firstIndex(where: { $0.id == item.id }),
              preferences.pins.indices.contains(index + delta) else { return }
        if store.update({ $0.pins.swapAt(index, index + delta) }) { session.search(select: .restore(item.id)) }
    }

    private func organize() {
        let menu = NSMenu()
        menu.addItem(MenuItem("上移选中项  ⌘↑") { [weak self] in self?.movePin(-1) })
        menu.addItem(MenuItem("下移选中项  ⌘↓") { [weak self] in self?.movePin(1) })
        menu.addItem(.separator())
        for disk in preferences.pins + preferences.recents {
            menu.addItem(MenuItem("移除  " + disk.title) { [weak self] in
                guard let self else { return }
                if store.update({ prefs in
                    prefs.pins.removeAll { $0.id == disk.id }
                    prefs.recents.removeAll { $0.id == disk.id }
                }) { session.search(select: .none) }
            })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.status.bounds.maxY), in: view.status)
    }

    private func rankingMenu() {
        if let showRanking { showRanking(); return }
        showSettings(.privacy)
    }
}
