import AppKit

extension Settings {
    func backupControls() {
        form.title("本地配置文件")
        form.paragraph("可导出通用偏好、快捷键、应用别名、搜索目录、排除设置和固定项。\n路径和别名以明文保存。文件内容、系统授权、浏览器来源和历史留在本机。")
        func fileAction(_ title: String, icon: String, column: Int, handler: @escaping () -> Void) -> Button {
            let x = CGFloat(column) * 169
            let action = form.button(title, icon: icon, x: x, width: 158, advance: 0, handler: handler)
            action.imagePosition = .imageAbove
            action.soft = true
            action.place(x, form.y, 158, 68)
            return action
        }
        fileAction("导出配置…", icon: "square.and.arrow.up", column: 0) { [weak self] in
            self?.exportPreferences(configuration: true)
        }.isEnabled = !store.readOnly
        fileAction("导入配置…", icon: "square.and.arrow.down", column: 1) { [weak self] in
            self?.importPreferences()
        }.isEnabled = !store.readOnly
        fileAction("撤销上次导入", icon: "arrow.uturn.backward", column: 2) { [weak self] in
            self?.undoImport()
        }.isEnabled = lastImport != nil && !store.readOnly
        form.y += 80
        form.rule()
        let destination = defaults.cloudBackup
        form.title(destination == nil ? "iCloud 云盘自动备份 · 已关闭" : "iCloud 云盘自动备份 · 已开启")
        form.paragraph("配置变更时会自动备份所有可用的应用别名和快捷键。请使用私人文件夹。\n本次开启后保留最近 \(CloudBackup.limit) 份，由 macOS 同步。其他 Mac 需手动恢复。")
        let includeLocations = destination.map { $0.includeLocations == true } ?? includeBackupLocations
        form.toggle("备份搜索目录和固定项", detail: "包含文件及目录的路径。关闭后保留旧备份。", value: includeLocations) { [weak self] on in
            guard let self, !store.readOnly else { return false }
            if defaults.cloudBackup != nil, !store.update({ $0.cloudBackup?.includeLocations = on }) { return false }
            includeBackupLocations = on
            return true
        }
        let includeExclusions = destination.map { $0.includeExclusions == true } ?? includeBackupExclusions
        form.toggle("备份排除目录和排除规则", detail: "包含排除路径、文件后缀和目录名称。", value: includeExclusions) { [weak self] on in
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
            form.button("立即备份", icon: "icloud.and.arrow.up", width: 125, advance: 0) { [weak self] in
                self?.backup.schedule(now: true)
            }.isEnabled = !store.readOnly
            form.button("关闭备份", x: 138, width: 106, advance: 0) { [weak self] in
                guard let self else { return }
                includeBackupLocations = defaults.cloudBackup?.includeLocations == true
                includeBackupExclusions = defaults.cloudBackup?.includeExclusions == true
                guard store.update({ $0.cloudBackup = nil }) else { return }
                render()
                message("已关闭自动备份，云盘中的文件已保留。")
            }.isEnabled = !store.readOnly
        } else {
            form.button("选择文件夹并开启…", icon: "icloud.and.arrow.up", width: 201, advance: 0) { [weak self] in
                self?.chooseBackupFolder()
            }.isEnabled = !store.readOnly
        }
        form.button("从 iCloud 恢复…", icon: "icloud.and.arrow.down", x: destination == nil ? 213 : 257, width: 177) { [weak self] in
            self?.importPreferences(from: self?.defaults.cloudBackup?.directory ?? CloudBackup.driveHint)
        }.isEnabled = !store.readOnly
    }

    func updateBackupStatus() {
        guard let destination = defaults.cloudBackup else { return }
        if let status = backup.status {
            backupStatus.stringValue = status
        } else if let last = destination.history.first {
            let time = last.created.formatted(date: .abbreviated, time: .standard)
            let skipped = last.skipped == 0 ? "" : " · 跳过 \(last.skipped) 项"
            backupStatus.stringValue = "上次写入 \(time)\(skipped) · 同步进度请在访达查看"
        } else { backupStatus.stringValue = "等待首次备份…" }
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
        picker.prompt = "开启自动备份"
        var scope = ["应用别名", "快捷键"]
        if includeBackupLocations { scope.append("搜索目录与固定项路径") }
        if includeBackupExclusions { scope.append("排除目录与排除规则") }
        picker.message = "请在 iCloud 云盘中新建或选择私人文件夹。将自动写入明文配置，包含" + scope.joined(separator: "、") + "。"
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
                message(CloudBackup.Problem.folder.rawValue, error: true)
            }
        }
    }
}
