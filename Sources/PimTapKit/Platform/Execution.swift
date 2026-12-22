import AppKit

extension PimTapController {
    func runDefault() {
        if let first = actions.first { run(first) }
    }

    func run(_ action: Action) {
        guard !executing, hasSession, !suspended, !field.isComposing, let item = selected else { return }
        guard actions.contains(action) else { return }
        session.results.freeze()
        switch action {
        case .copyAnswer:
            guard case let .calculation(result) = item.object else { return }
            pasteboard.clearContents()
            if pasteboard.setString(result.value, forType: .string) { finish(restore: true) }
            else { view.notice("未能复制结果，请重试。") }
        case .reuseAnswer: navigate { session.fillCalculation() }
        case .enter, .projects: enterSelection()
        case .level:
            guard let disk = item.object.local, disk.kind == .folder, preferences.filePolicy.verifiedFile(disk) != nil else { view.notice("目录已变化，请重新选择。"); return }
            let path = session.query.isPath
            navigate { session.enter(.directory(disk, .current), viaPath: path) }
        case .inspect:
            if let disk = item.object.local { inspect(disk) }
        case .alias: editAlias(item)
        case .source: showSettings(.browsers)
        case .access: showSettings(.files)
        case .chooseBrowser, .openWith, .chooseEditor, .editFolder: openWith(item)
        case .quit:
            guard let app = running(item) else { view.notice("应用已退出"); return }
            confirm("退出应用", detail: "退出 \(item.title)？\n\n如有未保存的内容，应用可能会要求你确认。", button: "退出应用") { [weak self] in
                guard let self, !app.isTerminated, app == running(item) else { return }
                view.notice(app.terminate() ? "已请求正常退出" : "应用没有接受退出请求")
            }
        default: execute(item, action: action)
        }
    }

    func execute(_ item: Item, action: Action, chosen: DiskObject? = nil, direct: Bool = false) {
        guard !executing, !suspended, openDialog == nil else { return }
        let isCopy = [.copyURL, .copyPath, .copyFile].contains(action)
        // A bookmark's browser identifies its source only. A one-time choice
        // overrides the saved preference without modifying system associations.
        let handler: DiskObject?
        if let chosen { handler = chosen }
        else if action == .open, case .address(_, let app) = item.object { handler = app }
        else { handler = nil }
        let id = sessionID
        let query = session.query
        let generation = session.results.generation
        let selectedID = selected?.id
        executing = true
        executionTask = Task { [weak self] in
            guard let self else { return }
            defer { if sessionID == id { executing = false; executionTask = nil } }
            let valid = await revalidate(item)
            guard !Task.isCancelled, sessionID == id else { return }
            guard valid, direct || (session.results.generation == generation && selected?.id == selectedID),
                  handler == nil || handler?.refreshed() != nil else {
                failure("目标已变化或不可用，按 ⌘R 刷新后重新选择。", direct: direct)
                return
            }
            let success: Bool
            if isCopy {
                success = copyObject(item, as: action)
            } else if action == .reveal, let file = item.object.local ?? item.object.project?.target {
                success = NSWorkspace.shared.selectFile(file.url.path, inFileViewerRootedAtPath: "")
            } else if action == .switchTab, case .tab(let tab) = item.object {
                success = await activateTab?(tab) ?? false
            } else {
                success = await open(item, with: handler)
            }
            guard !Task.isCancelled, sessionID == id else { return }
            if !success {
                failure(isCopy ? "无法写入剪贴板，请重试。" : action == .switchTab ? "原标签已变化或连接已断开，未切换。" : "操作没有完成，请检查权限或选择打开方式。", direct: direct)
                return
            }
            let opened = action == .open || action == .activate || action == .switchTab
            if opened && (direct || session.results.generation == generation) {
                if !direct, let disk = item.object.local, canSave(item), preferences.recentEnabled, !query.isSensitive {
                    store.update { $0.remember(disk) }
                }
                if direct || !session.fromPath { onOpen?(item, direct ? nil : query) }
            }
            finish(restore: isCopy)
        }
    }

    func failure(_ message: String, direct: Bool) {
        if direct && !hasSession { show(); session.quick(true) }
        view.notice(message)
        if hasSession && !panel.isKeyWindow { panel.focus() }
    }

    func revalidate(_ item: Item) async -> Bool {
        switch item.object {
        case .entry, .calculation: return false
        case .project(let project):
            let catalog = session.projects
            let snapshot = catalog.token
            guard catalog.snapshot.items.contains(where: { $0.object == item.object }) else { return false }
            let history = catalog.history
            let prefs = preferences
            let valid = await Task.detached(priority: .userInitiated) {
                history.validate(project, preferences: prefs)
            }.value
            return valid && catalog.token == snapshot
        case .local(let disk):
            let prefs = preferences
            return await Task.detached(priority: .userInitiated) {
                if disk.kind == .app {
                    guard disk.refreshed() != nil else { return false }
                    return disk.url == AppCatalog.finder || disk.bundleID == Browser.safari.bundleID && disk.url.path == AppCatalog.safariSystemPath ||
                        prefs.applicationPolicy.verified().allowed(disk.url)
                }
                return prefs.filePolicy.verifiedFile(disk) != nil
            }.value
        case .bookmark(let mark):
            guard preferences.bookmarks[mark.browser, default: .off] != .off else { return false }
            return await validateBookmark?(item) ?? false
        case .tab(let tab):
            guard preferences.tabs[tab.browser, default: .off].allows(session.scope, tab.browser, category: .tabs),
                  session.tabs.contains(where: { $0.object == item.object }) else { return false }
            return await verifyTab?(tab) ?? false
        case .address: return true
        }
    }

