import AppKit

@MainActor
final class Settings: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 544, height: 626)
    let panel = KeyPanel(title: "PimTap 设置", size: Settings.defaultSize, floating: true)
    let store: PreferenceStore
    let backup: BackupController
    var includeBackupLocations = true
    var includeBackupExclusions = true
    let backupStatus = Style.label(size: 13, color: .secondaryLabelColor)
    let keys: HotKeys
    let loginItem: LoginItem
    let loginSwitch = PreferenceSwitch()
    private let loginStatus = Style.label(size: 11.5, color: .secondaryLabelColor)
    private var loginSettings: Button?
    private var lastLoginState: LoginItem.State?
    let surface = Canvas()
    let scroll = NSScrollView()
    let form = SettingsForm()
    let tabs = SettingsChoices(SettingsPage.allCases.map(\.rawValue), layout: .tabs, name: "设置页签")
    let note = Style.paragraph(size: 11.5, color: Style.muted)
    let done = SettingsAction("完成")
    var onClose: ((Bool) -> Void)?
    var onRefresh: (() -> Void)?
    var didChangeSource: (() -> Void)?
    var didChangeShortcuts: (() -> Void)?
    var browserSummary: ((Browser) -> String)?
    var needsBookmarkAccess: (Browser) -> Bool = { _ in false }
    var checkTabAccess: ((Browser) -> Void)?
    var openDiskAccess: () -> Bool = {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return false }
        return NSWorkspace.shared.open(url)
    }
    private var refreshAfterDiskAccess = false
    var helpDialog: Dialog?
    var onClearLearning: (() -> Void)?
    var onUndo: (() -> Void)?
    var learningCount: (() -> Int)?
    var resolve: ((SavedTarget) -> Item?)?
    var applicationIndex: () -> [Item]? = { nil }
    var lastImport: PreferenceImport.Receipt?
    weak var preferencePicker: NSSavePanel?
    var page: SettingsPage = .general
    var firstRun = false
    var object: Item?
    var recording = false
    var candidate: Shortcut?
    var hasCandidate = false
    var recorder: Button?
    var saveButton: Button?
    var defaults: Preferences { store.value }
    var target: HotTarget { object.map { .item($0.id) } ?? .launcher }
    var effective: Shortcut? { keys.active(target) }
    var isOpen: Bool { panel.isVisible }
    // AppKit attaches the system sheet asynchronously. Its parent must not
    // switch pages or close during the gap before the picker becomes visible.
    var presentedDialog: NSWindow? {
        if let sheet = panel.attachedSheet { return sheet }
        if let preferencePicker { return preferencePicker }
        return helpDialog
    }

    init(store: PreferenceStore, keys: HotKeys, loginItem: LoginItem = .system) {
        self.loginItem = loginItem
        self.store = store
        backup = BackupController(store: store)
        self.keys = keys
        super.init()
        backup.applicationIndex = { [weak self] in self?.applicationIndex() }
        backup.onStatus = { [weak self] in self?.updateBackupStatus() }
        panel.delegate = self
        loginSwitch.target = self
        loginSwitch.action = #selector(changeLoginItem)
        loginSwitch.setAccessibilityLabel("登录时自动启动 PimTap")
        panel.isMovableByWindowBackground = true
        panel.setAccessibilityLabel(panel.title)
        surface.fill = .textBackgroundColor
        surface.radius = 19
        panel.contentView = surface
        let heading = Style.label("PimTap 设置", size: 17, weight: .semibold)
        let closeButton = SettingsAction(icon: "xmark", hint: "关闭设置", size: 13) { [weak self] in self?.close() }
        let bottomRule = Line()
        surface.install(heading, closeButton, tabs, scroll, bottomRule, note, done)
        heading.place(24, 15, 360, 26)
        closeButton.place(494, 12, 30, 30)
        tabs.change = { [weak self] index in
            guard let self, presentedDialog == nil else { return false }
            tabs.selectedSegment = index
            switchTab()
            return true
        }
        tabs.place(24, 51, form.width, 35)
        scroll.place(24, 88, form.width + 16, 484)
        scroll.autoresizingMask = [.height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = form
        bottomRule.place(24, 572, form.width, 1)
        note.place(24, 591, 392, 20)
        done.place(426, 583, 94, 33)
        for item in [bottomRule, note, done] { item.autoresizingMask = [.minYMargin] }
        done.primary = true
        done.handler = { [weak self] in self?.close() }
        panel.intercept = { [weak self] in self?.key($0) ?? false }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard page == .keys, recording || hasCandidate else { return }
        resetCandidate()
        message("失焦后已停止录制。请重新选择快捷键。")
    }

    func show(_ page: SettingsPage, object: Item? = nil, firstRun: Bool = false) {
        guard presentedDialog == nil else { focus(); return }
        self.page = page
        self.object = object
        self.firstRun = firstRun
        resetCandidate()
        if !panel.isVisible {
            var size = Self.defaultSize
            if let screen = NSScreen.main { size.height = min(size.height, screen.visibleFrame.height - 24) }
            panel.setContentSize(size)
            panel.center()
        }
        render()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(tabs.options[tabs.selectedSegment])
        if firstRun { select(.suggested) }
    }

    func render(keepScroll: Bool = false) {
        let offset = keepScroll ? scroll.contentView.bounds.origin : .zero
        done.title = firstRun ? "稍后设置" : "完成"
        done.currentlySelected = !firstRun
        done.soft = firstRun
        done.setAccessibilityLabel(done.title)
        tabs.selectedSegment = SettingsPage.allCases.firstIndex(of: page) ?? 0
        form.reset()
        recorder = nil
        saveButton = nil
        let status = defaults.cloudBackup == nil ? "仅保存在这台 Mac。按 Esc 返回。" : "已开启 iCloud 云盘备份。按 Esc 返回。"
        message(store.readOnly ? "设置文件无法读取，已保护原文件。" : status, error: store.readOnly)
        switch page {
        case .general: general()
        case .keys: keyboard()
        case .files: files()
        case .browsers: browsers()
        case .privacy: privacy()
        case .backup: backupControls()
        }
        form.place(0, 0, form.width, max(form.y + 8, scroll.contentSize.height))
        scroll.contentView.scroll(to: offset)
        scroll.reflectScrolledClipView(scroll.contentView)
        panel.recalculateKeyViewLoop()
    }

    @objc func switchTab() {
        guard presentedDialog == nil else {
            tabs.selectedSegment = SettingsPage.allCases.firstIndex(of: page) ?? 0
            focus()
            return
        }
        guard let next = SettingsPage.allCases[safe: tabs.selectedSegment] else { return }
        page = next
        object = nil
        resetCandidate()
        render()
    }

    func message(_ text: String, error: Bool = false) {
        note.stringValue = text
        let contentHeight = note.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 392, height: 1000)).height ?? 16
        let height = min(44, ceil(contentHeight) + 2)
        note.place(24, surface.bounds.height - 26 - height / 2, 392, height)
        note.toolTip = text
        note.textColor = error ? .systemRed : Style.muted
    }
    func focus() {
        if let dialog = presentedDialog {
            if dialog.isVisible { dialog.makeKeyAndOrderFront(nil) }
        } else { panel.makeKeyAndOrderFront(nil) }
    }

    func close(trial: Bool = false) {
        let picker = preferencePicker
        preferencePicker = nil
        picker?.cancel(nil)
        helpDialog?.completion = nil
        helpDialog?.end(false)
        helpDialog = nil
        resetCandidate()
        panel.orderOut(nil)
        onClose?(trial)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if presentedDialog != nil { focus() } else { close() }
        return false
    }

    func key(_ event: NSEvent) -> Bool {
        guard presentedDialog == nil else { return false }
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let code = event.keyCode
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if code == 53 && flags.isEmpty {
            if recording { resetCandidate(); message("已取消录制。") } else { close() }
            return true
        }
        if !recording && flags == .command && code == 13 { close(); return true }
        if recording {
            if !event.isARepeat { select(Shortcut(event: event)) }
            return true
        }
        if flags == .command && (panel.firstResponder as? NSTextView) != nil { return false }
        if flags.isEmpty && [36, 76].contains(code) {
            if let button = panel.firstResponder as? NSButton { button.performClick(nil); return true }
            if page == .keys && hasCandidate { saveKey(); return true }
        }
        if flags.isEmpty && [123, 124].contains(code) && !(panel.firstResponder is NSTextView) {
            let group = (panel.firstResponder as? NSView)?.superview as? SettingsChoices
            (group ?? tabs).move(code == 123 ? -1 : 1)
            return true
        }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if refreshAfterDiskAccess {
            refreshAfterDiskAccess = false
            didChangeSource?()
        }
        guard page == .general else { return }
        let state = loginItem.status()
        if let lastLoginState, lastLoginState != state {
            message(state == .off ? "已关闭登录时启动。" : state.statusText)
        }
        syncLoginItem(state)
    }

    private func syncLoginItem(_ state: LoginItem.State) {
        lastLoginState = state
        loginSwitch.state = state.registered ? .on : .off
        loginSwitch.isEnabled = state != .unavailable
        loginStatus.stringValue = state.statusText
        loginStatus.textColor = state == .requiresApproval ? .systemOrange : .secondaryLabelColor
        loginSwitch.setAccessibilityHelp(state.statusText)
        loginSettings?.isEnabled = state != .unavailable
    }

    @objc private func changeLoginItem() {
        let requested = loginSwitch.state == .on
        let result = loginItem.setRegistered(requested)
        syncLoginItem(result)
        if result.registered != requested || result == .unavailable {
            message(requested ? "系统未登记。可在“系统登录项…”中添加 PimTap.app。" : "未能移除。请在“系统登录项…”中检查 PimTap。", error: true)
        } else if result == .requiresApproval {
            message("请在系统设置的“登录项与扩展”中允许 PimTap。")
        } else {
            message(requested ? "已开启登录时启动，启动后只显示菜单栏图标。" : "已关闭登录时启动，当前应用仍在运行。")
        }
    }

    func general() {
        form.title("唤起时", small: true)
        let size = SettingsChoices(["简约", "完整"], layout: .previews, name: "唤起时")
        size.selectedSegment = defaults.expanded ? 1 : 0
        size.change = { [weak self] index in self?.store.update { $0.expanded = index == 1 } ?? false }
        form.add(size, height: 60, advance: 74)

        form.title("默认搜索模式", small: true)
        let modes = SettingsChoices(Mode.allCases.map(\.rawValue), layout: .modes, name: "默认搜索模式")
        let hint = Style.label(size: 11.5, color: Style.muted)
        func explanation(_ mode: Mode) -> String {
            switch mode {
            case .mixed: "同时搜索网页、应用和文档。精确别名优先，其余按打开次数排序。"
            case .apps: "匹配程度相同时，优先显示应用。空框按空格可临时换模式。"
            case .files: "匹配程度相同时，优先显示目录和文件。空框按空格可临时换模式。"
            }
        }
        modes.selectedSegment = Mode.allCases.firstIndex(of: defaults.mode) ?? 0
        hint.stringValue = explanation(defaults.mode)
        modes.change = { [weak self] index in
            let mode = Mode.allCases[index]
            guard self?.store.update({ $0.mode = mode }) == true else { return false }
            hint.stringValue = explanation(mode)
            return true
        }
        form.add(modes, height: 33, advance: 38)
        form.add(hint, height: 18, advance: 25)
        loginSettings = form.button("系统登录项…", icon: "arrow.up.forward.square", x: 320, width: 118, advance: 0) { [weak self] in
            self?.loginItem.showSystemSettings()
        }
        form.switchRow("登录时自动启动", detail: loginStatus, control: loginSwitch, link: loginSettings)
        syncLoginItem(loginItem.status())
        form.toggle("跟随鼠标所在屏幕", detail: "连接多台显示器时，在鼠标所在屏幕唤起。", value: defaults.mouseScreen) { [weak self] value in
            self?.store.update { $0.mouseScreen = value } ?? false
        }
        form.toggle("Tab 用于键盘导航", detail: "开启后用 ⌃Tab 进入范围，Esc 返回。", value: defaults.keyboardNavigation) { [weak self] value in
            self?.store.update { $0.keyboardNavigation = value } ?? false
        }
        form.toggle("主框直接计算", detail: "关闭时输入 calc 或“计算”，再进入计算范围。", value: defaults.directCalculation == true) { [weak self] value in
            self?.store.update { $0.directCalculation = value } ?? false
        }
        form.toggle("最近打开", detail: "最多显示 5 个本地项目，关闭即清空。", value: defaults.recentEnabled) { [weak self] value in
            self?.store.update { $0.recentEnabled = value } ?? false
        }
        form.add(Line(), height: 1, advance: 5)
        form.button("设置唤起键", icon: "keyboard", width: 104, advance: 0) { [weak self] in self?.show(.keys) }
        form.button("添加搜索目录", icon: "folder.badge.plus", x: 116, width: 114, advance: 0) { [weak self] in self?.show(.files) }
        form.button("排序与学习", icon: "slider.horizontal.3", x: 242, width: 106) { [weak self] in self?.show(.privacy) }
    }

    func keyboard() {
        form.title(object != nil ? "对象快捷键" : firstRun ? "选择你的唤起键" : "全局快捷键")
        if let object {
            form.paragraph(object.title + "\n" + (object.object.local?.url.path ?? object.object.webAddress?.original ?? ""))
        } else {
            form.paragraph("选一个常用组合，或录制自己的快捷键。保存时会检查冲突，原有快捷键不受影响。")
        }
        let current = effective?.display ?? (object == nil ? "仅用菜单栏" : "未绑定")
        form.label("当前生效  " + current, width: 292)
        recorder = form.button("录制快捷键", icon: "keyboard", x: 301, width: 195, advance: 44) { [weak self] in
            guard let self else { return }
            recording = true
            hasCandidate = false
            candidate = nil
            updateRecorder()
            panel.makeFirstResponder(nil)
            message("按下包含 ⌃、⌥ 或 ⌘ 的组合键，Esc 取消。")
        }
        let choices = object == nil ? [Shortcut.suggested, .alternate, .space] : []
        for (i, choice) in choices.enumerated() {
            form.button(choice.display, x: CGFloat(i) * 126, width: 118, advance: 0) { [weak self] in self?.select(choice) }
        }
        form.button(object == nil ? "仅用菜单栏" : "移除快捷键", x: object == nil ? 378 : 0, width: 118, advance: 49) { [weak self] in self?.select(nil) }
        form.button("重新录制", icon: "pencil", advance: 0) { [weak self] in self?.recorder?.performClick(nil) }
        saveButton = form.button(firstRun ? "保存并试用" : "保存快捷键", icon: "checkmark.circle", x: 350, width: 146,
                                 emphasis: true) { [weak self] in self?.saveKey() }
        updateRecorder()
        form.rule()
        if object != nil {
            form.button("返回全部快捷键", icon: "chevron.left", width: 156) { [weak self] in self?.show(.keys) }
        } else {
            form.title("别名与对象快捷键", small: true)
            if defaults.bindings.isEmpty {
                form.paragraph("选中搜索结果，用底部动作设置别名，或点预览标题旁的键盘图标，绑定独立快捷键。")
            }
            for binding in defaults.bindings {
                let item = resolve?(binding.target)
                let status = keys.active(.item(binding.target.id)) == nil && binding.shortcut != nil ? " · 未生效" : ""
                let summary = [binding.alias, binding.shortcut?.display].compactMap { $0 }.joined(separator: "  ·  ") + status
                let name = item?.title ?? binding.target.title
                form.label(name, width: 132)
                let alias = form.button(binding.alias ?? "设别名", icon: "tag", x: 136, width: 116, advance: 0) { [weak self] in
                    if let item { self?.editBindingAlias(item) }
                }
                alias.toolTip = "修改别名 · " + name + " · " + (binding.alias ?? "未设置")
                alias.setAccessibilityLabel(alias.toolTip)
                alias.isEnabled = item != nil && !store.readOnly
                let key = form.button((binding.shortcut?.display ?? "改键") + status, icon: "keyboard", x: 257, width: 158, advance: 0) { [weak self] in
                    if let item { self?.show(.keys, object: item) }
                }
                key.isEnabled = item != nil && !store.readOnly
                key.toolTip = "更改快捷键 · " + name + " · " + summary
                key.setAccessibilityLabel(key.toolTip)
                let remove = form.button("移除…", x: 420, width: 76) { [weak self] in self?.confirmRemoval(binding) }
                remove.isEnabled = !store.readOnly
                remove.setAccessibilityLabel("移除绑定 · " + name)
            }
            form.rule()
            form.title("常用操作", small: true)
            let shortcuts = [("↑ ↓", "选择对象"), ("← →", "切换动作"), ("↩", "执行动作"), ("⌘ 数字", "打开可见项"),
                             ("⌥ 数字", "选择动作"), (defaults.keyboardNavigation ? "⌃Tab" : "Tab", "进入范围"),
                             (defaults.keyboardNavigation ? "Esc" : "⇧Tab", "返回上层"), ("⌃↩", "切换搜索深度"),
                             ("⌘D", "固定项目"), ("⌘/", "快速上手"), ("⌘C", "复制路径或网址"), ("⌘↩", "访达定位"),
                             ("⌘O", "打开方式或另选文件夹"), ("⇧⌘O", "更换项目编辑器"), ("⌘R", "刷新"), ("⌘,", "设置")]
            for (index, pair) in shortcuts.enumerated() {
                let x = CGFloat(index % 2) * 249
                form.label(pair.0, x: x, width: 69)
                form.label(pair.1, x: x + 70, width: 177, detail: true)
                if index % 2 == 1 || index == shortcuts.count - 1 { form.y += 26 }
            }
        }
    }
}

