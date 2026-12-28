import AppKit

extension Settings {
    // Loading bookmarks and checking automation can finish while the user is navigating.
    var focusedBrowserControl: NSUserInterfaceItemIdentifier? {
        guard let view = panel.firstResponder as? NSView, view.isDescendant(of: form) else { return nil }
        return (view.superview as? SettingsChoices)?.identifier ?? view.identifier
    }

    func restoreBrowserFocus(_ id: NSUserInterfaceItemIdentifier) {
        if selectedBrowser == nil, let row = browserDirectory.rows.first(where: { $0.identifier == id }) {
            panel.makeFirstResponder(row)
            return
        }
        guard let control = form.subviews.first(where: { $0.identifier == id }) else { return }
        if let group = control as? SettingsChoices { panel.makeFirstResponder(group.options[group.selectedSegment]) }
        else { panel.makeFirstResponder(control) }
    }

    func openBrowser(_ browser: Browser) {
        guard presentedDialog == nil else { return }
        browserDirectory.savedOffset = scroll.contentView.bounds.origin
        selectedBrowser = browser
        showBrowserHelp = false
        render()
        restoreBrowserFocus(.init("web.bookmarks"))
    }

    func returnToBrowsers() {
        guard let browser = selectedBrowser else { return }
        selectedBrowser = nil
        showBrowserHelp = false
        render()
        if let row = browserDirectory.rows.first(where: { $0.identifier?.rawValue == browser.bundleID }) {
            panel.makeFirstResponder(row)
            scroll.contentView.scroll(to: browserDirectory.savedOffset)
            scroll.reflectScrolledClipView(scroll.contentView)
            row.scrollToVisible(row.bounds)
        }
    }

    func updateBrowserDirectory(_ apps: [DiskObject]) {
        browserDirectory.update(WebBrowsers.searchSources(in: apps).map { browser, app in
            let marks = defaults.bookmarks[browser, default: .off]
            let tabs = browser == .safari ? Visibility.off : defaults.tabs[browser, default: .off]
            let blocked = defaults.discoversBookmarks(browser) && needsBookmarkAccess(browser)
            let active = marks != .off || tabs != .off
            let summary = blocked ? L.text("browserDirectory.restricted") : active ? L.text("browserDirectory.configured") : L.text("browserDirectory.disabled")
            let detail: String
            if active {
                let markMode = L.text("browserDirectory.bookmarks", marks.displayName)
                detail = browser == .safari ? markMode : markMode + "  ·  " + L.text("browserDirectory.tabs", tabs.displayName)
            } else {
                detail = browser == .safari ? L.text("browserDirectory.safari") : L.text("browserDirectory.description")
            }
            return BrowserDirectory.Entry(browser: browser, name: browser.rawValue, detail: detail, status: summary,
                                          icon: Icons.shared.image(for: app))
        })
    }

