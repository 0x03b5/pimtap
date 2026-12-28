import AppKit

private extension Category {
    var menuSymbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .apps: "app.dashed"
        case .files: "doc.on.doc"
        case .folders: "folder"
        case .contents: "doc.text.magnifyingglass"
        case .recentProjects: "clock.arrow.circlepath"
        case .bookmarks: "bookmark"
        case .tabs: "macwindow.on.rectangle"
        case .calculator: "plus.forwardslash.minus"
        case .quitApps: "xmark.octagon"
        case .clipboard: "doc.on.clipboard"
        }
    }
}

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
        view.emptyBody.toolTip = nil
        defer { status.setAccessibilityLabel(status.title) }
        status.useTint = state == .timeout || state == .unavailable || state == .changed || state == .partial ||
            state == .noRoots || !session.results.added.isEmpty
        status.isEnabled = true
        if session.scope.website != nil {
            view.help.stringValue = L.text("website.back")
            return
        }
        if selected?.kind == .website {
            status.title = L.text("website.manage")
            view.help.stringValue = ""
            return
        }
        if session.inTerminal {
            let settings = preferences.terminal
            status.title = L.text("navigation.terminalSettings")
            view.emptyTitle.stringValue = !issue.isEmpty ? L.text("navigation.checkTheCommand") : session.pending ? L.text("navigation.readingHistory") : L.text("navigation.enterACommand")
            view.emptyBody.stringValue = !issue.isEmpty ? issue : L.text("navigation.tryPwdAndPressReturn", settings.trigger.rawValue, settings.application.displayName) + (settings.searchHistory && !session.pending ? L.text("navigation.noCommandHistory") : "")
            view.emptyButton.title = L.text("featureSettings.terminalMenu")
            view.help.stringValue = empty ? L.text("navigation.onlyRunTrustedCommandsEsc") : L.text("navigation.historyEditRun", preferences.keyboardNavigation ? "⌃Tab" : "Tab")
            return
        }
        if session.scope.inQuitApps {
            let filtering = !session.text.isEmpty
            view.emptyTitle.stringValue = filtering ? L.text("navigation.noMatchingRunningApps") : L.text("navigation.noAppsToQuit")
            view.emptyBody.stringValue = L.text("navigation.onlyRegularAppsAreListed")
            view.emptyButton.title = filtering ? L.text("navigation.clearSearch") : L.text("navigation.refreshList")
            view.help.stringValue = empty ? L.text("navigation.rRefreshEscBack") : L.text("navigation.useToReselectAnApp")
            return
        }
        if session.calculating {
            view.help.stringValue = L.text("navigation.calculatedLocallyExpressionsArenT")
            return
        }
        if session.scope.inProjects {
            let source = session.projects.snapshot
            let filtering = !source.items.isEmpty && !session.text.isEmpty
            view.emptyTitle.stringValue = loading ? L.text("navigation.loadingRecentProjects") : filtering ? L.text("navigation.noMatchingProjects") : L.text("navigation.noAvailableProjects")
            view.emptyBody.stringValue = loading ? L.text("navigation.youCanKeepTyping") : filtering ? L.text("navigation.tryAProjectNamePath") : source.message
            if filtering { view.emptyButton.title = L.text("navigation.clearSearch") }
            else if source.editorCount == 0 || source.skipped > 0 { view.emptyButton.title = L.text("navigation.fileSettings") }
            else { view.emptyButton.title = session.scope.projectEditor == nil ? L.text("navigation.refreshProjects") : L.text("navigation.chooseFolder") }
            if !empty && selected == nil {
                view.help.stringValue = session.results.numberSelectsOnly ? L.text("navigation.sameProjectNameUseTo") : L.text("navigation.useToReselectAProject")
            } else {
                view.help.stringValue = session.scope.projectEditor == nil ? L.text("navigation.selectProjectOpenInIts") :
                    L.text("navigation.oChooseFolderRRefresh")
            }
            return
        }
        if session.filePending {
            status.title = L.text("navigation.searchingFiles")
            status.isEnabled = false
        } else if state == .timeout || state == .unavailable || state == .changed {
            status.title = L.text("navigation.incompleteRetry")
        } else if state == .partial {
            status.title = L.text("navigation.partialMore")
        } else if state == .noRoots {
            status.title = L.text("navigation.chooseFolderMenu")
        } else if !session.results.added.isEmpty {
            status.title = L.text("navigation.new", session.results.added.count)
        } else if !view.webSearch.isHidden {
            status.title = L.text("webSearch.settings")
        } else if quick {
            status.title = preferences.pins.isEmpty ? L.text("navigation.allSources") : L.text("navigation.organizePins")
        } else if isWebScope {
            status.title = L.text("navigation.editSources")
        } else {
            status.title = L.text("navigation.ranking")
        }
        guard empty else {
            view.help.stringValue = session.tabPartial && session.address != nil ?
                L.text("navigation.someTabsOnlySelectR") : L.text("navigation.selectItemChooseActionRun")
            return
        }
        if session.query.isPath && !session.filePending {
            view.emptyTitle.stringValue = state == .ready ? L.text("navigation.noVisibleItems") : L.text("navigation.cannotBrowsePath")
            view.emptyBody.stringValue = state == .ready ? L.text("navigation.typeDotForHidden") : state.message
            if let parent = session.pathParent {
                view.emptyBody.stringValue = L.text("navigation.availableParent", view.emptyBody.stringValue, parent.url.path)
                view.emptyBody.toolTip = parent.url.path
                view.emptyButton.title = L.text("navigation.browseParent")
            } else { view.emptyButton.title = L.text("navigation.clearSearch") }
            view.help.stringValue = L.text("navigation.searchSettingsEscBack")
            return
        }
        if state == .emptyQuery && !folder {
            if session.query.folderOnly {
                view.emptyTitle.stringValue = L.text("navigation.enterAFolderName")
                view.emptyBody.stringValue = L.text("navigation.selectAFolderAndPress", preferences.keyboardNavigation ? "⌃Tab" : "Tab")
                view.emptyButton.title = L.text("navigation.tryDesign")
            } else if session.query.fullText {
                view.emptyTitle.stringValue = L.text("navigation.enterTextToFindInside")
                view.emptyBody.stringValue = L.text("navigation.spotlightSearchesDocumentContentsIn")
                view.emptyButton.title = L.text("navigation.tryMeeting")
            } else {
                view.emptyTitle.stringValue = L.text("navigation.enterAFilenameOrExtension")
                view.emptyBody.stringValue = L.text("navigation.typePdfToFilterBy")
                view.emptyButton.title = L.text("navigation.tryPdf")
            }
            view.help.stringValue = L.text("navigation.searchFoldersEscBack")
            return
        }
        view.emptyTitle.stringValue = loading ? L.text("navigation.searching") : !issue.isEmpty ? L.text("navigation.checkYourInput") : quick ? L.text("navigation.noPinsYet") : L.text("navigation.noMatchesFound")
        view.emptyBody.stringValue = !issue.isEmpty ? issue : loading ? L.text("navigation.youCanKeepTyping") : quick ? L.text("navigation.findAnAppOrFile") :
            !state.message.isEmpty ? state.message : isWebScope ? L.text("navigation.checkSearchSettingsAndPermissions") :
            folder ? (session.scope.isSingleLevel ? L.text("navigation.thisLevelFiltersByName") : L.text("navigation.spotlightMayHaveMissedIt")) :
            L.text("navigation.tryAShorterSearchOr")
        view.emptyButton.title = quick ? L.text("navigation.allSources") : isWebScope ? SettingsPage.browsers.displayName + "…" :
            state == .noRoots ? L.text("navigation.chooseFolderMenuHint") : folder && !session.scope.isSingleLevel ? L.text("navigation.browseHere") :
            !session.text.isEmpty ? L.text("navigation.clearSearch") : L.text("pimTapDelegate.searchSettings")
        view.help.stringValue = quick ? L.text("navigation.dPinAResultReorder") : isWebScope ? L.text("navigation.escGoBackOneLevel") : L.text("navigation.searchSettingsEscBack")
    }

    func emptyAction() {
        if session.inTerminal { showSettings(.terminal); return }
        if session.scope.inQuitApps {
            if session.text.isEmpty { refreshFromKeyboard() }
            else { navigate { session.type("") } }
        } else if session.scope.inProjects {
            let source = session.projects.snapshot
            if !source.items.isEmpty && !session.text.isEmpty { navigate { session.type("") } }
            else if source.skipped > 0 || source.editorCount == 0 { showSettings(.files) }
            else if session.scope.projectEditor != nil { chooseProjectFolder() }
            else { refreshFromKeyboard() }
        } else if session.isQuick { navigate { session.enter(.category(.all)) } }
        else if isWebScope { showSettings(.browsers) }
        else if session.query.isPath {
            if let parent = session.pathParent {
                navigate { session.enter(.directory(parent, .current), viaPath: true) }
            } else { navigate { session.type("") } }
        }
        else if session.fileState == .emptyQuery && session.scope.folder == nil {
            let q = session.query
            let sample = q.folderOnly ? (q.scope.category == .folders ? L.text("navigation.designSample") : L.text("navigation.folderSample")) :
                q.fullText ? (q.scope.category == .contents ? L.text("navigation.meetingSample") : L.text("navigation.contentSample")) : "pdf "
            navigate { session.type(sample) }
        }
        else if session.fileState == .noRoots { showSettings(.files) }
        else if session.scope.folder != nil && !session.scope.isSingleLevel { navigate { session.toggleDepth() } }
        else if !session.text.isEmpty { navigate { session.type("") } }
        else { showSettings(.files) }
    }

    func statusAction() {
        if selected?.kind == .website { showSettings(.websites); return }
        if session.inTerminal { showSettings(.terminal); return }
        if [.timeout, .unavailable, .partial, .changed].contains(session.fileState) { session.retryFiles() }
        else if session.fileState == .noRoots { showSettings(.files) }
        else if !session.results.added.isEmpty { session.results.jumpToNew(); render() }
        else if !view.webSearch.isHidden { showSettings(.browsers) }
        else if session.isQuick && preferences.pins.isEmpty { emptyAction() }
        else if session.isQuick { organize() }
        else if isWebScope { showSettings(.browsers) }
        else { rankingMenu() }
    }

    func enterSelection() {
        if session.scope.website != nil { return }
        if case let .website(site, _) = selected?.object {
            guard site.hasSearch, preferences.websites.contains(site) else { return }
            view.notice("")
            navigate { session.enter(.website(site)) }
            return
        }
        if case .plugin(let command) = selected?.object {
            openPlugin(command)
            return
        }
        if selected?.object == .entry(.clipboard) { openClips?(); return }
        if session.inTerminal { run(.editCommand); return }
        guard let item = selected, let next = item.object.destination else {
            if session.scope.inProjects { view.notice(L.text("navigation.recentProjectsTypeToFilter")) }
            else if selected == nil && (session.indexing || session.pending) { view.notice(L.text("navigation.searchingSelectAResultBefore")) }
            else { view.notice(L.text("navigation.selectAnAppFolderOr")) }
            return
        }
        view.notice("")
        if let disk = item.object.local, !isCurrent(disk) || disk.isPlaceholder {
            view.notice(L.text("navigation.itemChangedOrIsnT"))
            return
        }
        let path = session.query.isPath
        navigate { session.enter(next, viaPath: path) }
    }

    func chooseScope() {
        if session.scope.website != nil { showSettings(.websites); return }
        if session.inTerminal { showSettings(.terminal); return }
        if session.calculating { showSettings(.features); return }
        if session.scope.inProjects || session.scope.inQuitApps { refreshFromKeyboard(); panel.focus(); return }
        if session.scope.folder != nil { navigate { session.toggleDepth() }; return }
        scopeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: view.filter.bounds.maxY), in: view.filter)
    }

    func scopeMenu(browserApps: [DiskObject] = WebBrowsers.installed()) -> NSMenu {
        let menu = NSMenu()
        if !session.history.isEmpty {
            menu.addItem(MenuItem(L.text("navigation.goBack"), icon: "chevron.backward") { [weak self] in self?.goBack() })
        }
        func addCategory(_ category: Category) {
            let title = switch category {
            case .calculator: L.text("searchSession.localCalculator")
            case .clipboard: preferences.clipTitle
            case .all where session.text.isEmpty: L.text("navigation.allSources")
            default: category.displayName
            }
            let hints: [Category: String] = [.recentProjects: "prj", .calculator: "calc", .quitApps: "kill", .bookmarks: "bmk", .tabs: "tabs"]
            menu.addItem(MenuItem(title, icon: category.menuSymbol, checked: session.scope == .category(category), hint: hints[category]) { [weak self] in
                guard let self else { return }
                if category == .clipboard { openClips?(); return }
                let submittedCommand = session.query.entry == category
                navigate { session.enter(.category(category), preserveText: !submittedCommand) }
            })
        }
        let tools: [Category] = [.recentProjects, .calculator, .quitApps, .clipboard]
        let allowed = Category.allCases.filter { preferences.allows($0) }
        menu.addItem(.sectionHeader(title: L.text("navigation.searchScope")))
        for category in allowed where !tools.contains(category) { addCategory(category) }
        if let search = session.webSearch {
            menu.addItem(MenuItem(L.text("webSearch.menu", search.engine.name), icon: "globe", hint: "⌥↩") { [weak self] in
                guard let self, session.webSearch == search else { return }
                searchWeb()
            })
        }
        let sources = WebBrowsers.searchSources(in: browserApps)
        if !sources.isEmpty { menu.addItem(.sectionHeader(title: L.text("navigation.filterByBrowser"))) }
        for (browser, app) in sources {
            let item = MenuItem(browser.rawValue, checked: session.scope == .browser(browser)) { [weak self] in
                guard let self else { return }
                navigate { session.enter(.browser(browser), preserveText: true) }
            }
            item.image = Icons.shared.image(for: app).copy() as? NSImage
            item.image?.size = NSSize(width: 16, height: 16)
            menu.addItem(item)
        }
        let terminal = preferences.enabled(.terminal) && session.scope.category == .all
        if terminal || tools.contains(where: allowed.contains) { menu.addItem(.sectionHeader(title: L.text("navigation.builtInFeatures"))) }
        for category in tools where allowed.contains(category) { addCategory(category) }
        if terminal {
            let trigger = preferences.terminal.trigger.rawValue
            menu.addItem(MenuItem(L.text("navigation.runTerminalCommands"), icon: "terminal", hint: trigger) { [weak self] in
                guard let self else { return }
                navigate { session.type(trigger + " ") }
            })
        }
        let commands = store.plugins.active
        if !commands.isEmpty { menu.addItem(.sectionHeader(title: L.text("navigation.plugins"))) }
        for command in commands {
            let item = MenuItem(command.displayTitle, hint: command.keywords.first) { [weak self] in
                self?.openPlugin(command)
            }
            item.image = command.icon(size: 13)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(MenuItem(L.text("pimTapDelegate.features"), icon: SettingsPage.features.symbol) { [weak self] in self?.showSettings(.features) })
        menu.addItem(MenuItem(L.text("pimTapDelegate.pluginCenter"), icon: SettingsPage.plugins.symbol) { [weak self] in self?.showSettings(.plugins) })
        if session.mode != .mixed {
            let next: Mode = session.mode == .apps ? .files : .apps
            menu.addItem(.separator())
            menu.addItem(MenuItem(L.text("navigation.useThisSession", next.displayName), icon: "arrow.left.arrow.right") { [weak self] in self?.session.changeMode(next) })
        }
        return menu
    }

    func isCurrent(_ disk: DiskObject) -> Bool {
        disk.kind == .app ? disk.refreshed() != nil : session.filePolicy.verifiedFile(disk) != nil
    }

    func pinSelected() {
        guard let item = selected, let disk = item.object.local, canSave(item), isCurrent(disk) else {
            view.notice(L.text("navigation.chooseAnAvailableLocalApp"))
            return
        }
        let removing = preferences.pins.contains { $0.id == disk.id }
        if !removing && preferences.pins.count >= 20 { view.notice(L.text("navigation.limitOf20PinsRemove")); return }
        guard store.update({ _ = $0.togglePin(disk) }) else { return }
        if session.isQuick { session.search(select: removing ? .none : .restore(disk.id)) }
        else { render() }
        view.notice(removing ? L.text("navigation.unpinned") : L.text("navigation.addedToQuickAccess"))
    }

    func movePin(_ delta: Int) {
        guard let item = selected, let index = preferences.pins.firstIndex(where: { $0.id == item.id }),
              preferences.pins.indices.contains(index + delta) else { return }
        if store.update({ $0.pins.swapAt(index, index + delta) }) { session.search(select: .restore(item.id)) }
    }

    private func organize() {
        organizeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: view.status.bounds.maxY), in: view.status)
    }

    func organizeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let pins = preferences.pins
        let recents = preferences.recents.filter { disk in !pins.contains { $0.id == disk.id } }
        let index = pins.firstIndex { $0.id == selected?.id }
        for delta in [-1, 1] {
            let item = MenuItem(delta < 0 ? L.text("navigation.moveSelectionUp") : L.text("navigation.moveSelectionDown"), icon: delta < 0 ? "arrow.up" : "arrow.down",
                                hint: delta < 0 ? "⌘↑" : "⌘↓") { [weak self] in self?.movePin(delta) }
            item.isEnabled = index.map { pins.indices.contains($0 + delta) } ?? false
            menu.addItem(item)
        }
        let byName = Dictionary(grouping: pins + recents, by: \.title)
        for (offset, disk) in (pins + recents).enumerated() {
            if offset == 0 || offset == pins.count {
                menu.addItem(.sectionHeader(title: offset < pins.count ? L.text("navigation.removeFromPins") : L.text("navigation.removeFromRecentlyOpened")))
            }
            let item = MenuItem(disk.title, icon: "minus.circle") { [weak self] in
                guard let self else { return }
                if store.update({ prefs in
                    prefs.pins.removeAll { $0.id == disk.id }
                    prefs.recents.removeAll { $0.id == disk.id }
                }) { session.search(select: .none) }
            }
            if (byName[disk.title]?.count ?? 0) > 1 {
                let folder = (disk.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
                if #available(macOS 14.4, *) { item.subtitle = folder }
                else { item.title += " · " + folder }
            }
            menu.addItem(item)
        }
        return menu
    }

    private func rankingMenu() {
        if let showRanking { showRanking(); return }
        showSettings(.privacy)
    }
}
