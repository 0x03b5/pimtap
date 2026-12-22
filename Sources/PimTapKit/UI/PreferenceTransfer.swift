import AppKit
import UniformTypeIdentifiers

extension Settings {
    func transferControls() {
        form.title(L.text("preferenceTransfer.transferToAnotherMac"), small: true)
        form.paragraph(L.text("preferenceTransfer.sharedPreferencesIncludeAppAliases"))
        let export = form.button(L.text("preferenceTransfer.shareSettings"), icon: "square.and.arrow.up", width: 164, advance: 0) { [weak self] in self?.exportPreferences() }
        let load = form.button(L.text("preferenceTransfer.import"), icon: "square.and.arrow.down", x: 176, width: 139) { [weak self] in self?.importPreferences() }
        export.isEnabled = !store.readOnly
        load.isEnabled = !store.readOnly
        if lastImport != nil {
            form.y -= 37
            form.button(L.text("backupSettings.undoImport"), icon: "arrow.uturn.backward", x: 327, width: 159) { [weak self] in self?.undoImport() }
            form.paragraph(L.text("preferenceTransfer.undoTheLastImportBefore"))
        }
    }

    func exportPreferences(configuration: Bool = false) {
        guard !store.readOnly, presentedDialog == nil else { return }
        guard let apps = applicationIndex() else { return message(L.text("appBindingEditor.updatingAppsTryAgainShortly")) }
        let plan = SharedPreferences.Export(defaults, applications: apps, includeConfiguration: configuration)
        var selectedFile: SharedPreferences?
        let dialog = exportReview(plan) { selectedFile = $0 }
        presentSettingsDialog(dialog) { [weak self] in
            if let selectedFile { self?.savePreferences(selectedFile, plan: plan) }
        }
    }

