import AppKit
import UniformTypeIdentifiers

extension Settings: NSSearchFieldDelegate {
    enum PluginStatus {
        case notice(String)
        case failure(id: String?, reason: String, summary: String? = nil)
    }

    func plugins(keeping field: NSSearchField? = nil) {
        let registry = store.plugins
        let mode = SettingsChoices([L.text("pluginSettings.marketplace"), L.text("pluginSettings.installed", registry.installed.count)], layout: .modes, name: L.text("pluginSettings.pluginList"))
        mode.selectedSegment = showInstalledPlugins ? 1 : 0
        mode.change = { [weak self] index in
            guard let self, presentedDialog == nil else { return false }
            showInstalledPlugins = index == 1
            marketQuery = ""
            render()
            let next = form.subviews.compactMap { $0 as? SettingsChoices }.first
            if let next { panel.makeFirstResponder(next.options[index]) }
            return true
        }
        form.add(mode, width: 243, height: 32, advance: 0)
        form.button(marketTask == nil ? L.text("browserSettings.refresh") : L.text("dialogs.cancel"), icon: marketTask == nil ? "arrow.clockwise" : "xmark", x: 265, width: 86, advance: 0) { [weak self] in
            guard let self else { return }
            if marketTask != nil { cancelMarketTask(); render(); return }
            performMarketTask(L.text("pluginSettings.refreshingVerifiedCatalog")) {
                try await registry.refresh()
                return L.text("pluginSettings.marketplaceRefreshed")
            }
        }
        form.button(L.text("pluginSettings.importPlugin"), icon: "square.and.arrow.down", x: 354, width: 142, advance: 44) { [weak self] in
            self?.choosePlugin()
        }.isEnabled = marketTask == nil && !store.readOnly
        if field == nil {
            let search = NSSearchField()
            search.placeholderString = L.text("pluginSettings.searchByNameDeveloperOr")
            search.setAccessibilityLabel(L.text("pluginSettings.searchPlugins"))
            search.stringValue = marketQuery
            search.delegate = self
            form.add(search, height: 26, advance: 35)
        } else { form.y += 35 }
        pluginList()
    }