extension Settings {
    func updateRecorder() {
        recorder?.title = recording ? "请按下组合键…" : hasCandidate ? (candidate?.display ?? (object == nil ? "仅用菜单栏" : "移除快捷键")) : "录制快捷键"
        recorder?.setAccessibilityLabel(recorder?.title)
        recorder?.soft = true
        recorder?.currentlySelected = hasCandidate || recording
        saveButton?.isEnabled = hasCandidate
    }

    func resetCandidate() {
        candidate = nil
        hasCandidate = false
        recording = false
        updateRecorder()
    }

    func select(_ value: Shortcut?) {
        if let reason = value?.problem {
            message(reason, error: true)
            return
        }
        candidate = value
        recording = false
        hasCandidate = true
        updateRecorder()
        panel.makeFirstResponder(nil)
        message("保存时检查系统占用。冲突时保留原键。")
    }

    func saveKey() {
        guard hasCandidate, !recording else { return }
        if let object, candidate != nil {
            guard let current = resolve?(SavedTarget(object)), current.object == object.object,
                  current.object.local?.refreshed() != nil || current.kind == .bookmark else {
                message("目标已变化或未获授权，请重新选择。", error: true)
                return
            }
            if case .bookmark(let mark) = current.object,
               defaults.bookmarks[mark.browser] != .direct || mark.address.needsConfirmation {
                message("仅能绑定可直搜的 HTTPS 书签。", error: true)
                return
            }
        }
        let candidate = candidate
        let error = keys.replace(target, with: candidate) {
            store.update { prefs in
                if let object { prefs.editBinding(for: object) { $0.shortcut = candidate } }
                else { prefs.configured = true; prefs.shortcut = candidate }
            }
        }
        if let error { message(error, error: true); return }
        didChangeShortcuts?()
        if firstRun { close(trial: true); return }
        resetCandidate()
        render()
        message("已保存，当前设置已生效。")
    }