    func browsers(_ apps: [DiskObject]) {
        guard let current = selectedBrowser else {
            browserPicker(apps)
            searchEnginePicker()
            form.button(L.text("website.title"), icon: "globe", width: form.width) { [weak self] in
                self?.show(.websites)
            }.identifier = .init("web.sites")
            form.rule()
            let y = form.y
            form.add(browserDirectory, height: 112, advance: 0)
            browserDirectory.onSelect = { [weak self] in self?.openBrowser($0) }
            browserDirectory.onResize = { [weak self] height in
                guard let self else { return }
                browserDirectory.setFrameSize(NSSize(width: form.width, height: height))
                form.y = y + height
                form.setFrameSize(NSSize(width: form.width, height: max(form.y + 8, scroll.contentSize.height)))
            }
            updateBrowserDirectory(apps)
            return
        }
        let blocked = defaults.discoversBookmarks(current) && needsBookmarkAccess(current)
        searchMode(current, bookmarks: true)
        let manual = defaults.bookmarkSources.filter { $0.browser == current }
        let marksEnabled = defaults.bookmarks[current, default: .off] != .off
        if marksEnabled, let text = bookmarkSummary?(current), !text.isEmpty { form.paragraph(text) }
        if blocked { folderAccess(current) }
        form.rule()
        if current == .safari {
            searchHeading(bookmarks: false)
            form.y += 26
            form.paragraph(L.text("browserSettings.safariCanTReliablyDistinguish"))
        } else {
            searchMode(current, bookmarks: false)
            if defaults.tabs[current, default: .off] != .off, let text = browserSummary?(current), !text.isEmpty {
                form.paragraph(text)
            }
        }
        form.rule()
        let helpTitle = manual.isEmpty ? L.text("browserSettings.filesPermissions") : L.text("browserSettings.filesPermissionsLabel", manual.count)
        let helpWidth = ceil((helpTitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width) + 36
        let help = form.button(helpTitle, icon: showBrowserHelp ? "chevron.down" : "chevron.right",
                               width: max(110, helpWidth), advance: 0) { [weak self] in
            guard let self else { return }
            showBrowserHelp.toggle()
            render(keepScroll: true)
            if showBrowserHelp {
                guard let header = form.subviews.first(where: { $0.identifier?.rawValue == "web.help" }) else { return }
                let top = header.frame.minY
                form.scrollToVisible(NSRect(x: 0, y: top, width: form.width, height: min(form.y - top, scroll.contentSize.height)))
            }
        }
        help.identifier = .init("web.help")
        help.setAccessibilityExpanded(showBrowserHelp)
        form.button(L.text("browserSettings.refresh"), icon: "arrow.clockwise", x: 396, width: 100) { [weak self] in
            self?.didChangeSource?()
            self?.message(L.text("browserSettings.refreshingEnabledBookmarksAndTabs"))
        }.identifier = .init("web.refresh")
        if showBrowserHelp { bookmarkFiles(manual, browser: current, blocked: blocked) }
    }

    private func searchHeading(bookmarks: Bool) {
        let symbol = NSImageView()
        symbol.image = Style.icon(bookmarks ? "bookmark" : "square.on.square", size: 16)
        symbol.contentTintColor = Style.toolLabel
        form.add(symbol, width: 24, height: 21, advance: 0)
        let title = bookmarks ? L.text("browserAutomation.bookmarks") : L.text("browserSettings.openTabs")
        form.add(Style.label(title, size: 14, weight: .semibold), x: 30, width: 141, height: 21, advance: 0)
    }

    private func modeHint(_ mode: Visibility, browser: Browser, bookmarks: Bool) -> String {
        let key = defaults.keyboardNavigation ? "⌃Tab" : "Tab"
        switch (mode, bookmarks) {
        case (.off, true): return L.text("browserSettings.bookmarksOff", browser.rawValue)
        case (.off, false): return L.text("browserSettings.tabsOff", browser.rawValue)
        case (.scope, true): return L.text("browserSettings.bookmarksCommand", "bmk", key, browser.rawValue)
        case (.scope, false): return L.text("browserSettings.tabsCommand", "tabs", key, browser.rawValue)
        case (.direct, true): return L.text("browserSettings.bookmarksGlobal", browser.rawValue)
        case (.direct, false): return L.text("browserSettings.tabsGlobal", browser.rawValue)
        }
    }

    private func searchMode(_ browser: Browser, bookmarks: Bool) {
        let title = bookmarks ? L.text("browserAutomation.bookmarks") : L.text("browserSettings.openTabs")
        let path = bookmarks ? \Preferences.bookmarks : \Preferences.tabs
        let value = defaults[keyPath: path][browser, default: .off]
        let id = NSUserInterfaceItemIdentifier(bookmarks ? "web.bookmarks" : "web.tabs")
        let modes = SettingsChoices(Visibility.allCases.map(\.displayName), layout: .modes, name: browser.rawValue + " " + title)
        modes.identifier = id
        modes.selectedSegment = Visibility.allCases.firstIndex(of: value) ?? 0
        for (mode, button) in zip(Visibility.allCases, modes.options) {
            button.setAccessibilityLabel(browser.rawValue + " " + title + L.text("clipDialogs.comma") + button.title)
            button.setAccessibilityHelp(modeHint(mode, browser: browser, bookmarks: bookmarks))
        }
        modes.change = { [weak self] index in
            guard let self, presentedDialog == nil else { return false }
            let next = Visibility.allCases[index]
            if bookmarks, next == .off, !bookmarkBindings(browser).isEmpty {
                confirmDisablingBookmarks(browser)
                return false
            }
            guard store.update({ $0[keyPath: path][browser] = next }) else { return false }
            didChangeSource?()
            render(keepScroll: true)
            restoreBrowserFocus(id)
            return true
        }
        form.add(modes, x: 176, width: 320, height: 34, advance: 0)
        form.y += 7
        searchHeading(bookmarks: bookmarks)
        form.y += 35
        form.paragraph(modeHint(value, browser: browser, bookmarks: bookmarks), color: .labelColor)
        let actionWidth: CGFloat = L.language == "en" ? 178 : 114
        if bookmarks {
            let select = form.button(L.text("browserSettings.chooseBookmarks"), icon: "folder.badge.plus", x: form.width - actionWidth, width: actionWidth, advance: 0) { [weak self] in
                self?.addBookmarks(browser)
            }
            select.identifier = .init("web.files")
            select.setAccessibilityLabel(L.text("browserSettings.chooseABookmarkFile", browser.rawValue))
            select.isEnabled = !store.readOnly
            let manual = defaults.bookmarkSources.contains { $0.browser == browser }
            let hint = if manual { L.text("browserSettings.onlySearchFilesSelectedUnder") }
                else if browser == .safari { L.text("browserSettings.chooseBookmarksPlistOrExported") }
                else if value == .off { L.text("browserSettings.automaticByDefaultPickingA") }
                else { L.text("browserSettings.findLocalBookmarksAutomaticallyOrLabel") }
            form.paragraph(hint, besideButtonOfWidth: actionWidth)
        } else {
            let check = form.button(L.text("browserSettings.automationAccess"), icon: "lock", x: form.width - actionWidth, width: actionWidth, advance: 0) { [weak self] in
                self?.checkTabAccess?(browser)
            }
            check.identifier = .init("web.automation")
            check.isEnabled = value != .off || defaults.discoversBookmarks(browser)
            check.toolTip = L.text("browserSettings.checkBrowserControlAccessLocal")
            check.setAccessibilityLabel(L.text("browserSettings.checkAutomationAccess", browser.rawValue))
            form.paragraph(L.text("browserSettings.regularWindowsOnlyReturnSwitches"), besideButtonOfWidth: actionWidth)
        }
    }

    private func folderAccess(_ browser: Browser) {
        let retry = defaults.browserFolderGrants?[browser] != nil
        form.paragraph(retry ? L.text("browserSettings.bookmarkFolderStillRestrictedCheck") :
                       L.text("browserSettings.accessRestrictedAllowAccessTo", browser.rawValue), color: .labelColor)
        form.button(L.text("browserSettings.allowFolder"), icon: "folder.badge.plus", width: 157, advance: 0, emphasis: !retry) { [weak self] in
            self?.authorizeBookmarkFolder(browser)
        }.identifier = .init("web.grant")
        form.button(L.text("browserSettings.fullDiskAccess"), icon: "lock.shield", x: 168, width: 152, emphasis: retry) { [weak self] in
            self?.showDiskAccess()
        }.identifier = .init("web.disk")
        form.paragraph(L.text("browserSettings.fullDiskAccessAlsoAllows"))
    }

    private func bookmarkFiles(_ sources: [BookmarkSource], browser: Browser, blocked: Bool) {
        for source in sources {
            form.label(source.displayProfile + "  ·  " + source.location.path, width: 398, detail: true)
            let remove = form.button(L.text("browserSettings.remove"), x: 406, width: 90) { [weak self] in
                guard let self else { return }
                if store.update({ $0.bookmarkSources.removeAll { $0 == source } }) {
                    didChangeSource?()
                    render(keepScroll: true)
                }
            }
            remove.setAccessibilityLabel(L.text("browserSettings.removeLabel", source.location.path))
            remove.isEnabled = !store.readOnly
        }
        if browser != .safari {
            form.paragraph(L.text("browserSettings.onlySelectedFilesAreSearchedLabel"))
        }
        form.paragraph(L.text("browserSettings.turningOffBookmarksClearsThis"))
        if !blocked {
            form.paragraph(L.text("browserSettings.ifStillUnreadableCheckFull"))
            form.button(L.text("browserSettings.fullDiskAccess"), icon: "lock.shield", width: 150, advance: 0) { [weak self] in
                self?.showDiskAccess()
            }.identifier = .init("web.disk")
        }
        form.button(L.text("browserSettings.showPimtapInFinder"), icon: "folder", x: blocked ? 0 : 160, width: 192) {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }

    private func searchEnginePicker() {
        let custom = defaults.websites.filter(\.hasSearch)
        let ids = SearchEngine.presets.map(\.id) + custom.map(\.resultID) + [SearchEngine.disabledID]
        let titles = SearchEngine.presets.map(\.name) + custom.map {
            L.text("webSearch.custom", $0.name, $0.alias, $0.sample?.host ?? "")
        } + [L.text("preferences.off")]
        let selected = ids.firstIndex(of: defaults.searchEngineID ?? SearchEngine.google.id)
        let picker = Picker(titles, selected: selected ?? ids.count - 1) { [weak self] index in
            guard let self, let id = ids[safe: index] else { return }
            let saved = store.update { $0.searchEngineID = id }
            render(keepScroll: true)
            if !saved { message(L.text("aliasEditor.canTSaveCheckLocal"), error: true) }
        }
        picker.identifier = .init("web.engine")
        picker.setAccessibilityLabel(L.text("webSearch.engine"))
        addWebPicker(picker, title: L.text("webSearch.engine"))
        form.paragraph(L.text(selected == nil ? "webSearch.missing" : "webSearch.privacy"))
    }

    private func browserPicker(_ apps: [DiskObject]) {
        let selected = apps.firstIndex { $0.bundleID == defaults.webBrowserID }.map { $0 + 1 } ?? 0
        let picker = Picker([L.text("browserSettings.useSystemDefaultBrowser")] + apps.map(\.title), selected: selected) { [weak self] index in
            guard let self else { return }
            let app = apps[safe: index - 1]
            if index != 0 && (app == nil || app?.refreshed() == nil) {
                render(keepScroll: true)
                message(L.text("browserSettings.browserUnavailableChooseAnother"), error: true)
                return
            }
            if !store.update({ $0.webBrowserID = app?.bundleID }) { render(keepScroll: true); return }
            render(keepScroll: true)
        }
        picker.setAccessibilityLabel(L.text("browserSettings.openWebpagesWith"))
        picker.item(at: 0)?.image = Style.icon("globe", size: 14)
        for (index, app) in apps.enumerated() {
            let icon = Icons.shared.image(for: app).copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            picker.item(at: index + 1)?.image = icon
            picker.item(at: index + 1)?.toolTip = app.url.path
        }
        picker.identifier = .init("web.open")
        addWebPicker(picker, title: L.text("browserSettings.openWebpagesWith"))
        if defaults.webBrowserID != nil && selected == 0 {
            form.paragraph(L.text("browserSettings.selectedBrowserMissingUsingThe"))
        } else {
            form.paragraph(L.text("browserSettings.appliesToBookmarksAndUrls"))
        }
    }

    private func addWebPicker(_ picker: Picker, title: String) {
        form.y += 6
        form.add(Style.label(title, size: 14, weight: .semibold), width: 180, height: 22, advance: 0)
        form.y -= 6
        form.add(picker, x: 216, width: 280, height: 32, advance: 39)
    }

    private func bookmarkBindings(_ browser: Browser) -> [Binding] {
        let files = Set(defaults.bookmarkSources.filter { $0.browser == browser }.map(\.id))
        return defaults.bindings.filter { binding in
            binding.target.automaticBrowser == browser || binding.target.source.map(files.contains) == true
        }
    }

    private func confirmDisablingBookmarks(_ browser: Browser) {
        let bindings = bookmarkBindings(browser)
        let dialog = Dialog(L.text("browserSettings.turnOffBookmarkSearch"), size: NSSize(width: 440, height: 185), confirm: L.text("browserSettings.turnOffRemove"))
        dialog.routeReview()
        _ = dialog.note(L.text("browserSettings.turnOffBookmarkSearchLabel", browser.rawValue), y: 18, height: 27, size: 17, title: true)
        let warning = dialog.note(L.text("browserSettings.removesBookmarkBindingsIncludingAliases", bindings.count), y: 56, height: 68)
        dialog.validate = { [weak self] in
            guard let self, bookmarkBindings(browser) == bindings,
                  store.update({ $0.bookmarks[browser] = .off }) else {
                warning.stringValue = L.text("browserSettings.bindingsChangedOrSettingsCouldn")
                warning.textColor = .systemRed
                return false
            }
            return true
        }
        presentSettingsDialog(dialog) { [weak self] in self?.didChangeSource?() }
    }

    private func authorizeBookmarkFolder(_ browser: Browser) {
        guard defaults.discoversBookmarks(browser) else { return }
        chooseLocation(bookmarks: browser, authorizeRoot: true) { [weak self] url in
            self?.saveFolderAccess(url, browser: browser, support: AppLocations.current.support)
        }
    }

    func saveFolderAccess(_ url: URL, browser: Browser, support: URL) {
        guard defaults.discoversBookmarks(browser) else { return }
        do {
            let grant = try BrowserFolderAccess.grant(for: url, browser: browser, support: support)
            if store.update({ prefs in
                var grants = prefs.browserFolderGrants ?? [:]
                grants[browser] = grant
                prefs.browserFolderGrants = grants
            }) { didChangeSource?() }
        } catch BookmarkError.wrongSource {
            message(L.text("browserSettings.keepTheBrowserRootFolder"), error: true)
        } catch {
            didChangeSource?()
            message(L.text("browserSettings.canTSaveFolderAccess"), error: true)
        }
    }

    func addBookmarks(_ browser: Browser) {
        chooseLocation(bookmarks: browser) { [weak self] url in
            guard let self else { return }
            let sources: [BookmarkSource]
            if DiskObject.read(url)?.kind == .folder {
                if defaults.discoversBookmarks(browser), url.localPath == BookmarkSource.profileRoot(browser, support: AppLocations.current.support)?.localPath {
                    saveFolderAccess(url, browser: browser, support: AppLocations.current.support)
                    return
                }
                sources = BookmarkSource.profileFiles(browser, in: url)
                guard !sources.isEmpty else { message(L.text("browserSettings.noReadableBookmarksOrAccountbookmarks"), error: true); return }
            } else {
                let profile = url.deletingLastPathComponent().lastPathComponent
                let name = switch url.lastPathComponent {
                case "Bookmarks", "AccountBookmarks": profile
                default: url.deletingPathExtension().lastPathComponent
                }
                sources = [BookmarkSource(id: UUID(), location: url, browser: browser, profile: name)]
            }
            let existing = Set(defaults.bookmarkSources.map(\.location))
            let additions = sources.filter { !existing.contains($0.location) }
            guard !additions.isEmpty else { message(L.text("browserSettings.theseFilesHaveAlreadyBeen")); return }
            if store.update({ preferences in
                preferences.bookmarkSources.append(contentsOf: additions)
                if preferences.bookmarks[browser, default: .off] == .off { preferences.bookmarks[browser] = .scope }
            }) {
                didChangeSource?()
                render(keepScroll: true)
            }
        }
    }
}