    func exportReview(_ plan: SharedPreferences.Export, prepare: @escaping (SharedPreferences) -> Void) -> Dialog {
        let dialog = Dialog(plan.configuration == nil ? L.text("preferenceTransfer.previewSharedPreferences") : L.text("preferenceTransfer.exportSettings"), size: NSSize(width: 604, height: 454), confirm: L.text("preferenceTransfer.chooseFile"))
        _ = dialog.note(plan.configuration == nil ? L.text("preferenceTransfer.chooseAliasesToTransfer") : L.text("preferenceTransfer.reviewSettingsAndAppBindings"), y: 16, height: 28, size: 19, title: true)
        _ = dialog.note(L.text("preferenceTransfer.generalSettingsAreIncludedDeselect"), y: 49, height: 38)
        let rows = SettingsForm()
        let feedback = dialog.note("", y: 363, height: 38)
        var selected = IndexSet(plan.rows.indices)
        var locations = IndexSet(plan.locations.indices)
        var exclusions = IndexSet(plan.exclusions.indices)
        let update = { [weak dialog] in
            let overflow = selected.count > SharedPreferences.maxAliases
            dialog?.ok.isEnabled = !overflow
            feedback.textColor = overflow ? .systemRed : .secondaryLabelColor
            feedback.stringValue = overflow ? L.text("preferenceTransfer.limitOf256AppsSelect") :
                L.text("preferenceTransfer.exportSummary", selected.count, locations.count, exclusions.count, plan.skipped)
        }
        func flag(_ value: Bool) -> String { value ? L.text("preferenceImport.on") : L.text("preferenceImport.off") }
        var summary = [(L.text("preferenceImport.showQuickAccessOnLaunch"), flag(plan.expanded)), (L.text("preferenceImport.useTabForKeyboardNavigation"), flag(plan.keyboardNavigation))]
        if let settings = plan.configuration {
            summary += [(L.text("preferenceImport.defaultSearchMode"), settings.mode.displayName), (L.text("preferenceImport.showOnTheScreenWith"), flag(settings.mouseScreen)),
                        (L.text("preferenceImport.calculateInTheSearchField"), flag(settings.directCalculation)), (L.text("preferenceImport.showThumbnails"), flag(settings.showThumbnails)),
                        (L.text("preferenceImport.learnFromSuccessfulOpens"), flag(settings.learning)), (L.text("preferenceImport.launcherShortcut"), settings.launcher?.display ?? L.text("pimTapDelegate.menuBarOnly"))]
        }
        for (name, value) in summary {
            rows.label(name, width: 240)
            rows.label(value, x: 250, width: 284)
            rows.y += 33
        }
        rows.add(Line(), width: 538, height: 1, advance: 10)
        for (index, entry) in plan.locations.enumerated() {
            let choice = Check(entry.label + "  ·  " + entry.value, value: true) { on in
                if on { locations.insert(index) } else { locations.remove(index) }
                update()
            }
            choice.lineBreakMode = .byTruncatingMiddle
            choice.toolTip = choice.title
            rows.add(choice, width: 536)
        }
        for (index, rule) in plan.exclusions.enumerated() {
            let choice = Check(rule.title + "  ·  " + BackupExclusion.display(rule.value), value: true) { on in
                if on { exclusions.insert(index) } else { exclusions.remove(index) }
                update()
            }
            choice.lineBreakMode = .byTruncatingMiddle
            choice.toolTip = choice.title
            rows.add(choice, width: 536)
        }
        if !plan.locations.isEmpty || !plan.exclusions.isEmpty { rows.add(Line(), width: 538, height: 1, advance: 10) }
        if plan.rows.isEmpty { rows.title(L.text("preferenceTransfer.noAppBindingsToExport"), small: true) }
        for (i, row) in plan.rows.enumerated() {
            let choice = Check(row.app.title, value: true) { on in
                if on { selected.insert(i) } else { selected.remove(i) }
                update()
            }
            choice.lineBreakMode = .byTruncatingMiddle
            choice.toolTip = row.app.title + " · " + row.bundleID + "\n" + row.app.url.path
            let detail = [row.alias?.alias, row.shortcut?.display].compactMap { $0 }.joined(separator: " · ")
            choice.setAccessibilityHelp(row.bundleID + " · " + detail)
            rows.add(choice, width: 240, advance: 0)
            rows.label(detail, x: 250, width: 286)
            rows.y += 36
        }
        installReviewRows(rows, in: dialog)
        update()
        dialog.validate = {
            do {
                prepare(try plan.file(including: selected, locations: locations, exclusions: exclusions))
                return true
            } catch {
                feedback.textColor = .systemRed
                feedback.stringValue = (error as? SharedPreferences.Problem)?.displayName ?? L.text("preferenceTransfer.canTGenerateSharedPreferences")
                return false
            }
        }
        return dialog
    }