    private func pluginList() {
        let registry = store.plugins
        let location = registry.source.directory?.host ?? L.text("pluginSettings.localCatalog")
        let hint = showInstalledPlugins ? L.text("pluginSettings.enableAPluginTypeIts") : L.text("pluginSettings.verifiedPluginsOnlyEnableManually", location)
        form.paragraph(hint)
        let all = showInstalledPlugins ? registry.installed.values.sorted { $0.command.displayTitle < $1.command.displayTitle } : registry.catalog?.releases ?? []
        let term = Text.normalized(marketQuery)
        let rows = all.filter { entry in
            let c = entry.command
            return term.isEmpty || Text.normalized((c.searchTitles + [c.author, c.detail, c.displayDetail] + c.keywords).joined(separator: " ")).contains(term)
        }
        for release in rows {
            let local = registry.installed[release.command.id]
            pluginRow(local ?? release, installed: local, update: local.flatMap { registry.update(for: $0) })
        }
        if rows.isEmpty {
            form.rule()
            if !term.isEmpty { form.paragraph(L.text("pluginSettings.noMatchingPluginsTryAnother")) }
            else if showInstalledPlugins { form.paragraph(L.text("pluginSettings.noPluginsInstalledVisitThe")) }
            else if registry.source.key == nil { form.paragraph(PluginError.unavailable.displayName) }
            else { form.paragraph(L.text("pluginSettings.noPluginsAvailableRefreshThe")) }
        }
        let enabled = defaults.pluginAutoImport == true
        let auto = PreferenceSwitch()
        auto.identifier = .init("market.autoImport")
        auto.state = enabled ? .on : .off
        auto.setAccessibilityLabel(L.text("pluginSettings.autoImportVerifiedPlugins"))
        auto.isEnabled = registry.source.key != nil && !store.readOnly
        auto.changed = { [weak self] value in
            guard let self else { return false }
            do {
                try registry.watchInbox(value)
                guard store.update({ $0.pluginAutoImport = value }) else {
                    try? registry.watchInbox(!value)
                    return false
                }
                message(value ? L.text("pluginSettings.autoImportOnEnableImported") : L.text("pluginSettings.autoImportStopped"))
                return true
            } catch { message(error.localizedDescription, error: true); return false }
        }
        let folder = form.button(L.text("pluginSettings.importFolder"), icon: "folder", advance: 0) { [weak self] in
            do { try registry.prepareInbox(); NSWorkspace.shared.open(registry.inbox) }
            catch { self?.message(error.localizedDescription, error: true) }
        }
        form.switchRow(L.text("pluginSettings.autoImportVerifiedPlugins"), detail: Style.label(L.text("pluginSettings.checksOnlyThisFolderKeeps"), size: 12, color: Style.muted), control: auto, link: folder)
        switch pluginStatus {
        case .failure(let id, let reason, let summary):
            let inline = rows.contains { $0.command.id == id }
            message(inline ? summary ?? reason : reason, error: true)
        case .notice(let text): message(text)
        case nil: if let problem = registry.problem { message(problem, error: true) }
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard page == .plugins, let search = notification.object as? NSSearchField,
              let editor = search.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        marketQuery = search.stringValue
        refreshPluginList(filterOnly: true)
    }

    // Keep the field editor, selection and any marked input intact during filtering and downloads.
    func refreshPluginList(filterOnly: Bool = false) {
        guard page == .plugins, let search = form.subviews.compactMap({ $0 as? NSSearchField }).first else { return }
        if search.currentEditor() == nil { render(keepScroll: true); return }
        if filterOnly {
            form.y = search.frame.minY + 35
            for view in form.subviews where view.frame.minY >= form.y { view.removeFromSuperview() }
            pluginList()
        } else {
            for view in form.subviews where view !== search { view.removeFromSuperview() }
            form.y = 12
            plugins(keeping: search)
        }
        form.place(0, 0, form.width, max(form.y + 8, scroll.contentSize.height))
        panel.recalculateKeyViewLoop()
    }

    private func pluginRow(_ release: PluginRelease, installed: PluginRelease?, update: PluginRelease?) {
        let registry = store.plugins, command = release.command, y = form.y
        let blocked = registry.revoked(release)
        let enabled = !blocked && installed != nil && defaults.pluginStates?[command.id] == true
        let textWidth: CGFloat = update == nil ? 335 : 251
        let icon = NSImageView()
        icon.image = command.icon(size: 22)
        icon.contentTintColor = Style.blue
        let title = Style.label(command.displayTitle, size: 14, weight: .semibold)
        let details = Style.paragraph(command.displayDetail, size: 12, color: Style.muted)
        let size = Int64(release.bytes).formatted(.byteCount(style: .file).locale(L.locale))
        let info = [blocked ? L.text("pluginSettings.withdrawn") : command.author + L.text("pluginSettings.verified"), size, command.network ? L.text("pluginSettings.network") : L.text("pluginSettings.offline"), command.keywords.prefix(2).joined(separator: " / ")]
        let meta = Style.label(info.joined(separator: "   ·   "), size: 11.5, color: blocked ? .systemRed : Style.muted)
        form.add(Line(), height: 1, advance: 0)
        form.install(icon, title, details, meta)
        icon.place(2, y + 14, 34, 34)
        let measured = details.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 1000))
        let detailHeight = max(21, ceil(measured?.height ?? 0) + 4)
        title.place(46, y + 8, textWidth, 21)
        details.place(46, y + 29, textWidth, detailHeight)
        meta.place(46, y + 29 + detailHeight, 445, 21)
        for field in [title, details, meta] { field.toolTip = field.stringValue }
        if installed == nil || update != nil {
            let target = update ?? release
            let install = registry.source.directory?.isFileURL == true ? L.text("pluginSettings.install") : L.text("pluginSettings.download")
            let label = update == nil ? install : L.text("pluginSettings.update")
            let x: CGFloat = update == nil ? 394 : 300
            let action = form.button(label, icon: "arrow.down.circle", x: x, width: 96, advance: 0) { [weak self] in
                self?.confirmPlugin(target, removing: false) { try await registry.download(target) }
            }
            action.place(x, y + 13, 96, 31)
            action.isEnabled = marketTask == nil && !store.readOnly
            action.setAccessibilityLabel(label + " " + command.displayTitle)
        }
        if let installed {
            if !enabled && showInstalledPlugins {
                let remove = SettingsAction(icon: "trash", hint: L.text("pluginSettings.remove", command.displayTitle)) { [weak self] in
                    self?.confirmPlugin(installed, removing: true) { try registry.remove(installed) }
                }
                remove.isEnabled = marketTask == nil && !store.readOnly
                form.addSubview(remove)
                remove.place(398, y + 12, 34, 32)
            }
            if !registry.revoked(installed) {
                toggle(command.displayTitle, id: "plugin." + command.id, enabled: enabled, y: y + 15) { [weak self] value in
                    guard let self else { return false }
                    do {
                        try registry.setEnabled(value, for: installed)
                        pluginStatus = .notice(value ? L.text("pluginSettings.enabledTypeAndPressReturn", command.keywords[0]) : L.text("pluginSettings.disabled", command.displayTitle))
                        render(keepScroll: true)
                        return true
                    } catch { message(error.localizedDescription, error: true); return false }
                }
            }
        }
        form.y += 60 + detailHeight
        if case .failure(let id, let reason, _) = pluginStatus, id == command.id {
            form.paragraph(reason, color: .systemRed)
        }
    }

    private func confirmPlugin(_ release: PluginRelease, removing: Bool, action: @escaping @MainActor () async throws -> Void) {
        let c = release.command
        let updating = store.plugins.installed[c.id] != nil
        let verb = removing ? L.text("browserSettings.remove") : updating ? L.text("pluginSettings.update") : L.text("pluginSettings.install")
        let warning = removing ? L.text("pluginSettings.deletesTheLocalPluginAnd") :
            L.text("pluginSettings.thisNativePluginRunsIn",
                   c.network ? L.text("pluginSettings.withNetworkAccess") : L.text("pluginSettings.withoutNetworkAccess"),
                   updating ? L.text("pluginSettings.updatingReplacesTheOldVersion") : L.text("pluginSettings.pluginsStartDisabled"))
        let dialog = Dialog(L.text("pluginSettings.plugin", verb), size: NSSize(width: 468, height: 235), confirm: verb)
        _ = dialog.note(L.text("pluginSettings.confirmOperation", verb, c.displayTitle), y: 16, height: 46, size: 15, title: true)
        _ = dialog.note(L.text("pluginSettings.verifiedAuthor", c.author, c.id), y: 65, height: 52)
        _ = dialog.note(warning, y: 121, height: 53)
        dialog.routeReview()
        presentSettingsDialog(dialog) { [weak self] in
            self?.performMarketTask(L.text("pluginSettings.operationInProgress", verb, c.displayTitle),
                                    target: (c.id, L.text("pluginSettings.operationFailed", verb, c.displayTitle))) {
                try await action()
                return removing ? L.text("pluginSettings.removed", c.displayTitle) : L.text("pluginSettings.operationComplete", verb, c.displayTitle)
            }
        }
    }

    private func choosePlugin() {
        guard presentedDialog == nil else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [UTType(filenameExtension: "pimtapplugin") ?? .data]
        picker.prompt = L.text("pluginSettings.checkPlugin")
        picker.resolvesAliases = false
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url, panel.isVisible else { return }
            let registry = store.plugins
            do {
                let package = try registry.localPackage(url)
                let release = try package.receipt.verified(PluginRelease.self, key: registry.source.key)
                showInstalledPlugins = true
                marketQuery = ""
                confirmPlugin(release, removing: false) { try registry.install(package) }
            } catch { message(error.localizedDescription, error: true) }
        }
    }

    func cancelMarketTask() {
        marketTask?.cancel()
        marketTask = nil
        pluginStatus = nil
    }

    private func performMarketTask(_ title: String, target: (id: String, failure: String)? = nil,
                                   action: @escaping @MainActor () async throws -> String) {
        guard marketTask == nil else { return }
        pluginStatus = .notice(title)
        marketTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            do {
                let result = try await action()
                guard !Task.isCancelled else { return }
                pluginStatus = .notice(result)
            } catch {
                guard !Task.isCancelled else { return }
                store.diagnostics.record(.pluginMarketFailed, code: (error as NSError).code)
                let reason: String
                if error as? PluginError == .missing, store.plugins.source.directory?.isFileURL == true {
                    reason = L.text("pluginSettings.localPackageMissing")
                } else {
                    reason = (error as? PluginError)?.displayName ?? L.text("pluginSettings.actionFailedCheckTheNetwork")
                }
                pluginStatus = .failure(id: target?.id, reason: reason, summary: target?.failure)
            }
            marketTask = nil
            if page == .plugins { refreshPluginList() }
        }
        render(keepScroll: true)
    }
}
