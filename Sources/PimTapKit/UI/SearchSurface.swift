import AppKit

final class SearchSurface: Canvas {
    let input = QueryField()
    private let magnifier = NSImageView()
    let back = Button("返回", icon: "chevron.left", hint: "返回上一层  ⇧Tab")
    let guide = Button(icon: "questionmark.circle", hint: "快速上手  ⌘/", size: 16)
    let quick = Button(icon: "square.grid.2x2", hint: "快捷访问  ↓", size: 16)
    let chooseProject = Button(icon: "folder.badge.plus", hint: "选择项目文件夹…  ⌘O", size: 16)
    let filter = Button("全部来源", icon: "chevron.down", hint: "切换搜索来源", size: 11)
    let top = Button(icon: "pin", hint: "置顶窗口", size: 16)
    let settings = Button(icon: "slider.horizontal.3", hint: "搜索设置  ⌘,", size: 17)
    let clear = Button(icon: "xmark.circle.fill", hint: "清除关键词", size: 15)
    private let toolLine = Line()
    private let border = Line()
    private let indicator = Line()
    private let body = Canvas()
    private let vertical = Line()
    private let footerLine = Line()
    let list = ResultList()
    let preview = Preview()
    let projectPreview = ProjectPreview()
    let calculation = CalculationView()
    private var projectSource: ProjectSource?
    private var inProjects: Bool { projectSource != nil }
    let count = Style.label(size: 12.5, weight: .medium, color: Style.muted)
    let status = Button()
    let favorite = Button("固定", icon: "star", hint: "固定或移除  ⌘D", size: 12)
    let detail = Button(icon: "sidebar.right", hint: "查看详情", size: 14)
    let emptyTitle = Style.label(size: 17, weight: .medium)
    let emptyBody = Style.paragraph(size: 13)
    let emptyButton = Button()
    let blankPreview = Style.paragraph(size: 14)
    let footer = Canvas()
    let help = Style.label(size: 13, color: Style.muted)
    let toast = Style.label(size: 13, weight: .medium, color: .white)
    private let messageBackground = Canvas()
    private var actionButtons: [Button] = []
    private var activeActions: [Action] = []
    var onAction: ((Action) -> Void)?
    var showDetails = false { didSet { needsLayout = true } }
    var slim: Bool { bounds.width < 710 }
    private var toastTask: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        fill = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 0.09, green: 0.12, blue: 0.17, alpha: 0.70)
                : NSColor(srgbRed: 0.965, green: 0.978, blue: 1.0, alpha: 0.72)
        }
        install(magnifier, back, input, quick, guide, chooseProject, clear, filter, toolLine, top, settings, border, indicator, body, footer, messageBackground)
        chooseProject.isHidden = true
        body.install(count, status, favorite, detail, list, emptyTitle, emptyBody, emptyButton, vertical, preview, projectPreview, blankPreview, calculation)
        footer.install(footerLine, help)
        messageBackground.addSubview(toast)
        messageBackground.fill = NSColor(srgbRed: 0.06, green: 0.13, blue: 0.23, alpha: 0.95)
        messageBackground.radius = 15
        messageBackground.isHidden = true
        magnifier.image = Style.icon("magnifyingglass", size: 23, weight: .regular)
        magnifier.contentTintColor = Style.muted
        filter.imagePosition = .imageTrailing
        back.useTint = true
        back.soft = true
        status.useTint = true
        favorite.useTint = true
        emptyButton.useTint = true
        emptyButton.soft = true
        indicator.fill = Style.blue
        indicator.isHidden = true
        for label in [emptyTitle, emptyBody, blankPreview, help, toast] { label.alignment = .center }
        count.setAccessibilityLabel("搜索结果数量")
        footer.setAccessibilityLabel("可用动作")
        footer.fill = NSColor.white.withAlphaComponent(0.045)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setExpanded(_ expanded: Bool) {
        for item in [body, footer, border] { item.isHidden = !expanded }
        if !expanded { showDetails = false }
    }

    func setEditing(_ editing: Bool) { indicator.isHidden = !editing }

    func configure(_ session: SearchSession, pinned: Bool) {
        let scope = session.scope
        if projectSource != scope.projectSource {
            projectSource = scope.projectSource
            if let host = scope.projectHost {
                let icon = Icons.shared.image(for: host).copy() as? NSImage
                icon?.size = NSSize(width: 20, height: 20)
                back.image = icon
                back.imageScaling = .scaleProportionallyDown
            } else { back.image = Style.icon(scope.combinesEditors ? "clock.arrow.circlepath" : "chevron.left") }
        }
        if session.calculating { calculation.show(session) } else { calculation.clear() }
        count.isHidden = inProjects || session.calculating
        status.isHidden = inProjects || session.calculating
        back.isHidden = scope == .root
        back.title = scope.name
        back.setAccessibilityLabel("返回上一层  " + scope.name)
        back.toolTip = (scope.folder?.url.path ?? scope.name) + " · 返回上一层  ⇧Tab"
        magnifier.isHidden = !back.isHidden
        quick.isHidden = scope != .root
        guide.isHidden = !session.isQuick
        chooseProject.isHidden = scope.projectEditor == nil
        quick.currentlySelected = session.isQuick && session.visible
        clear.isHidden = session.text.isEmpty
        top.currentlySelected = pinned
        top.image = Style.icon(pinned ? "pin.fill" : "pin", size: 16)
        if session.calculating {
            filter.image = Style.icon("equal.circle", size: 13)
            filter.title = "计算"
            filter.toolTip = "主框直接计算设置"
            input.placeholderString = "输入算式，如 128 × 3.5"
            input.setAccessibilityLabel("本地算式")
        } else if inProjects {
            back.toolTip = session.store.value.keyboardNavigation ? "返回上一层  Esc" : "返回上一层  ⇧Tab"
            filter.image = Style.icon("arrow.clockwise", size: 12)
            filter.title = "刷新"
            filter.toolTip = "重新读取最近项目  ⌘R"
            input.placeholderString = scope.combinesEditors ? "搜项目、路径或编辑器" : "搜索项目名称或路径"
            input.setAccessibilityLabel(scope.combinesEditors ? "所有编辑器的最近项目" : scope.name + " 最近项目")
        } else if let folder = scope.folder {
            filter.image = Style.icon(scope.isSingleLevel ? "folder" : "magnifyingglass", size: 12)
            filter.title = scope.isSingleLevel ? Depth.current.rawValue : Depth.recursive.rawValue
            filter.toolTip = "切换搜索层级  ⌃↩"
            input.placeholderString = scope.isSingleLevel ? "筛选本层" : "搜目录及子目录"
            input.setAccessibilityLabel(folder.title + " · " + filter.title)
        } else {
            filter.image = Style.icon("chevron.down", size: 11)
            filter.title = scope == .root ? (session.mode == .mixed ? scope.name : session.mode.rawValue) : "切换"
            filter.toolTip = "选择来源"
            input.placeholderString = scope == .root ? "搜索应用、文件或网页" : "搜索\(scope.name)"
            input.setAccessibilityLabel(input.placeholderString)
        }
        needsLayout = true
    }

    func showActions(_ actions: [Action], selected: Int, option: Bool) {
        if actions != activeActions {
            actionButtons.forEach { $0.removeFromSuperview() }
            activeActions = actions
            actionButtons = actions.map { action in
                let shortcut = action == .chooseEditor ? "  ⇧⌘O" : action == .editFolder ? "  ⌘O" : ""
                let button = Button(action.rawValue, icon: action.symbol, hint: action.rawValue + shortcut, size: 19)
                button.imagePosition = .imageAbove
                button.handler = { [weak self] in self?.onAction?(action) }
                footer.addSubview(button)
                return button
            }
            needsLayout = true
        }
        for (index, button) in actionButtons.enumerated() {
            button.currentlySelected = selected == index
            button.title = actions[index].rawValue + (option ? "  ⌥\(index + 1)" : "")
            button.font = .systemFont(ofSize: slim ? 11 : 13, weight: index == selected ? .semibold : .regular)
            button.setAccessibilityLabel((button.toolTip ?? actions[index].rawValue) + (index == selected ? "，回车执行" : ""))
        }
        help.isHidden = !actions.isEmpty
    }

    func notice(_ message: String) {
        toastTask?.cancel()
        toast.stringValue = message
        messageBackground.isHidden = message.isEmpty
        needsLayout = true
        guard !message.isEmpty else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(3000))
            guard !Task.isCancelled else { return }
            self?.messageBackground.isHidden = true
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let h = Style.headingHeight
        let toolWidth: CGFloat = slim ? 28 : 34
        let backWidth: CGFloat = back.isHidden ? 47 : min(inProjects ? 211 : 155, back.intrinsicContentSize.width + 18)
        magnifier.place(19, (h - 30) / 2, 29, 30)
        back.place(13, (h - 34) / 2, backWidth, 34)
        var x = width - 11
        func tool(_ button: NSView, _ buttonWidth: CGFloat) {
            if button.isHidden { return }
            x -= buttonWidth
            button.place(x, (h - 34) / 2, buttonWidth, 34)
            x -= 3
        }
        tool(settings, toolWidth); tool(top, toolWidth)
        x -= 6
        toolLine.place(x, h / 2 - 9, 1, 18)
        x -= 7
        tool(filter, filter.title.count < 3 ? 60 : 90)
        tool(quick, toolWidth); tool(guide, toolWidth); tool(chooseProject, toolWidth); tool(clear, 26)
        let start = back.isHidden ? 57 : backWidth + 24
        let inputHeight = input.intrinsicContentSize.height + 2
        input.place(start, (h - inputHeight) / 2, x - start - 6, inputHeight)
        indicator.place(start, h - 12, x - start - 6, 2)
        border.place(0, h - 1, width, 1)
        let bodyHeight = max(0, bounds.height - h - Style.footerHeight)
        body.place(0, h, width, bodyHeight)
        let math = !calculation.isHidden
        calculation.place(0, 0, width, bodyHeight)
        let singleColumn = slim || inProjects || math
        let column = singleColumn ? width : floor(width * 0.55)
        let right = singleColumn ? 0 : column
        let drawer = slim && !inProjects && showDetails
        vertical.isHidden = singleColumn
        vertical.place(column, 0, 1, bodyHeight)
        detail.isHidden = !slim || inProjects || math
        detail.place(column - 37, 2, 30, 28)
        let edge = column - (detail.isHidden ? 10 : 39)
        let pinWidth: CGFloat = favorite.isHidden ? 0 : 83
        let statusWidth = min(edge - pinWidth - 90, status.intrinsicContentSize.width + 14)
        favorite.place(edge - 83, 3, 83, 26)
        status.place(edge - pinWidth - statusWidth, 3, statusWidth, 26)
        count.place(16, 7, edge - pinWidth - statusWidth - 18, 20)
        list.place(8, inProjects ? 3 : 31, column - 16, bodyHeight - (inProjects ? 7 : 38))
        list.isHidden = drawer || math
        if math { emptyTitle.isHidden = true; emptyBody.isHidden = true; emptyButton.isHidden = true }
        emptyTitle.place(16, bodyHeight / 2 - 56, column - 32, 26)
        emptyBody.place(25, bodyHeight / 2 - 18, column - 50, 50)
        emptyButton.place(column / 2 - 81, bodyHeight / 2 + 37, 162, 32)
        blankPreview.place(right + 25, bodyHeight / 2 - 28, width - right - 50, 80)
        preview.place(right + 1, slim ? 29 : 0, width - right - 1, bodyHeight - (slim ? 29 : 0))
        projectPreview.place(right + 1, slim ? 29 : 0, width - right - 1, bodyHeight - (slim ? 29 : 0))
        let hideDetails = inProjects || math || (slim && !drawer)
        projectPreview.isHidden = !projectPreview.active || hideDetails
        preview.isHidden = projectPreview.active || hideDetails || headingEmpty
        if singleColumn { blankPreview.isHidden = true }
        footer.place(0, h + bodyHeight, width, Style.footerHeight)
        footerLine.place(0, 0, width, 1)
        help.place(18, Style.footerHeight / 2 - 10, width - 36, 22)
        let step = (width - 15) / CGFloat(max(1, actionButtons.count))
        for (index, button) in actionButtons.enumerated() {
            button.place(9 + step * CGFloat(index), 7, step - 4, Style.footerHeight - 14)
        }
        let noticeWidth = min(width - 24, toast.intrinsicContentSize.width + 36)
        messageBackground.place((width - noticeWidth) / 2, max(6, bounds.height - 78 - 39), noticeWidth, 31)
        toast.place(12, 6, noticeWidth - 24, 21)
    }

    private var headingEmpty: Bool { preview.heading.stringValue.isEmpty }
}