    private func savePreferences(_ file: SharedPreferences, plan: SharedPreferences.Export) {
        guard panel.isVisible, !store.readOnly, presentedDialog == nil else { return }
        let picker = NSSavePanel()
        picker.nameFieldStringValue = file.configuration == nil ? L.text("preferenceTransfer.pimtapPreferencesJson") : L.text("preferenceTransfer.pimtapSettingsJson")
        picker.allowedContentTypes = [.json]
        picker.prompt = L.text("diagnosticSettings.export")
        picker.message = file.configuration != nil ? L.text("preferenceTransfer.chooseATrustedLocationFor") : L.text("preferenceTransfer.exportsAppAliasesAndTwo", file.applications.count)
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url, panel.isVisible, helpDialog == nil, !store.readOnly else { return }
            do {
                guard let apps = applicationIndex(), plan == SharedPreferences.Export(defaults, applications: apps, includeConfiguration: file.configuration != nil) else {
                    throw SharedPreferences.Problem.stale
                }
                try file.write(url, excluding: store.directory)
                message(file.configuration != nil ? L.text("preferenceTransfer.settingsExported") : L.text("preferenceTransfer.exportedPreferencesAndAppAliases", file.applications.count))
            } catch { transferError(error) }
        }
    }

    func transferError(_ error: Error) {
        store.diagnostics.record(.settingsTransferFailed, code: (error as NSError).code)
        message((error as? SharedPreferences.Problem)?.displayName ?? L.text("preferenceTransfer.fileOperationFailedCheckFile"), error: true)
    }

    func importPreferences(from directory: URL? = nil) {
        guard !store.readOnly, presentedDialog == nil else { return }
        let picker = NSOpenPanel()
        picker.directoryURL = directory
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.prompt = L.text("preferenceTransfer.reviewChanges")
        picker.message = L.text("preferenceTransfer.choosePimtapSettingsOrLegacy")
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url, panel.isVisible, helpDialog == nil, !store.readOnly else { return }
            do {
                let file = try SharedPreferences.read(url)
                let roots = (file.locations ?? []).filter { entry in
                    entry.kind == .search && !defaults.fileRoots.contains { $0.localPath == entry.url.localPath }
                }
                if roots.isEmpty { review(file, mappings: [:]); return }
                var mappings = [String: DiskObject]()
                let dialog = folderReview(roots) { mappings = $0 }
                presentSettingsDialog(dialog) { [weak self] in self?.review(file, mappings: mappings) }
            } catch { transferError(error) }
        }
    }

    // A backup cannot grant itself access to a directory. Resolve the user's
    // choices first so pins can be previewed relative to the new locations.
    func folderReview(_ roots: [BackupLocation], prepare: @escaping ([String: DiskObject]) -> Void) -> Dialog {
        let dialog = Dialog(L.text("preferenceTransfer.confirmSearchFolders"), size: NSSize(width: 604, height: 454), confirm: L.text("preferenceTransfer.reviewChanges"))
        _ = dialog.note(L.text("preferenceTransfer.chooseMatchingFoldersOnThis"), y: 16, height: 28, size: 19, title: true)
        _ = dialog.note(L.text("preferenceTransfer.selectFoldersToConfirmOr"), y: 49, height: 38)
        let rows = SettingsForm()
        let feedback = dialog.note(L.text("preferenceTransfer.unselectedFoldersWillStayOutside"), y: 363, height: 38)
        var mappings = [String: DiskObject]()
        for entry in roots {
            let choice = Check(entry.value, value: false) { _ in }
            choice.lineBreakMode = .byTruncatingMiddle
            choice.toolTip = entry.value
            choice.change = { [weak self, weak dialog, weak choice] enabled in
                guard let self, let dialog, let choice, preferencePicker == nil else { return }
                mappings[entry.value] = nil
                choice.title = entry.value
                choice.toolTip = entry.value
                guard enabled else { return }
                let picker = NSOpenPanel()
                picker.canChooseFiles = false
                picker.canChooseDirectories = true
                picker.allowsMultipleSelection = false
                picker.resolvesAliases = false
                picker.prompt = L.text("preferenceTransfer.useFolder")
                picker.message = L.text("preferenceTransfer.chooseTheLocalFolderMatching", entry.value)
                if entry.value.hasPrefix("~/") { picker.directoryURL = entry.url }
                preferencePicker = picker
                picker.beginSheetModal(for: dialog) { [weak self, weak dialog, weak choice] response in
                    guard let self, preferencePicker === picker else { return }
                    preferencePicker = nil
                    guard let dialog, helpDialog === dialog, let choice else { return }
                    choice.state = .off
                    guard response == .OK, let url = picker.url else { return }
                    guard let disk = LocationRestore.folder(url) else {
                        feedback.stringValue = L.text("preferenceTransfer.chooseADownloadedLocalFolder")
                        return
                    }
                    mappings[entry.value] = disk
                    choice.title = entry.value + "  →  " + BackupLocation.path(url)
                    choice.toolTip = choice.title
                    choice.state = .on
                    feedback.stringValue = L.text("preferenceTransfer.clickAgainToDeselectReview")
                }
            }
            rows.add(choice, width: 536)
        }
        installReviewRows(rows, in: dialog)
        dialog.validate = { [weak self] in
            guard self?.preferencePicker == nil else { return false }
            prepare(mappings)
            return true
        }
        return dialog
    }

    private func review(_ file: SharedPreferences, mappings: [String: DiskObject]) {
        guard let apps = applicationIndex() else { return message(L.text("appBindingEditor.updatingAppsTryAgainShortly")) }
        let delta = PreferenceImport(file, local: defaults, applications: apps, mappings: mappings)
        presentSettingsDialog(preferenceReview(delta)) { [weak self] in
            guard let self else { return }
            message(L.text("preferenceTransfer.importedItemsUndoBeforeQuitting", lastImport?.count ?? 0))
        }
    }

    func preferenceReview(_ delta: PreferenceImport) -> Dialog {
        let dialog = Dialog(L.text("preferenceTransfer.reviewPreferenceChanges"), size: NSSize(width: 604, height: 454), confirm: L.text("preferenceTransfer.apply"))
        _ = dialog.note(L.text("preferenceTransfer.choosePreferencesForThisMac"), y: 16, height: 28, size: 19, title: true)
        let rules = delta.locations.exclusions
        let hint: String
        if !rules.isEmpty {
            hint = L.text("preferenceTransfer.excludedFoldersAreAddedExtensions")
        } else if !delta.locations.rows.isEmpty {
            hint = L.text("preferenceTransfer.confirmedFoldersAndNewAliases")
        } else { hint = L.text("preferenceTransfer.onlyNewAliasesArePreselected") }
        _ = dialog.note(hint, y: 49, height: 38)
        let rows = SettingsForm()
        var selected = IndexSet()
        let locations = delta.locations.rows
        var picked = IndexSet(locations.indices.filter { locations[$0].isRoot })
        var exclusions = IndexSet()
        var confirmed: LocationRestore.Removals?
        let feedback = dialog.note("", y: 363, height: 38)
        let update = { [weak dialog, weak self] in
            confirmed = nil
            dialog?.ok.title = L.text("preferenceTransfer.apply")
            let count = selected.count + picked.count + exclusions.count
            dialog?.ok.isEnabled = count > 0
            if let self, let impact = delta.locations.impact(of: exclusions, in: self.defaults) {
                feedback.textColor = .systemRed
                feedback.stringValue = impact.warning
            } else {
                feedback.textColor = .secondaryLabelColor
                feedback.stringValue = L.text("preferenceTransfer.importSummary", count, delta.unchanged, delta.skipped.count)
            }
        }
        if delta.changes.isEmpty && locations.isEmpty && rules.isEmpty { rows.title(L.text("preferenceTransfer.noChangesToApply"), small: true) }
        for (index, row) in locations.enumerated() {
            let name = row.disk.kind == .app ? row.disk.title : BackupLocation.path(row.disk.url)
            let choice = Check(row.entry.label + "  ·  " + name, value: picked.contains(index)) { on in
                if on { picked.insert(index) } else { picked.remove(index) }
                update()
            }
            choice.toolTip = row.entry.value + "  →  " + row.disk.url.path
            choice.setAccessibilityHelp(choice.toolTip)
            choice.lineBreakMode = .byTruncatingMiddle
            rows.add(choice, width: 536)
        }
        for (index, rule) in rules.enumerated() {
            let choice = Check(rule.entry.title + "  ·  " + rule.detail, value: false) { on in
                if on { exclusions.insert(index) } else { exclusions.remove(index) }
                update()
            }
            choice.lineBreakMode = .byTruncatingMiddle
            choice.toolTip = rule.directory == nil ? choice.title : rule.entry.value + "  →  " + rule.detail
            choice.setAccessibilityHelp(choice.toolTip)
            rows.add(choice, width: 536)
        }
        if !locations.isEmpty || !rules.isEmpty { rows.add(Line(), width: 538, height: 1, advance: 10) }
        for (index, change) in delta.changes.enumerated() {
            if change.selectedByDefault { selected.insert(index) }
            var title = change.field.title
            if change.isReplacement { title += L.text("preferenceTransfer.replaceAlias") }
            else if !change.selectedByDefault { title += L.text("preferenceTransfer.overwriteLocal") }
            let checkbox = Check(title, value: selected.contains(index)) { enabled in
                if enabled { selected.insert(index) } else { selected.remove(index) }
                update()
            }
            let detail = (change.before ?? L.text("preferenceTransfer.unset")) + "  →  " + (change.after ?? L.text("preferenceTransfer.unset"))
            checkbox.toolTip = title + " · " + detail
            switch change.field {
            case .alias(let app), .shortcut(let app?):
                checkbox.toolTip = title + " · " + detail + "\n" + (app.bundleID ?? "") + " · " + app.url.path
            default: break
            }
            checkbox.setAccessibilityHelp(checkbox.toolTip ?? detail)
            checkbox.lineBreakMode = .byTruncatingMiddle
            rows.add(checkbox, width: 240, advance: 0)
            rows.label(detail, x: 250, width: 286)
            rows.y += 36
        }
        if !delta.skipped.isEmpty {
            rows.add(Line(), width: 540, height: 1, advance: 14)
            rows.title(L.text("preferenceTransfer.skipped"), small: true)
            for reason in delta.skipped {
                rows.label(reason, width: 537, detail: true)
                rows.y += 28
            }
        }
        installReviewRows(rows, in: dialog)
        update()
        dialog.validate = { [weak self, weak dialog] in
            guard let self, !selected.isEmpty || !picked.isEmpty || !exclusions.isEmpty else { return false }
            if let impact = delta.locations.impact(of: exclusions, in: defaults), confirmed != impact {
                confirmed = impact
                feedback.textColor = .systemRed
                feedback.stringValue = impact.warning + L.text("preferenceTransfer.confirmAgainToApply")
                dialog?.ok.title = L.text("preferenceTransfer.confirm")
                return false
            }
            do {
                guard let apps = applicationIndex() else { throw SharedPreferences.Problem.stale }
                lastImport = try delta.apply(selected, locations: picked, exclusions: exclusions, confirming: confirmed,
                                             in: store, applications: apps, keys: keys)
                if lastImport?.locations != nil { didChangeSource?() }
                didChangeShortcuts?()
                return true
            } catch {
                feedback.textColor = .systemRed
                feedback.stringValue = (error as? SharedPreferences.Problem)?.displayName ?? L.text("preferenceTransfer.canTImportPreferences")
                return false
            }
        }
        return dialog
    }

    private func installReviewRows(_ rows: SettingsForm, in dialog: Dialog) {
        let scroll = NSScrollView(frame: NSRect(x: 22, y: 85, width: 560, height: 270))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        rows.place(0, 0, 540, max(270, rows.y + 8))
        scroll.documentView = rows
        dialog.surface.addSubview(scroll)
        dialog.routeReview(rows.subviews.compactMap { $0 as? Check })
    }

    func undoImport() {
        guard let lastImport, presentedDialog == nil else { return }
        do {
            guard let apps = applicationIndex() else { return message(L.text("appBindingEditor.updatingAppsTryAgainShortly")) }
            try lastImport.undo(in: store, applications: apps, keys: keys)
            if lastImport.locations != nil { didChangeSource?() }
            didChangeShortcuts?()
            self.lastImport = nil
            render(keepScroll: true)
            message(L.text("preferenceTransfer.lastImportUndone"))
        } catch SharedPreferences.Problem.stale {
            self.lastImport = nil
            render(keepScroll: true)
            message(L.text("preferenceTransfer.appsOrPreferencesChangedUndo"), error: true)
        } catch { transferError(error) }
    }
}
