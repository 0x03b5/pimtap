import AppKit

extension Settings {
    func backupControls() {
        diagnosticControls()
        form.rule()
        form.title(L.text("backupSettings.localSettingsFile"))
        form.paragraph(L.text("backupSettings.exportGeneralSettingsShortcutsApp"))
        func fileAction(_ title: String, icon: String, column: Int, handler: @escaping () -> Void) -> Button {
            let x = CGFloat(column) * 169
            let action = form.button(title, icon: icon, x: x, width: 158, advance: 0, handler: handler)
            action.imagePosition = .imageAbove
            action.soft = true
            action.place(x, form.y, 158, 68)
            return action
        }
        fileAction(L.text("backupSettings.exportSettings"), icon: "square.and.arrow.up", column: 0) { [weak self] in
            self?.exportPreferences(configuration: true)
        }.isEnabled = !store.readOnly
        fileAction(L.text("backupSettings.importSettings"), icon: "square.and.arrow.down", column: 1) { [weak self] in
            self?.importPreferences()
        }.isEnabled = !store.readOnly
        fileAction(L.text("backupSettings.undoImport"), icon: "arrow.uturn.backward", column: 2) { [weak self] in
            self?.undoImport()
        }.isEnabled = lastImport != nil && !store.readOnly
        form.y += 80
        form.rule()
        let destination = defaults.cloudBackup
        form.title(destination == nil ? L.text("backupSettings.icloudDriveAutoBackupOff") : L.text("backupSettings.icloudDriveAutoBackupOn"))
        form.paragraph(L.text("backupSettings.changesBackUpAllAvailable", CloudBackup.limit))
        let includeLocations = destination.map { $0.includeLocations == true } ?? includeBackupLocations
        form.toggle(L.text("backupSettings.backUpSearchFoldersAnd"), detail: L.text("backupSettings.includesFileAndFolderPaths"), value: includeLocations) { [weak self] on in
            guard let self, !store.readOnly else { return false }
            if defaults.cloudBackup != nil, !store.update({ $0.cloudBackup?.includeLocations = on }) { return false }
            includeBackupLocations = on
            return true
        }
        let includeExclusions = destination.map { $0.includeExclusions == true } ?? includeBackupExclusions
        form.toggle(L.text("backupSettings.backUpExclusions"), detail: L.text("backupSettings.includesExcludedPathsFileExtensions"), value: includeExclusions) { [weak self] on in
            guard let self, !store.readOnly else { return false }
            if defaults.cloudBackup != nil, !store.update({ $0.cloudBackup?.includeExclusions = on }) { return false }
            includeBackupExclusions = on
            return true
        }
        if let destination {
            form.label(destination.directory.path, width: form.width, detail: true)
            form.y += 30
            updateBackupStatus()
            form.add(backupStatus, width: form.width, height: 23, advance: 32)
            form.button(L.text("backupSettings.backUpNow"), icon: "icloud.and.arrow.up", width: 125, advance: 0) { [weak self] in
                self?.backup.schedule(now: true)
            }.isEnabled = !store.readOnly
            form.button(L.text("backupSettings.turnOffBackup"), x: 138, width: 128, advance: 0) { [weak self] in
                guard let self else { return }
                includeBackupLocations = defaults.cloudBackup?.includeLocations == true
                includeBackupExclusions = defaults.cloudBackup?.includeExclusions == true
                guard store.update({ $0.cloudBackup = nil }) else { return }
                render()
                message(L.text("backupSettings.autoBackupOffExistingCloud"))
            }.isEnabled = !store.readOnly
        } else {
            form.button(L.text("backupSettings.chooseFolderEnable"), icon: "icloud.and.arrow.up", width: 201, advance: 0) { [weak self] in
                self?.chooseBackupFolder()
            }.isEnabled = !store.readOnly
        }
        form.button(L.text("backupSettings.restoreFromIcloud"), icon: "icloud.and.arrow.down", x: destination == nil ? 213 : 279, width: 177) { [weak self] in
            self?.importPreferences(from: self?.defaults.cloudBackup?.directory ?? CloudBackup.driveHint)
        }.isEnabled = !store.readOnly
    }

    func updateBackupStatus() {
        guard let destination = defaults.cloudBackup else { return }
        if let status = backup.status {
            backupStatus.stringValue = status
        } else if let last = destination.history.first {
            let time = last.created.formatted(.dateTime.year().month().day().hour().minute().second().locale(L.locale))
            let skipped = last.skipped == 0 ? "" : L.text("backupSettings.skipped", last.skipped)
            backupStatus.stringValue = L.text("backupSettings.lastSavedCheckSyncIn", time, skipped)
        } else { backupStatus.stringValue = L.text("backupSettings.waitingForFirstBackup") }
        backupStatus.toolTip = backupStatus.stringValue
    }

    private func chooseBackupFolder() {
        guard !store.readOnly, presentedDialog == nil else { return }
        let picker = NSOpenPanel()
        picker.directoryURL = CloudBackup.driveHint
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.prompt = L.text("backupSettings.enableBackup")
        var scope = [L.text("appBindingEditor.appAlias"), L.text("backupSettings.shortcuts")]
        if includeBackupLocations { scope.append(L.text("backupSettings.searchFoldersAndPinnedPaths")) }
        if includeBackupExclusions { scope.append(L.text("backupSettings.excludedFoldersAndRules")) }
        picker.message = L.text("backupSettings.createOrSelectAPrivate", scope.formatted(.list(type: .and).locale(L.locale)))
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url, panel.isVisible, helpDialog == nil, !store.readOnly else { return }
            do {
                var folder = try CloudBackup(directory: url, excluding: store.directory)
                folder.includeLocations = includeBackupLocations
                folder.includeExclusions = includeBackupExclusions
                guard store.update({ $0.cloudBackup = folder }) else { return }
                render()
                backup.schedule(now: true)
            } catch {
                message(CloudBackup.Problem.folder.displayName, error: true)
            }
        }
    }
}