    /// A single folder explicitly chosen in the system picker is not a search
    /// root. Keep the user's exclusions and validate both endpoints again.
    func openChosenProject(_ url: URL, in editor: DiskObject) {
        guard hasSession, !suspended, !executing, session.scope.projectEditor == editor,
              session.projects.host == editor, openDialog == nil else { return }
        let search = preferences.filePolicy.verified()
        let policy = FilePolicy(roots: [url], excludes: search.excludes, excludedSuffixes: search.excludedSuffixes,
                                excludedFolders: search.excludedFolders)
        guard let folder = policy.resolve(url), folder.kind == .folder, !folder.isPlaceholder else {
            view.notice("请选择已下载、未排除的本地文件夹，不支持替身或符号链接。")
            return
        }
        let request = sessionID
        let generation = session.projects.token
        executing = true
        executionTask = Task { [weak self] in
            guard let self else { return }
            defer { if sessionID == request { executing = false; executionTask = nil } }
            guard !Task.isCancelled, sessionID == request, session.projects.token == generation,
                  session.scope.projectEditor == editor, preferences.applicationPolicy.verified().allowed(editor.url),
                  ProjectEditor.identify(editor) != nil, policy.verifiedFile(folder) != nil else {
                if !Task.isCancelled && sessionID == request { view.notice("项目或编辑器已变化，请刷新后重新选择。") }
                return
            }
            do {
                try await openProject(URL(fileURLWithPath: folder.url.path, isDirectory: true), editor.url)
                if !Task.isCancelled && sessionID == request { finish(restore: false) }
            } catch {
                if !Task.isCancelled && sessionID == request { failure("编辑器无法打开所选文件夹。", direct: false) }
            }
        }
    }

    static func openInIDE(_ location: URL, _ editor: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        config.addsToRecentItems = false
        _ = try await NSWorkspace.shared.open([location], withApplicationAt: editor, configuration: config)
    }

    static func openInBrowser(_ url: URL, _ browser: URL?) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        if let browser {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: config)
        } else {
            _ = try await NSWorkspace.shared.open(url, configuration: config)
        }
    }

    func open(_ item: Item, with handler: DiskObject?) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        do {
            if let editor = handler, let folder = item.object.project?.target ?? item.object.local, folder.kind == .folder {
                guard session.applications.contains(where: { $0.object.local == editor }),
                      preferences.applicationPolicy.verified().allowed(editor.url),
                      ProjectEditor.identify(editor) != nil,
                      preferences.filePolicy.verifiedFile(folder) != nil else { return false }
                try await openProject(URL(fileURLWithPath: folder.url.path, isDirectory: true), editor.url)
            } else if let project = item.object.project {
                guard handler == nil else { return false }
                let target = URL(fileURLWithPath: project.target.url.path, isDirectory: project.target.kind == .folder)
                try await openProject(target, project.editor.app.url)
            } else if let disk = item.object.local {
                guard disk.isSafeToOpen else { return false }
                if disk.kind == .app {
                    if let current = running(item), current.activate() { return true }
                    let launched = try await NSWorkspace.shared.openApplication(at: disk.url, configuration: config)
                    didLaunch?(launched)
                } else if let handler {
                    _ = try await NSWorkspace.shared.open([disk.url], withApplicationAt: handler.url, configuration: config)
                } else {
                    _ = try await NSWorkspace.shared.open(disk.url, configuration: config)
                }
            } else if let address = item.object.webAddress {
                // Requery after validation so an uninstalled browser cannot be
                // launched from a stale preference or a stale picker row.
                if let handler {
                    guard WebBrowsers.installed().contains(where: { $0.id == handler.id && $0.identity == handler.identity }) else { return false }
                    try await openWebPage(address.url, handler.url)
                } else {
                    let browser = preferences.webBrowserID.flatMap { id in WebBrowsers.installed().first { $0.bundleID == id } }
                    try await openWebPage(address.url, browser?.url)
                }
            } else { return false }
            return true
        } catch { return false }
    }

    func copyObject(_ item: Item, as action: Action) -> Bool {
        if action == .copyFile, let file = item.object.local {
            pasteboard.clearContents()
            return pasteboard.writeObjects([file.url as NSURL])
        }
        guard let string = item.object.local?.url.path ?? item.object.project?.target.url.path ?? item.object.webAddress?.original else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(string, forType: .string)
    }

    func copyAddress() {
        guard let address = session.address else { return }
        pasteboard.clearContents()
        if pasteboard.setString(address.original, forType: .string) { finish(restore: true) }
        else { view.notice("未能复制网址，请重试。") }
    }

    func finish(restore: Bool) {
        guard hasSession else { return }
        if pinned {
            panel.resignKey()
            if restore { restoreFocus() }
            render()
            view.notice(restore ? "已复制 · 已置顶" : "已打开 · 已置顶")
        } else { dismiss(restore: restore) }
    }
}

extension Query {
    var isSensitive: Bool {
        isPath || normalized.count > 64 || (normalized.count >= 6 && normalized.allSatisfy(\.isNumber)) ||
            normalized.rangeOfCharacter(from: CharacterSet(charactersIn: "@/\\:?=&")) != nil
    }
}