    func files() {
        form.title("文件与目录")
        form.paragraph("用 Spotlight 搜名称。英文单引号查正文，逗号只看目录。")
        form.toggle("搜索个人目录", detail: "只搜索无需额外授权的位置。", value: defaults.searchHome) { [weak self] value in
            guard let self, store.update({ $0.searchHome = value }) else { return false }
            didChangeSource?()
            return true
        }
        form.toggle("显示缩略图", detail: "仅加载已下载到本机的图片和 PDF。", value: defaults.showThumbnails) { [weak self] value in
            self?.store.update { $0.showThumbnails = value } ?? false
        }
        form.y += 6
        form.paragraph("默认跳过桌面、文稿、下载、图片、音乐、影片及资源库，可单独添加。")
        folderList("搜索目录", path: \.fileRoots)
        folderList("排除目录", path: \.excludedPaths)
        form.rule()
        form.title("排除规则", small: true)
        func field(_ title: String, _ value: String) -> NSTextField {
            form.label(title, width: 115)
            let input = NSTextField(string: value)
            input.placeholderString = "用逗号分隔"
            input.setAccessibilityLabel(title)
            input.bezelStyle = .roundedBezel
            form.add(input, x: 116, width: 378, height: 27, advance: 34)
            return input
        }
        let suffixes = field("文件后缀", defaults.excludedSuffixes)
        let folders = field("目录名称", defaults.excludedFolders)
        form.button("保存排除规则", x: 360, emphasis: true) { [weak self] in
            guard let self else { return }
            if store.update({ $0.excludedFolders = folders.stringValue; $0.excludedSuffixes = suffixes.stringValue }) {
                didChangeSource?()
                message("已更新排除规则。")
            }
        }
        form.rule()
        form.button("重新扫描应用", icon: "arrow.clockwise", x: 245, width: 144, advance: 0) { [weak self] in
            self?.onRefresh?()
            self?.message("已请求重新扫描。")
        }
        folderList("其他应用目录", path: \.appRoots)
    }

