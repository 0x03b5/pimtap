import AppKit
import UniformTypeIdentifiers

extension PimTapController {
    func runDefault() {
        if let first = actions.first { run(first) }
    }

    func run(_ action: Action) {
        guard !executing, hasSession, !suspended, !field.isComposing, let item = selected else { return }
        guard actions.contains(action) else { return }
        session.results.freeze()
        if case .plugin = item.object {
            if action == .managePlugin { showSettings(.plugins) }
            else if action == .open { enterSelection() }
            return
        }
        if action == .open, case .utility(let command) = item.object, case .language = command {
            guard openDialog == nil, (field.editor?.string ?? field.stringValue) == session.text,
                  store.utilityCommands(session.query).contains(command) else { return }
            runUtility?(command)
            return
        }
        switch action {
        case .editWebsite: showSettings(.websites, item: item)
        case .openWebsite, .searchWebsite, .searchRepositories:
            if action != .openWebsite && session.scope.website == nil { enterSelection() }
            else { openWebsite(item) }
        case .capture, .setWake, .endWake, .cleanKeys, .sleepDisplay:
            guard openDialog == nil, case .utility(let command) = item.object,
                  (field.editor?.string ?? field.stringValue) == session.text,
                  PowerCommand.matches(session.query, captureEnabled: preferences.enabled(.capture)).contains(command) else { return }
            runUtility?(command)
        case .runCommand, .editCommand, .copyCommand:
            guard preferences.enabled(.terminal), case .command(let command) = item.object, session.inTerminal else { return }
            switch action {
            case .runCommand: runCommand(command)
            case .editCommand:
                navigate { session.type(preferences.terminal.trigger.rawValue + " " + command.text) }
                beginEditing()
            default:
                if ClipBoard.copy(command.text, to: pasteboard) { finish(restore: true) }
                else { view.notice(L.text("execution.canTCopyTheCommand")) }
            }
        case .copyAnswer:
            guard preferences.enabled(.calculator), case let .calculation(result) = item.object else { return }
            if ClipBoard.copy(result.value, to: pasteboard) { finish(restore: true) }
            else { view.notice(L.text("execution.canTCopyTheResult")) }
        case .reuseAnswer: navigate { session.fillCalculation() }
        case .enter, .projects: enterSelection()
        case .level:
            guard let disk = item.object.local, disk.kind == .folder, session.filePolicy.verifiedFile(disk) != nil else { view.notice(L.text("execution.folderChangedSelectItAgain")); return }
            let path = session.query.isPath
            navigate { session.enter(.directory(disk, .current), viaPath: path) }
        case .inspect:
            if let disk = item.object.local { inspect(disk) }
        case .alias: editAlias(item)
        case .source: showSettings(.browsers)
        case .access: showSettings(.files)
        case .chooseBrowser, .openWith, .chooseEditor, .editFolder: openWith(item)
        case .quit, .forceQuit: confirmQuit(item, force: action == .forceQuit)
        default: execute(item, action: action)
        }
    }

    private func openWebsite(_ item: Item) {
        guard case let .website(_, address) = item.object, openDialog == nil else { return }
        let generation = session.results.generation
        let send = { [weak self] in
            guard let self, generation == session.results.generation, selected?.object == item.object else { return }
            execute(item, action: .openWebsite)
        }
        reviewWebsite(address, send: send)
    }

    private func reviewWebsite(_ address: WebAddress, customEngine: Bool = false, send: @escaping () -> Void) {
        if address.needsConfirmation || customEngine {
            confirm(L.text("website.review"), detail: L.text("website.confirm", address.host, address.original),
                    button: L.text("website.open"), completion: send)
        } else { send() }
    }

    func searchWeb() {
        guard hasSession, !suspended, !executing, openDialog == nil, !field.isComposing,
              let search = session.webSearch, (field.editor?.string ?? field.stringValue) == session.text else { return }
        let generation = session.results.generation
        let id = sessionID
        reviewWebsite(search.address, customEngine: !SearchEngine.presets.contains(search.engine)) { [weak self] in
            guard let self, hasSession, sessionID == id, !suspended, !executing, openDialog == nil else { return }
            executing = true
            executionTask = Task { [weak self] in
                guard let self, sessionID == id else { return }
                defer { if sessionID == id { executing = false; executionTask = nil } }
                guard !Task.isCancelled, generation == session.results.generation, !field.isComposing,
                      (field.editor?.string ?? field.stringValue) == session.text else { return }
                guard search == WebSearch(session.query, preferences: preferences) else {
                    session.refresh()
                    view.notice(L.text("webSearch.changed"))
                    return
                }
                do {
                    try await openPreferredBrowser(search.address.url)
                    guard !Task.isCancelled, sessionID == id else { return }
                    finish(restore: false)
                } catch {
                    guard !Task.isCancelled, sessionID == id else { return }
                    failure(L.text("website.openFailed"), direct: false)
                }
            }
        }
    }

