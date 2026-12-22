import AppKit
import UniformTypeIdentifiers

extension Settings {
    func transferControls() {
        form.title("带到另一台 Mac", small: true)
        form.paragraph("共享偏好仅导出应用别名、展开快捷访问和 Tab 导航。要携带更多配置和快捷键，请打开“备份与恢复”。")
        let export = form.button("导出共享偏好…", icon: "square.and.arrow.up", width: 164, advance: 0) { [weak self] in self?.exportPreferences() }
        let load = form.button("导入偏好…", icon: "square.and.arrow.down", x: 176, width: 139) { [weak self] in self?.importPreferences() }
        export.isEnabled = !store.readOnly
        load.isEnabled = !store.readOnly
        if lastImport != nil {
            form.y -= 37
            form.button("撤销上次导入", icon: "arrow.uturn.backward", x: 327, width: 159) { [weak self] in self?.undoImport() }
            form.paragraph("退出 PimTap 前可以撤销最近一次导入。若涉及的设置已改动，撤销会停止。")
        }
    }

    func exportPreferences(configuration: Bool = false) {
        guard !store.readOnly, presentedDialog == nil else { return }
        guard let apps = applicationIndex() else { return message("正在更新应用列表，请稍后再试。") }
        let plan = SharedPreferences.Export(defaults, applications: apps, includeConfiguration: configuration)
        var selectedFile: SharedPreferences?
        let dialog = exportReview(plan) { selectedFile = $0 }
        presentSettingsDialog(dialog) { [weak self] in
            if let selectedFile { self?.savePreferences(selectedFile, plan: plan) }
        }
    }