    func folderList(_ title: String, path: WritableKeyPath<Preferences, [URL]>) {
        form.label(title, width: 170)
        let add = form.button("添加…", icon: "plus", x: 400, width: 96) { [weak self] in
            guard let self else { return }
            chooseLocation { [weak self] url in
                guard let self, let disk = DiskObject.read(url) else { return }
                guard store.update({ $0.addRoot(disk, to: path) }) else { return }
                didChangeSource?()
                if path == \.appRoots { onRefresh?() }
                render(keepScroll: true)
            }
        }
        add.setAccessibilityLabel("添加" + title)
        for url in defaults[keyPath: path] {
            form.label(url.path, x: 12, width: 380, detail: true)
            form.button("移除", x: 400, width: 96) { [weak self] in
                guard let self else { return }
                if store.update({ $0[keyPath: path].removeAll { $0 == url } }) {
                    didChangeSource?()
                    if path == \.appRoots { onRefresh?() }
                    render(keepScroll: true)
                }
            }
        }
    }

    func chooseLocation(bookmarks browser: Browser? = nil, authorizeRoot: Bool = false, completion: @escaping (URL) -> Void) {
        guard presentedDialog == nil else { focus(); return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = browser != nil && !authorizeRoot
        picker.canChooseDirectories = browser != .safari
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.prompt = authorizeRoot ? "允许读取" : "添加"
        if let browser {
            if let root = BookmarkSource.profileRoot(browser, support: AppLocations.current.support) {
                picker.directoryURL = root
                if authorizeRoot {
                    picker.title = "授权读取 \(browser.rawValue) 书签"
                    picker.message = "保留当前的「\(root.lastPathComponent)」文件夹，直接点「允许读取」。PimTap 将在各个普通配置中读取书签和已启用的标签图标。"
                } else {
                    picker.message = "选择配置目录（例如 Default 或 Profile 1），同时添加其中的 Bookmarks 和 AccountBookmarks。也可以只选单个书签文件或导出的 HTML。"
                }
            } else { picker.message = "选择 Safari Bookmarks.plist 或导出的 HTML 书签。" }
        } else { picker.message = "选择要使用的本地目录" }
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url else { return }
            guard let disk = DiskObject.read(url), disk.kind == .folder ? picker.canChooseDirectories : picker.canChooseFiles, !disk.isPlaceholder,
                  url.resolvingSymlinksInPath().localPath == url.localPath else {
                message("请选择已下载的本地对象，暂不支持网络卷、占位项目或符号链接。", error: true)
                return
            }
            completion(url)
        }
    }