    private func openPreferredBrowser(_ url: URL) async throws {
        let browser = preferences.webBrowserID.flatMap { id in WebBrowsers.installed().first { $0.bundleID == id } }
        try await openWebPage(url, browser?.url)
    }

    private func runCommand(_ command: TerminalCommand) {
        guard openDialog == nil, TerminalCommand.valid(command.text), (field.editor?.string ?? field.stringValue) == session.text else { return }
        let id = sessionID
        let app = preferences.terminal.application
        executing = true
        executionTask = Task { [weak self] in
            guard let self, sessionID == id, !Task.isCancelled else { return }
            defer { if sessionID == id { executing = false; executionTask = nil } }
            do {
                try await runTerminal(app, command.text)
                guard sessionID == id, !Task.isCancelled else { return }
                if pinned { session.type(""); field.stringValue = "" }
                finish(restore: false)
            } catch {
                guard sessionID == id, !Task.isCancelled else { return }
                let reason = error as? TerminalApp.Failure ?? .delivery
                switch reason {
                case .denied: store.diagnostics.record(.terminalDenied)
                case .unavailable: store.diagnostics.record(.terminalUnavailable)
                case .delivery: store.diagnostics.record(.terminalDeliveryFailed)
                }
                failure(reason.displayName, direct: false)
            }
        }
    }

    private func confirmQuit(_ item: Item, force: Bool) {
        guard let app = running(item) else {
            session.runningAppsChanged()
            view.notice(L.text("execution.theAppQuitOrRestarted"))
            return
        }
        let title = force ? L.text("execution.forceQuit") : L.text("execution.quitApp")
        let warning = force ? L.text("execution.youMayLoseUnsavedChanges") : L.text("execution.theAppMayAskYou")
        let detail = L.text("execution.confirmQuit", title, item.title, app.processIdentifier, app.bundleURL?.path ?? "", warning)
        confirm(title, detail: detail, button: title) { [weak self] in
            guard let self else { return }
            guard selected?.id == item.id, !app.isTerminated, app == running(item) else {
                session.runningAppsChanged()
                view.notice(L.text("execution.theAppQuitOrChanged"))
                return
            }
            let sent = force ? app.forceTerminate() : app.terminate()
            if !sent { store.diagnostics.record(.quitRejected) }
            view.notice(sent ? (force ? L.text("execution.forceQuitRequested") : L.text("execution.quitRequested")) : L.text("execution.theAppDeclinedTheQuit"))
        }
    }