    func exportReview(_ plan: SharedPreferences.Export, prepare: @escaping (SharedPreferences) -> Void) -> Dialog {
        let dialog = Dialog(plan.configuration == nil ? "预览共享偏好" : "导出配置", size: NSSize(width: 604, height: 454), confirm: "选择位置…")
        _ = dialog.note(plan.configuration == nil ? "选择要带走的别名" : "预览配置与应用绑定", y: 16, height: 28, size: 19, title: true)
        _ = dialog.note("通用设置随文件导出。可取消勾选应用、目录、排除规则和固定项。文件以明文保存。", y: 49, height: 38)
        let rows = SettingsForm()
        let feedback = dialog.note("", y: 363, height: 38)
        var selected = IndexSet(plan.rows.indices)
        var locations = IndexSet(plan.locations.indices)
        var exclusions = IndexSet(plan.exclusions.indices)
        let update = { [weak dialog] in
            let overflow = selected.count > SharedPreferences.maxAliases
            dialog?.ok.isEnabled = !overflow
            feedback.textColor = overflow ? .systemRed : .secondaryLabelColor
            feedback.stringValue = overflow ? "最多可导出 256 个应用，请减少选择。" :
                "已选 \(selected.count) 个应用绑定、\(locations.count) 个目录或固定项、\(exclusions.count) 项排除设置    ·    跳过 \(plan.skipped) 项"
        }
        func flag(_ value: Bool) -> String { value ? "开" : "关" }
        var summary = [("唤起时展开快捷访问", flag(plan.expanded)), ("Tab 用于键盘导航", flag(plan.keyboardNavigation))]
        if let settings = plan.configuration {
            summary += [("默认搜索模式", settings.mode.rawValue), ("在鼠标所在屏幕显示", flag(settings.mouseScreen)),
                        ("主框直接计算", flag(settings.directCalculation)), ("显示缩略图", flag(settings.showThumbnails)),
                        ("学习成功打开的选择", flag(settings.learning)), ("唤起键", settings.launcher?.display ?? "仅用菜单栏")]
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
        if plan.rows.isEmpty { rows.title("没有可导出的应用绑定", small: true) }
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
                feedback.stringValue = (error as? SharedPreferences.Problem)?.rawValue ?? "未能生成共享偏好。"
                return false
            }
        }
        return dialog
    }

    private func savePreferences(_ file: SharedPreferences, plan: SharedPreferences.Export) {
        guard panel.isVisible, !store.readOnly, presentedDialog == nil else { return }
        let picker = NSSavePanel()
        picker.nameFieldStringValue = file.configuration == nil ? "PimTap-偏好.json" : "PimTap-配置.json"
        picker.allowedContentTypes = [.json]
        picker.prompt = "导出"
        picker.message = file.configuration != nil ? "请选择可信位置保存明文配置。" : "将导出 \(file.applications.count) 个应用别名及两项通用偏好。请妥善保管该明文文件。"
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
                message(file.configuration != nil ? "已导出配置。" : "已导出偏好和 \(file.applications.count) 个应用别名。")
            } catch { transferError(error) }
        }
    }

    func transferError(_ error: Error) {
        message((error as? SharedPreferences.Problem)?.rawValue ?? "文件操作失败，请检查文件与目录权限。", error: true)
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
        picker.prompt = "预览差异"
        picker.message = "选择 PimTap 配置或旧版共享偏好。如文件仅在云端，请先在访达下载。"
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
        let dialog = Dialog("确认搜索目录", size: NSSize(width: 604, height: 454), confirm: "预览差异")
        _ = dialog.note("选择这台 Mac 上的对应目录", y: 16, height: 28, size: 19, title: true)
        _ = dialog.note("勾选后在系统面板确认原目录或指定新位置。可跳过不需要的目录。\n排除目录和固定项会跟随新位置调整，下一步确认后才会写入。", y: 49, height: 38)
        let rows = SettingsForm()
        let feedback = dialog.note("未选择的目录不会加入搜索范围。", y: 363, height: 38)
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
                picker.prompt = "使用此目录"
                picker.message = "请选择与 \(entry.value) 对应的本地文件夹。"
                if entry.value.hasPrefix("~/") { picker.directoryURL = entry.url }
                preferencePicker = picker
                picker.beginSheetModal(for: dialog) { [weak self, weak dialog, weak choice] response in
                    guard let self, preferencePicker === picker else { return }
                    preferencePicker = nil
                    guard let dialog, helpDialog === dialog, let choice else { return }
                    choice.state = .off
                    guard response == .OK, let url = picker.url else { return }
                    guard let disk = LocationRestore.folder(url) else {
                        feedback.stringValue = "请选择已下载的本地文件夹，不支持符号链接、软件包或网络卷。"
                        return
                    }
                    mappings[entry.value] = disk
                    choice.title = entry.value + "  →  " + BackupLocation.path(url)
                    choice.toolTip = choice.title
                    choice.state = .on
                    feedback.stringValue = "再次点击可取消选择。下一步可核对目录、排除设置和固定项。"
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
        guard let apps = applicationIndex() else { return message("正在更新应用列表，请稍后再试。") }
        let delta = PreferenceImport(file, local: defaults, applications: apps, mappings: mappings)
        presentSettingsDialog(preferenceReview(delta)) { [weak self] in
            guard let self else { return }
            message("已导入 \(lastImport?.count ?? 0) 项，退出前可撤销。")
        }
    }

    func preferenceReview(_ delta: PreferenceImport) -> Dialog {
        let dialog = Dialog("预览偏好差异", size: NSSize(width: 604, height: 454), confirm: "应用所选")
        _ = dialog.note("选择带到本机的偏好", y: 16, height: 28, size: 19, title: true)
        let rules = delta.locations.exclusions
        let hint: String
        if !rules.isEmpty {
            hint = "排除目录会追加。勾选后缀或目录名称会替换本机对应规则。\n请逐项核对，所选固定项按备份顺序排在前面。"
        } else if !delta.locations.rows.isEmpty {
            hint = "预选已确认的目录和新增别名。请核对本机文件再勾选固定项。所选固定项按备份顺序排在前面，保留其他本机固定项，最多 20 项。"
        } else { hint = "仅预选新增别名。请核对要覆盖的设置与快捷键。登录项和浏览器来源保持原样。" }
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
            dialog?.ok.title = "应用所选"
            let count = selected.count + picked.count + exclusions.count
            dialog?.ok.isEnabled = count > 0
            if let self, let impact = delta.locations.impact(of: exclusions, in: self.defaults) {
                feedback.textColor = .systemRed
                feedback.stringValue = impact.warning
            } else {
                feedback.textColor = .secondaryLabelColor
                feedback.stringValue = "已选 \(count) 项    ·    \(delta.unchanged) 项相同    ·    \(delta.skipped.count) 项跳过"
            }
        }
        if delta.changes.isEmpty && locations.isEmpty && rules.isEmpty { rows.title("没有可应用的差异", small: true) }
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
            if change.isReplacement { title += "  ·  替换别名" }
            else if !change.selectedByDefault { title += "  ·  覆盖本机" }
            let checkbox = Check(title, value: selected.contains(index)) { enabled in
                if enabled { selected.insert(index) } else { selected.remove(index) }
                update()
            }
            let detail = (change.before ?? "未设置") + "  →  " + (change.after ?? "未设置")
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
            rows.title("已跳过", small: true)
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
                feedback.stringValue = impact.warning + "再次确认才会应用。"
                dialog?.ok.title = "确认并应用"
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
                feedback.stringValue = (error as? SharedPreferences.Problem)?.rawValue ?? "未能导入偏好。"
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
            guard let apps = applicationIndex() else { return message("正在更新应用列表，请稍后再试。") }
            try lastImport.undo(in: store, applications: apps, keys: keys)
            if lastImport.locations != nil { didChangeSource?() }
            didChangeShortcuts?()
            self.lastImport = nil
            render(keepScroll: true)
            message("已撤销上次导入。")
        } catch SharedPreferences.Problem.stale {
            self.lastImport = nil
            render(keepScroll: true)
            message("应用或偏好已发生变化，撤销已失效。本机最新设置已保留。", error: true)
        } catch { transferError(error) }
    }
}