    func privacy() {
        form.title("排序与学习")
        form.paragraph("混合搜索中，打开次数越多越靠前。次数相同时，依次显示已开标签、书签、应用、目录和文件。")
        form.toggle("根据选择调整排序", detail: "只在这台 Mac 上学习。暂停后不再读取或写入。", value: defaults.learning) { [weak self] value in
            self?.store.update { $0.learning = value } ?? false
        }
        form.paragraph("每项累计打开次数，换关键词、模式或范围都沿用同一计数。标签切换次数只留在内存中。精确别名和范围指令始终优先。")
        form.label("本机已记录  \(learningCount?() ?? 0) 项", width: 206)
        form.button("撤销上次学习", x: 219, width: 133, advance: 0) { [weak self] in self?.onUndo?(); self?.render() }
        form.button("清空学习记录", x: 362, width: 134) { [weak self] in self?.onClearLearning?(); self?.render() }
        form.rule()
        transferControls()
        form.rule()
        form.title("此 Mac 上的数据", small: true)
        form.paragraph("可在“备份与恢复”中选择是否将配置、搜索目录、排除设置和固定项备份到 iCloud 云盘。书签来源和最近项留在本机。")
        form.paragraph("默认不请求辅助功能、屏幕录制、自动化或完全磁盘访问。每个浏览器的数据来源都可单独关闭。")
        form.button("查看设置目录", icon: "folder", width: 155) { [weak self] in
            guard let self else { return }
            if !NSWorkspace.shared.selectFile(store.file.path, inFileViewerRootedAtPath: "") { message("暂未生成设置文件。") }
        }
    }
}

