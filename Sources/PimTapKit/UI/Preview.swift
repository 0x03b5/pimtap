import AppKit
@preconcurrency import QuickLookThumbnailing

final class Preview: NSScrollView {
    var tabIcons: TabIcons?
    private let canvas = Canvas()
    private let art = Canvas()
    let imageView = NSImageView()
    let heading = Style.paragraph(size: 20, weight: .semibold, color: .labelColor)
    let location = Style.paragraph()
    let shortcut = Button(icon: "keyboard", hint: "为此对象设置快捷键", size: 17)
    private let divider = Line()
    private var details: [(NSTextField, NSTextField)] = []
    private var task: Task<Void, Never>?
    private var request: QLThumbnailGenerator.Request?
    private var previous: UUID?
    private var previousObject: Object?
    private var hasThumbnail = false
    private var previewToken = UUID()

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        scrollerStyle = .overlay
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = canvas
        canvas.install(art, heading, shortcut, location, divider)
        art.fill = Style.soft
        art.radius = 11
        art.addSubview(imageView)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityLabel("对象详情")
    }
    required init?(coder: NSCoder) { fatalError() }

    private func cancel() {
        previewToken = UUID()
        task?.cancel()
        task = nil
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        hasThumbnail = false
        imageView.image = nil
    }

    func clear() {
        cancel()
        previous = nil
        previousObject = nil
        heading.stringValue = ""
        location.stringValue = ""
        setDetails([])
        isHidden = true
    }

    func show(_ item: Item, generation: UUID, preferences: Preferences, running: Bool, shortcutAllowed: Bool, browser: DiskObject? = nil) {
        isHidden = false
        let refresh = previous != generation || previousObject != item.object
        if refresh {
            cancel()
            previous = generation
            previousObject = item.object
            contentView.scroll(to: .zero)
            imageView.image = Icons.shared.image(for: item)
            if case .tab(let tab) = item.object {
                tabIcons?.load(tab) { [weak self, token = previewToken] icon in
                    guard let self, token == previewToken else { return }
                    imageView.image = icon
                }
            }
            imageView.contentTintColor = Style.blue
            if preferences.showThumbnails, let disk = item.object.local, disk.kind == .file,
               disk.isSafeToOpen, !disk.isHidden, ["jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "pdf"].contains(disk.url.pathExtension.lowercased()) {
                loadThumbnail(disk, policy: preferences.filePolicy)
            }
        }
        heading.stringValue = item.title
        shortcut.isHidden = !shortcutAllowed
        var rows = [(String, String)]()
        switch item.object {
        case .local(let disk):
            location.stringValue = disk.url.path
            if disk.kind == .app {
                rows.append(("应用状态", running ? "运行中" : "未运行"))
                rows.append(("标识符", disk.bundleID ?? ""))
                if let destination = item.object.destination { rows.append(("Tab", "在 \(destination.name) 中搜索")) }
            } else {
                rows.append(("类型", disk.kind == .folder ? "文件夹" : disk.url.pathExtension.uppercased() + " 文件"))
                if disk.isPlaceholder { rows.append(("iCloud", "仅云端 · 未下载")) }
                if disk.kind == .file { rows.append(("大小", ByteCountFormatter.string(fromByteCount: disk.size, countStyle: .file))) }
                if !disk.isSafeToOpen && !disk.isPlaceholder { rows.append(("打开限制", "请在访达中确认文件安全")) }
            }
            rows.append(("修改日期", disk.modified.formatted(date: .numeric, time: .shortened)))
        case .bookmark(let mark):
            location.stringValue = mark.address.original
            rows = [("来源", mark.browser.rawValue + " · " + mark.profile), ("书签目录", mark.folder), ("实际主机", mark.address.host),
                    ("打开方式", browser?.title ?? "系统默认浏览器")]
            if mark.address.url.scheme?.lowercased() == "http" { rows.append(("连接", "HTTP · 未加密")) }
        case .tab(let tab):
            location.stringValue = tab.address.original
            rows = [("浏览器", tab.browser.rawValue), ("配置", tab.profile), ("窗口", "\(tab.window)"), ("实际主机", tab.address.host)]
        case .address(let address, let app):
            location.stringValue = address.original
            rows = [("实际主机", address.host), ("打开方式", app.title), ("账号", "由浏览器当前设置决定")]
        case .project(let project):
            location.stringValue = project.target.url.path
            rows = [("打开方式", project.group)]
        case .calculation: break
        case .entry(let category):
            let activate = preferences.keyboardNavigation ? "⌃Tab 或 ↩" : "Tab 或 ↩"
            let back = preferences.keyboardNavigation ? "Esc" : "⇧Tab 或 Esc"
            if category == .calculator {
                location.stringValue = "支持四则运算、括号与中文全角符号。"
                rows = [("进入", activate), ("复制结果", "↩ 或 ⌘C"), ("回填", "=  ·  ⌘Z 撤销"), ("处理方式", "本机计算，不保存算式")]
            } else if category == .recentProjects {
                location.stringValue = "在本机编辑器中查找，只在进入后读取。"
                rows = [("搜索范围", "可用的本地项目"), ("筛选", "项目名、路径或编辑器"), ("进入", activate), ("返回", back)]
            } else {
                location.stringValue = "只使用已开启的浏览器来源"
                rows = [("搜索范围", category.rawValue), ("进入", activate), ("返回", back)]
            }
        }
        if let binding = preferences.bindings.first(where: { $0.target.id == item.id }) {
            if let alias = binding.alias { rows.append(("别名", alias)) }
            if let key = binding.shortcut { rows.append(("快捷键", key.display)) }
        }
        if let index = preferences.pins.firstIndex(where: { $0.id == item.id }) { rows.append(("快捷访问", "固定 · 第 \(index + 1) 项")) }
        setDetails(rows)
        needsLayout = true
    }

    private func setDetails(_ rows: [(String, String)]) {
        while details.count > rows.count {
            let pair = details.removeLast()
            pair.0.removeFromSuperview(); pair.1.removeFromSuperview()
        }
        for (index, row) in rows.enumerated() {
            if index >= details.count {
                let name = Style.label(size: 13, color: Style.muted)
                let value = Style.paragraph(size: 13, weight: .medium, color: .labelColor)
                value.alignment = .right
                canvas.install(name, value)
                details.append((name, value))
            }
            details[index].0.stringValue = row.0
            details[index].1.stringValue = row.1
        }
    }

    private func loadThumbnail(_ disk: DiskObject, policy: FilePolicy) {
        let token = previewToken
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled, let self, token == previewToken, let current = policy.verifiedFile(disk), current.isSafeToOpen else { return }
            let request = QLThumbnailGenerator.Request(fileAt: disk.url, size: NSSize(width: 360, height: 162),
                                                       scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
            self.request = request
            guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                  !Task.isCancelled, token == previewToken, policy.verifiedFile(disk)?.modified == current.modified else { return }
            self.request = nil
            hasThumbnail = true
            imageView.image = rep.nsImage
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let width = contentSize.width - 42
        guard width > 80 else { return }
        let imageHeight = max(88, min(139, contentSize.height * 0.35))
        art.place(21, 20, width, imageHeight)
        let inset: CGFloat = hasThumbnail ? 4 : 15
        imageView.place(inset, inset, width - inset * 2, imageHeight - inset * 2)
        func place(_ label: NSTextField, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
            let height = ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10000)).height ?? 20) + 2
            label.place(x, y, width, height)
            return height
        }
        var y = imageHeight + 33
        shortcut.place(21 + width - 30, y - 1, 32, 28)
        y += place(heading, 21, y, width - (shortcut.isHidden ? 0 : 36)) + 4
        y += place(location, 21, y, width) + 12
        divider.place(21, y, width, 1)
        y += 12
        for (key, value) in details {
            key.place(21, y, 75, 20)
            y += max(20, place(value, 97, y, width - 76)) + 10
        }
        canvas.place(0, 0, contentSize.width, max(y + 10, contentSize.height))
    }
}