    func execute(_ item: Item, action: Action, chosen: DiskObject? = nil, defaultFor type: UTType? = nil, direct: Bool = false) {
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
            let valid = await revalidate(item, direct: direct)
            guard !Task.isCancelled, sessionID == id else { return }
            guard valid, direct || (session.results.generation == generation && selected?.id == selectedID),
                  handler == nil || handler?.refreshed() != nil else {
                store.diagnostics.record(.targetChanged, kind: item.kind)
                failure(L.text("execution.targetChangedOrUnavailablePress"), direct: direct)
                return
            }
            let opensLauncher = (action == .open || action == .activate) && item.object.local?.isCurrentApplication == true
            if !opensLauncher, handler == nil, action == .open || action == .activate,
               let disk = item.object.local, disk.kind == .app {
                guard disk.isSafeToOpen else {
                    store.diagnostics.record(.openFailed, kind: item.kind)
                    failure(L.text("execution.actionFailedCheckPermissionsOr"), direct: direct)
                    return
                }
                let shouldRemember = !direct && canSave(item) && preferences.recentEnabled && !query.isSensitive
                let shouldRecordOpen = (direct || !session.browsingPath) && !isPrivateSession()
                let wasPinned = pinned
                executing = false
                executionTask = nil
                finish(restore: false)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        let launched = try await openApplication(disk.url)
                        didLaunch?(launched)
                        if shouldRemember { store.update { $0.remember(disk) } }
                        if shouldRecordOpen { onOpen?(item, direct ? nil : query) }
                    } catch {
                        store.diagnostics.record(.openFailed, kind: item.kind, code: (error as NSError).code)
                        let message = L.text("execution.appOpenFailed", item.title)
                        if wasPinned && hasSession {
                            view.notice(message)
                        } else {
                            notifyAfterDismiss(message)
                        }
                    }
                }
                return
            }
            let success: Bool
            if opensLauncher {
                success = true
            } else if isCopy {
                success = copyObject(item, as: action)
            } else if action == .reveal, let url = item.object.fileURL {
                success = NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
            } else if action == .switchTab, case .tab(let tab) = item.object {
                success = await activateTab?(tab) ?? false
            } else {
                success = await open(item, with: handler)
            }
            guard !Task.isCancelled, sessionID == id else { return }
            if !success {
                if isCopy { store.diagnostics.record(.copyFailed, kind: item.kind) }
                else if action == .switchTab { store.diagnostics.record(.tabSwitchFailed) }
                else if action == .reveal { store.diagnostics.record(.revealFailed, kind: item.kind) }
                if item.kind == .website { failure(L.text("website.openFailed"), direct: direct); return }
                failure(isCopy ? L.text("clipController.canTWriteToThe") : action == .switchTab ? L.text("execution.theTabChangedOrDisconnected") : L.text("execution.actionFailedCheckPermissionsOr"), direct: direct)
                return
            }
            let opened = action == .open || action == .activate || action == .switchTab
            if opened && (direct || session.results.generation == generation) {
                if !direct, let disk = item.object.local, canSave(item), preferences.recentEnabled, !query.isSensitive {
                    store.update { $0.remember(disk) }
                }
                if direct || !session.browsingPath { onOpen?(item, direct ? nil : query) }
            }
            if let type, action == .open, let chosen, let file = item.object.local, file.kind == .file {
                do {
                    // Opening can yield to another app. Recheck both endpoints before changing the association.
                    guard isCurrent(file), chosen.refreshed() != nil,
                          try file.url.resourceValues(forKeys: [.contentTypeKey]).contentType == type else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    try await setDefaultApplication(chosen.url, type)
                } catch {
                    guard !Task.isCancelled, sessionID == id else { return }
                    failure(L.text("execution.defaultAppFailed"), direct: false)
                    return
                }
                guard !Task.isCancelled, sessionID == id else { return }
            }
            if opensLauncher {
                // Reuse the current launcher instead of reopening and then dismissing it.
                executing = false
                executionTask = nil
                if hasSession { navigate { session.start() } }
                else { show() }
            } else {
                finish(restore: isCopy)
            }
        }
    }

    func failure(_ message: String, direct: Bool) {
        if direct && !hasSession { show(); session.quick(true) }
        view.notice(message)
        if hasSession && !panel.isKeyWindow { panel.focus() }
    }

    func revalidate(_ item: Item, direct: Bool = false) async -> Bool {
        switch item.object {
        case .utility, .entry, .plugin, .calculation, .command: return false
        case .running(let app): return app.resolve() != nil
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
            let policy = direct ? prefs.filePolicy : session.filePolicy
            return await Task.detached(priority: .userInitiated) {
                if disk.kind == .app {
                    guard disk.refreshed() != nil else { return false }
                    return disk.url == AppCatalog.finder || disk.bundleID == Browser.safari.bundleID && disk.url.path == AppCatalog.safariSystemPath ||
                        prefs.applicationPolicy.verified().allowed(disk.url)
                }
                return policy.verifiedFile(disk) != nil
            }.value
        case .bookmark(let mark):
            guard preferences.bookmarks[mark.browser, default: .off] != .off else { return false }
            return await validateBookmark?(item) ?? false
        case .tab(let tab):
            guard preferences.tabs[tab.browser, default: .off].allows(session.scope, tab.browser, category: .tabs),
                  session.tabs.contains(where: { $0.object == item.object }) else { return false }
            return await verifyTab?(tab) ?? false
        case let .website(site, address):
            guard preferences.websites.contains(site), !field.isComposing,
                  (field.editor?.string ?? field.stringValue) == session.text else { return false }
            if let scope = session.scope.website { return site == scope && address == site.search(session.text) }
            return session.scope.category == .all && address == site.homepage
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
            view.notice(L.text("execution.chooseADownloadedLocalFolder"))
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
                if !Task.isCancelled && sessionID == request { view.notice(L.text("execution.projectOrEditorChangedRefresh")) }
                return
            }
            do {
                try await openProject(URL(fileURLWithPath: folder.url.path, isDirectory: true), editor.url)
                if !Task.isCancelled && sessionID == request { finish(restore: false) }
            } catch {
                if !Task.isCancelled && sessionID == request {
                    store.diagnostics.record(.openFailed, kind: .project, code: (error as NSError).code)
                    failure(L.text("execution.theEditorCanTOpen"), direct: false)
                }
            }
        }
    }

    static func launchApplication(_ url: URL) async throws -> NSRunningApplication {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        // Opening an existing instance sends a reopen event. Activation alone
        // can switch the menu bar while leaving the window in the Dock.
        return try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    static func openInIDE(_ location: URL, _ editor: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        config.addsToRecentItems = false
        _ = try await NSWorkspace.shared.open([location], withApplicationAt: editor, configuration: config)
    }

    static func openURL(_ url: URL, _ application: URL?) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.promptsUserIfNeeded = false
        if let application {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: application, configuration: config)
        } else {
            _ = try await NSWorkspace.shared.open(url, configuration: config)
        }
    }

    func open(_ item: Item, with handler: DiskObject?) async -> Bool {
        func failed(code: Int? = nil) -> Bool {
            if !Task.isCancelled { store.diagnostics.record(.openFailed, kind: item.kind, code: code) }
            return false
        }
        do {
            if let editor = handler, let folder = item.object.project?.target ?? item.object.local, folder.kind == .folder {
                guard session.applications.contains(where: { $0.object.local == editor }),
                      preferences.applicationPolicy.verified().allowed(editor.url),
                      ProjectEditor.identify(editor) != nil,
                      session.filePolicy.verifiedFile(folder) != nil else { return failed() }
                try await openProject(URL(fileURLWithPath: folder.url.path, isDirectory: true), editor.url)
            } else if let project = item.object.project {
                guard handler == nil else { return failed() }
                let target = URL(fileURLWithPath: project.target.url.path, isDirectory: project.target.kind == .folder)
                try await openProject(target, project.editor.app.url)
            } else if let disk = item.object.local {
                guard disk.isSafeToOpen else { return failed() }
                if disk.kind == .app {
                    let launched = try await openApplication(disk.url)
                    didLaunch?(launched)
                } else {
                    try await openFile(disk.url, handler?.url)
                }
            } else if let address = item.object.webAddress {
                // Requery after validation so an uninstalled browser cannot be
                // launched from a stale preference or a stale picker row.
                if let handler {
                    guard WebBrowsers.installed().contains(where: { $0.id == handler.id && $0.identity == handler.identity }) else { return failed() }
                    try await openWebPage(address.url, handler.url)
                } else {
                    try await openPreferredBrowser(address.url)
                }
            } else { return failed() }
            return true
        } catch {
            return failed(code: (error as NSError).code)
        }
    }

    func copyObject(_ item: Item, as action: Action) -> Bool {
        if action == .copyFile, let file = item.object.local {
            pasteboard.clearContents()
            return pasteboard.writeObjects([file.url as NSURL])
        }
        guard let string = item.object.fileURL?.path ?? item.object.webAddress?.original else { return false }
        return ClipBoard.copy(string, to: pasteboard)
    }

    func copyAddress() {
        guard let address = session.address else { return }
        if ClipBoard.copy(address.original, to: pasteboard) { finish(restore: true) }
        else { view.notice(L.text("execution.canTCopyTheUrl")) }
    }

    func finish(restore: Bool) {
        guard hasSession else { return }
        if pinned {
            panel.resignKey()
            if restore { restoreFocus() }
            render()
            view.notice(restore ? L.text("execution.copiedPinned") : L.text("execution.openedPinned"))
        } else { dismiss(restore: restore) }
    }
}

extension Query {
    var isSensitive: Bool {
        scope.website != nil || isPath || normalized.count > 64 || (normalized.count >= 6 && normalized.allSatisfy(\.isNumber)) ||
            normalized.rangeOfCharacter(from: CharacterSet(charactersIn: "@/\\:?=&")) != nil
    }
}