extension Settings {
    private func browserPicker() {
        let apps = WebBrowsers.installed()
        let selected = apps.firstIndex { $0.bundleID == defaults.webBrowserID }.map { $0 + 1 } ?? 0
        let picker = Picker(["跟随系统默认浏览器"] + apps.map(\.title), selected: selected) { [weak self] index in
            guard let self else { return }
            let app = apps[safe: index - 1]
            if index != 0 && (app == nil || app?.refreshed() == nil) {
                render(keepScroll: true)
                message("所选浏览器已不可用，请重新选择。", error: true)
                return
            }
            if !store.update({ $0.webBrowserID = app?.bundleID }) { render(keepScroll: true); return }
            render(keepScroll: true)
        }
        picker.setAccessibilityLabel("打开网页时使用")
        picker.item(at: 0)?.image = Style.icon("globe", size: 14)
        for (index, app) in apps.enumerated() {
            let icon = Icons.shared.image(for: app).copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            picker.item(at: index + 1)?.image = icon
            picker.item(at: index + 1)?.toolTip = app.url.path
        }
        form.label("打开网页时使用", width: 126)
        form.add(picker, x: 128, width: 238, height: 28, advance: 33)
        if defaults.webBrowserID != nil && selected == 0 {
            form.paragraph("原先选择的浏览器未安装，当前使用系统默认浏览器。")
        } else {
            form.paragraph("适用于书签和新网址。已开标签仍切回原窗口，⌘O 可临时换浏览器。")
        }
    }

    func browsers() {
        browserPicker()
        form.label("浏览器", width: 110, detail: true)
        form.label("书签", x: 160, width: 118, detail: true)
        form.label("已开标签", x: 336, width: 118, detail: true)
        form.y += 31
        for browser in Browser.allCases {
            let blocked = defaults.discoversBookmarks(browser) && needsBookmarkAccess(browser)
            form.add(Line(), height: 1, advance: 8)
            let icon = NSImageView(image: Icons.shared.browserIcon(browser))
            icon.imageScaling = .scaleProportionallyUpOrDown
            form.add(icon, width: 28, height: 28, advance: 0)
            form.label(browser.rawValue, x: 35, width: 115)
            for (index, path) in [\Preferences.bookmarks, \Preferences.tabs].enumerated() {
                let value = defaults[keyPath: path][browser, default: .off]
                let picker = Picker(Visibility.allCases.map(\.rawValue), selected: Visibility.allCases.firstIndex(of: value) ?? 0) { [weak self] choice in
                    guard let self else { return }
                    if store.update({ $0[keyPath: path][browser] = Visibility.allCases[choice] }) {
                        didChangeSource?()
                        render(keepScroll: true)
                    }
                }
                if browser == .safari && index == 1 { picker.isEnabled = false; picker.toolTip = "无法可靠排除隐私窗口，暂不读取。" }
                picker.setAccessibilityLabel(browser.rawValue + (index == 0 ? " 书签" : " 已开标签"))
                form.add(picker, x: index == 0 ? 156 : 332, width: 163, height: 28, advance: 0)
            }
            form.y += 30
            form.button("选择书签…", icon: "plus", width: 104, advance: 0) { [weak self] in self?.addBookmarks(browser) }
            if browser != .safari {
                let check = form.button("自动化权限", icon: "lock", x: 112, width: 112, advance: 0) { [weak self] in
                    self?.checkTabAccess?(browser)
                }
                check.toolTip = "检查控制浏览器的权限。读取本机书签文件需要单独授权。"
                check.isEnabled = defaults.tabs[browser, default: .off] != .off || defaults.discoversBookmarks(browser)
                check.setAccessibilityLabel("检查" + browser.rawValue + "自动化权限")
            }
            form.y += 32
            if let summary = browserSummary?(browser), !summary.isEmpty {
                form.paragraph(summary)
            }
            if blocked {
                let retry = defaults.browserFolderGrants?[browser] != nil
                form.paragraph(retry ? "系统仍限制书签目录。请检查「完全磁盘访问权限」中的 PimTap，并按提示重启。" :
                               "书签目录访问受限。点「授权书签目录…」，在系统窗口中点「允许读取」。", color: .labelColor)
                form.button("授权书签目录…", icon: "folder.badge.plus", width: 157, advance: 0, emphasis: !retry) { [weak self] in
                    self?.authorizeBookmarkFolder(browser)
                }
                form.button("完全磁盘访问…", icon: "lock.shield", x: 168, width: 152, emphasis: retry) { [weak self] in
                    self?.showDiskAccess()
                }
            }
            for source in defaults.bookmarkSources.filter({ $0.browser == browser }) {
                form.label(source.profile + "  ·  " + source.location.path, x: 12, width: 382, detail: true)
                form.button("移除", x: 406, width: 90) { [weak self] in
                    guard let self else { return }
                    if store.update({ $0.bookmarkSources.removeAll { $0 == source } }) {
                        didChangeSource?()
                        render(keepScroll: true)
                    }
                }
            }
        }
        form.rule()
        form.button("刷新来源", icon: "arrow.clockwise", width: 126, advance: 0) { [weak self] in
            self?.didChangeSource?()
            self?.message("正在刷新已启用的来源。")
        }
        let hasInlineAccess = Browser.allCases.contains { defaults.discoversBookmarks($0) && needsBookmarkAccess($0) }
        if !hasInlineAccess {
            form.button("完全磁盘访问…", icon: "lock.shield", x: 137, width: 152, advance: 0) { [weak self] in
                self?.showDiskAccess()
            }
        }
        form.button("在访达中显示 PimTap", icon: "folder", x: hasInlineAccess ? 137 : 300, width: 192) {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
        form.paragraph("若缺少书签，可先点「选择书签…」指定配置目录。若系统限制文件访问，也可在「完全磁盘访问权限」中添加并开启 PimTap。这会允许访问其他受保护的数据。按系统提示重启后生效。")
        form.paragraph("主框输入 bmk 或 tabs 后按 \(defaults.keyboardNavigation ? "⌃Tab" : "Tab") 进入相应范围。Safari 无法可靠区分隐私标签，暂不读取。登录账号由打开网页的浏览器决定。")
        form.paragraph("手动选择书签文件后，只搜索该浏览器已选的文件。移除全部文件后恢复自动查找。关闭书签会清除该来源的缓存、别名和快捷键。")
    }

    private func showDiskAccess() {
        refreshAfterDiskAccess = openDiskAccess()
        if !refreshAfterDiskAccess { message("请打开系统设置 → 隐私与安全性 → 完全磁盘访问权限。", error: true) }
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
            message("请保留系统窗口打开的浏览器根目录，无需进入 Default 或 Profile 子目录。", error: true)
        } catch {
            didChangeSource?()
            message("无法保存目录授权，已尝试重新读取。若仍受限，请检查完全磁盘访问权限。", error: true)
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
                guard !sources.isEmpty else { message("此目录没有可读取的 Bookmarks 或 AccountBookmarks 文件。", error: true); return }
            } else {
                let profile = url.deletingLastPathComponent().lastPathComponent
                let name = switch url.lastPathComponent {
                case "Bookmarks": profile
                case "AccountBookmarks": profile + " · 账号书签"
                default: url.deletingPathExtension().lastPathComponent
                }
                sources = [BookmarkSource(id: UUID(), location: url, browser: browser, profile: name)]
            }
            let existing = Set(defaults.bookmarkSources.map(\.location))
            let additions = sources.filter { !existing.contains($0.location) }
            guard !additions.isEmpty else { message("这些书签文件已经添加。"); return }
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
