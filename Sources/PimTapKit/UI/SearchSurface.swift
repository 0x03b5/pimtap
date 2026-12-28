import AppKit

final class SearchSurface: Canvas {
    private let header = Canvas()
    private var glassPreference: Int?
    private(set) var glass = GlassAppearance.current(nil)
    let input = QueryField()
    private let magnifier = NSImageView()
    let back = Button(L.text("preview.back"), icon: "chevron.left", hint: L.text("searchSurface.goBackTab"))
    let guide = Button(icon: "questionmark.circle", hint: L.text("searchSurface.quickStart"), size: 16)
    let quick = Button(icon: "square.grid.2x2", hint: L.text("searchSurface.quickAccess"), size: 16)
    let chooseProject = Button(icon: "folder.badge.plus", hint: L.text("searchSurface.chooseProjectFolderO"), size: 16)
    let filter = Button(L.text("items.allSources"), icon: "chevron.down", hint: L.text("searchSurface.changeSearchSource"), size: 11)
    let top = Button(icon: "pin", hint: L.text("searchSurface.keepWindowOnTop"), size: 16)
    let settings = Button(icon: "slider.horizontal.3", hint: L.text("searchSurface.searchSettings"), size: 17)
    let clear = Button(icon: "xmark.circle.fill", hint: L.text("navigation.clearSearch"), size: 15)
    private lazy var toolbar = SearchToolbar(filter: filter, pin: top, settings: settings)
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
    private var inQuitApps = false
    private var inWebsite = false
    let count = Style.label(size: 12.5, weight: .medium, color: Style.muted)
    let status = Button()
    let favorite = Button(L.text("pimTapController.pin"), icon: "star", hint: L.text("searchSurface.pinOrUnpinD"), size: 12)
    let detail = Button(L.text("searchSurface.details"), icon: "sidebar.right", size: 14)
    let emptyTitle = Style.label(size: 17, weight: .medium)
    let emptyBody = Style.paragraph(size: 13)
    let emptyButton = Button()
    let webSearch = Button(icon: "globe", size: 15)
    private let webTitle = Style.label(L.text("webSearch.title"), size: 17, weight: .medium)
    let webTarget = Style.paragraph(size: 13)
    let blankPreview = Style.paragraph(size: 14)
    let footer = Canvas()
    let help = Style.label(size: 13, color: Style.muted)
    let toast = Style.label(size: 13, weight: .medium, color: .textBackgroundColor)
    private let messageBackground = Canvas()
    private var actionButtons: [Button] = []
    private var activeActions: [Action] = []
    private let more = Button(L.text("searchSurface.more"), icon: "ellipsis.circle", hint: L.text("searchSurface.moreActions"), size: 18)
    private var actionIndex = 0
    private var optionHeld = false
    private var trackingMenus = Set<ObjectIdentifier>()
    private var targetID: String?
    var onAction: ((Action) -> Void)?
    var showDetails = false {
        didSet {
            guard oldValue != showDetails else { return }
            if showDetails { list.removeNumbers() }
            detail.title = L.text(showDetails ? "searchSurface.backToList" : "searchSurface.details")
            detail.image = Style.icon(showDetails ? "chevron.left" : "sidebar.right", size: 14)
            detail.setAccessibilityLabel(detail.title)
            needsLayout = true
        }
    }
    var slim: Bool { bounds.width < 710 * list.textScale }
    private var toastTask: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        install(header, magnifier, back, input, quick, guide, chooseProject, clear, toolbar, border, indicator, body, footer, messageBackground)
        chooseProject.isHidden = true
        body.install(count, status, favorite, detail, list, emptyTitle, emptyBody, emptyButton, vertical, preview, projectPreview, blankPreview, calculation)
        body.install(webTitle, webTarget, webSearch)
        webSearch.isHidden = true
        webSearch.imagePosition = .imageLeading
        webSearch.soft = true
        webSearch.useTint = true
        footer.install(footerLine, help, more)
        more.imagePosition = .imageAbove
        more.isDockAction = true
        detail.useTint = true
        more.handler = { [weak self] in self?.showMoreActions() }
        messageBackground.addSubview(toast)
        messageBackground.fill = .labelColor
        messageBackground.radius = 15
        messageBackground.isHidden = true
        magnifier.image = Style.icon("magnifyingglass", size: 23, weight: .regular)
        magnifier.contentTintColor = Style.toolLabel
        filter.imagePosition = .imageTrailing
        back.useTint = true
        back.soft = true
        emptyButton.useTint = true
        emptyButton.soft = true
        indicator.fill = Style.blue
        indicator.isHidden = true
        for label in [emptyTitle, emptyBody, blankPreview, webTitle, webTarget, help, toast] { label.alignment = .center }
        count.setAccessibilityLabel(L.text("searchSurface.resultCount"))
        footer.setAccessibilityLabel(L.text("searchSurface.availableActions"))
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateAppearance),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(updateActionFocus), name: NSControl.textDidChangeNotification, object: input)
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            center.addObserver(self, selector: #selector(menuChanged), name: name, object: nil)
        }
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func updateAppearance() {
        let workspace = NSWorkspace.shared
        applyAppearance(solid: workspace.accessibilityDisplayShouldReduceTransparency,
                        contrast: workspace.accessibilityDisplayShouldIncreaseContrast,
                        reduceMotion: workspace.accessibilityDisplayShouldReduceMotion,
                        scale: max(1, NSFont.preferredFont(forTextStyle: .body).pointSize / 13))
    }

    func applyAppearance(solid: Bool, contrast: Bool, reduceMotion: Bool, scale: CGFloat) {
        let appearance = GlassAppearance(glassPreference, solid: solid, contrast: contrast)
        list.textScale = scale
        projectPreview.list.textScale = list.textScale
        needsLayout = true
        glass = appearance
        header.fill = NSColor(name: nil) { _ in NSColor.windowBackgroundColor.withAlphaComponent(appearance.headerAlpha) }
        body.fill = NSColor(name: nil) { _ in NSColor.textBackgroundColor.withAlphaComponent(appearance.contentAlpha) }
        footer.fill = NSColor(name: nil) { _ in NSColor.windowBackgroundColor.withAlphaComponent(appearance.footerAlpha) }
        toolbar.updateAppearance(appearance, contrast: contrast, reduceMotion: reduceMotion)
        for line in [border, vertical, footerLine] { line.fill = contrast ? .labelColor : Style.line }
        list.increaseContrast = contrast
        projectPreview.list.increaseContrast = contrast
        more.plainColor = contrast ? .labelColor : Style.toolLabel
        status.plainColor = more.plainColor
        favorite.plainColor = more.plainColor
        for button in actionButtons { button.plainColor = more.plainColor }
    }

    @objc private func menuChanged(_ note: Notification) {
        guard let menu = note.object as? NSMenu else { return }
        if note.name == NSMenu.didBeginTrackingNotification { trackingMenus.insert(ObjectIdentifier(menu)) }
        else { trackingMenus.remove(ObjectIdentifier(menu)) }
        updateActionFocus()
    }

    func setExpanded(_ expanded: Bool) {
        for item in [body, footer, border] { item.isHidden = !expanded }
        if !expanded { showDetails = false }
    }

    func setEditing(_ editing: Bool) { indicator.isHidden = !editing }

    func configure(_ session: SearchSession, pinned: Bool) {
        if glassPreference != session.store.value.glassTransparency {
            glassPreference = session.store.value.glassTransparency
            updateAppearance()
        }
        targetID = session.results.selectedID
        let scope = session.scope
        if projectSource != scope.projectSource || inQuitApps != scope.inQuitApps {
            inQuitApps = scope.inQuitApps
            projectSource = scope.projectSource
            if let host = scope.projectHost {
                let icon = Icons.shared.image(for: host).copy() as? NSImage
                icon?.size = NSSize(width: 20, height: 20)
                back.image = icon
                back.imageScaling = .scaleProportionallyDown
            } else if inQuitApps { back.image = Style.icon("xmark.octagon.fill") }
            else { back.image = Style.icon(scope.combinesEditors ? "clock.arrow.circlepath" : "chevron.left") }
        }
        if session.calculating { calculation.show(session) } else { calculation.clear() }
        inWebsite = scope.website != nil
        count.isHidden = inProjects || session.calculating || inWebsite
        status.isHidden = inProjects || session.calculating || inQuitApps || inWebsite
        back.isHidden = scope == .root
        back.title = scope.name
        back.setAccessibilityLabel(L.text("searchSurface.goBackFrom", scope.name))
        back.toolTip = (scope.folder?.url.path ?? scope.name) + L.text("searchSurface.backTab")
        magnifier.isHidden = !back.isHidden
        quick.isHidden = scope != .root
        guide.isHidden = !session.isQuick
        chooseProject.isHidden = scope.projectEditor == nil
        quick.currentlySelected = session.isQuick && session.visible
        clear.isHidden = session.text.isEmpty
        top.currentlySelected = pinned
        top.setAccessibilityValue(pinned ? L.text("searchSurface.pinned") : L.text("searchSurface.unpinned"))
        top.image = Style.icon(pinned ? "pin.fill" : "pin", size: 16)
        if let site = scope.website {
            filter.image = Style.icon("globe", size: 13)
            filter.title = L.text("website.manage")
            filter.toolTip = L.text("website.title")
            input.placeholderString = L.text("website.query")
            input.setAccessibilityLabel(L.text("website.input", site.name))
            if session.store.value.keyboardNavigation { back.toolTip = L.text("searchSurface.goBackEsc") }
        } else if session.inTerminal {
            filter.image = Style.icon("terminal", size: 13)
            filter.title = L.text("featureSettings.terminal")
            filter.toolTip = L.text("searchSurface.terminalCommandSettings")
            input.setAccessibilityLabel(L.text("items.terminalCommand"))
        } else if session.calculating {
            filter.image = Style.icon("equal.circle", size: 13)
            filter.title = L.text("searchSurface.calculate")
            filter.toolTip = L.text("searchSurface.searchFieldCalculationSettings")
            input.placeholderString = L.text("searchSurface.enterAnExpressionEG")
            input.setAccessibilityLabel(L.text("searchSurface.localExpression"))
        } else if inQuitApps {
            filter.image = Style.icon("arrow.clockwise", size: 12)
            filter.title = L.text("browserSettings.refresh")
            filter.toolTip = L.text("searchSurface.refreshRunningAppsR")
            input.placeholderString = L.text("searchSurface.searchByAppNamePinyin")
            input.setAccessibilityLabel(L.text("searchSurface.filterAppsToQuit"))
        } else if inProjects {
            back.toolTip = session.store.value.keyboardNavigation ? L.text("searchSurface.goBackEsc") : L.text("searchSurface.goBackTab")
            filter.image = Style.icon("arrow.clockwise", size: 12)
            filter.title = L.text("browserSettings.refresh")
            filter.toolTip = L.text("searchSurface.reloadRecentProjectsR")
            input.placeholderString = scope.combinesEditors ? L.text("searchSurface.searchProjectsPathsOrEditors") : L.text("searchSurface.searchProjectNameOrPath")
            input.setAccessibilityLabel(scope.combinesEditors ? L.text("searchSurface.recentProjectsInAllEditors") : L.text("resultList.recentProjects", scope.name))
        } else if let folder = scope.folder {
            filter.image = Style.icon(scope.isSingleLevel ? "folder" : "magnifyingglass", size: 12)
            filter.title = scope.isSingleLevel ? Depth.current.displayName : Depth.recursive.displayName
            filter.toolTip = L.text("searchSurface.changeSearchDepth")
            input.placeholderString = scope.isSingleLevel ? L.text("searchSurface.filterThisFolder") : L.text("searchSurface.searchThisFolderAndSubfolders")
            input.setAccessibilityLabel(folder.title + " · " + filter.title)
        } else {
            filter.image = Style.icon("chevron.down", size: 11)
            filter.title = scope == .root ? (session.mode == .mixed ? scope.name : session.mode.displayName) : L.text("pimTapDelegate.switch")
            filter.toolTip = L.text("searchSurface.chooseSource")
            input.placeholderString = scope == .root ? L.text("panel.searchAppsFilesOrThe") : L.text("clipController.search", scope.name)
            input.setAccessibilityLabel(input.placeholderString)
        }
        filter.setAccessibilityLabel(filter.toolTip ?? filter.title)
        filter.setAccessibilityValue(filter.title)
        needsLayout = true
    }

    func showActions(_ actions: [Action], selected: Int, option: Bool) {
        if actions != activeActions {
            actionButtons.forEach { $0.removeFromSuperview() }
            activeActions = actions
            actionButtons = actions.map { action in
                let shortcut = action == .chooseEditor ? "  ⇧⌘O" : action == .editFolder ? "  ⌘O" : ""
                let button = Button(action.displayName, icon: action.symbol, hint: action.displayName + shortcut, size: 19)
                button.imagePosition = .imageAbove
                button.isDockAction = true
                button.plainColor = more.plainColor
                button.handler = { [weak self] in self?.onAction?(action) }
                footer.addSubview(button, positioned: .below, relativeTo: more)
                return button
            }
            needsLayout = true
        }
        if actionIndex != selected { needsLayout = true }
        actionIndex = selected
        optionHeld = option
        help.isHidden = !actions.isEmpty
        updateActionFocus()
    }

    @objc func updateActionFocus() {
        let keyWindow = window?.isKeyWindow == true
        if !keyWindow { optionHeld = false }
        let active = keyWindow && trackingMenus.isEmpty && !input.isComposing
        let focused = window?.firstResponder as? NSButton
        let receiver = active ? focused ?? actionButtons[safe: actionIndex] : nil
        if !active { list.selectionStyle = .inactive }
        else if let focused { list.selectionStyle = focused.isDescendant(of: footer) ? .action : .inactive }
        else { list.selectionStyle = actionIndex == 0 ? .row : .action }
        if more.currentlySelected != (receiver === more) {
            more.currentlySelected = receiver === more
            more.keyHint = more.currentlySelected ? "↩" : ""
        }
        for (index, button) in actionButtons.enumerated() {
            let receivesReturn = button === receiver
            if button.currentlySelected != receivesReturn {
                button.currentlySelected = receivesReturn
                button.setAccessibilityLabel((button.toolTip ?? button.title) + (receivesReturn ? L.text("searchSurface.pressReturnToRun") : ""))
                needsLayout = true
            }
            let prominent = receivesReturn && (focused != nil || actionIndex != 0)
            if button.prominent != prominent { button.prominent = prominent }
            let hint = active && optionHeld ? "⌥\(index + 1)" : receivesReturn ? "↩" : ""
            if button.keyHint != hint { button.keyHint = hint }
        }
    }

    private func showMoreActions() {
        let menu = NSMenu()
        for (index, button) in actionButtons.enumerated() where button.isHidden {
            let action = activeActions[index]
            menu.addItem(MenuItem(action.displayName, icon: action.symbol, hint: "⌥\(index + 1)") { [weak self, targetID] in
                guard let self, let targetID, self.targetID == targetID, activeActions.contains(action) else { return }
                onAction?(action)
            })
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.maxY), in: more)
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
        header.place(0, 0, width, h)
        let toolWidth: CGFloat = slim ? 28 : 34
        magnifier.place(19, (h - 30) / 2, 29, 30)
        toolbar.position(right: width - 14, compact: slim)
        var x = toolbar.frame.minX - 6
        func tool(_ button: NSView, _ buttonWidth: CGFloat) {
            if button.isHidden { return }
            x -= buttonWidth
            button.place(x, (h - 34) / 2, buttonWidth, 34)
            x -= 3
        }
        tool(quick, toolWidth); tool(guide, toolWidth); tool(chooseProject, toolWidth); tool(clear, 26)
        let backWidth = min(inProjects ? 211 : 155, back.intrinsicContentSize.width + 18, max(40, x - 140))
        back.place(13, (h - 34) / 2, backWidth, 34)
        let start = back.isHidden ? 57 : backWidth + 24
        let inputHeight = input.intrinsicContentSize.height + 2
        input.place(start, (h - inputHeight) / 2, x - start - 6, inputHeight)
        indicator.place(start, h - 12, x - start - 6, 2)
        border.place(0, h - 1, width, 1)
        let bodyHeight = max(0, bounds.height - h - Style.footerHeight)
        body.place(0, h, width, bodyHeight)
        let math = !calculation.isHidden
        calculation.place(0, 0, width, bodyHeight)
        let listOnly = inProjects || inQuitApps
        let singleColumn = slim || listOnly || math || inWebsite
        let column = singleColumn ? width : floor(width * 0.55)
        let right = singleColumn ? 0 : column
        let available = slim && !inWebsite && !listOnly && !math && (projectPreview.active || !headingEmpty)
        if !available && showDetails { showDetails = false }
        vertical.isHidden = singleColumn
        vertical.place(column, 0, 1, bodyHeight)
        detail.isHidden = !available
        let detailWidth = available ? ceil(detail.intrinsicContentSize.width) + 12 : 0
        detail.place(column - 10 - detailWidth, 2, detailWidth, 28)
        let edge = column - 10 - detailWidth
        let pinWidth: CGFloat = favorite.isHidden ? 0 : 83
        let statusWidth = status.isHidden ? 0 : min(edge - pinWidth - 90, status.intrinsicContentSize.width + 14)
        favorite.place(edge - 83, 3, 83, 26)
        status.place(edge - pinWidth - statusWidth, 3, statusWidth, 26)
        count.place(16, 7, edge - pinWidth - statusWidth - 18, 20)
        list.place(8, inProjects ? 3 : 31, column - 16, bodyHeight - (inProjects ? 7 : 38))
        list.isHidden = showDetails || math || inWebsite
        if math || inWebsite { emptyTitle.isHidden = true; emptyBody.isHidden = true; emptyButton.isHidden = true }
        emptyTitle.place(16, bodyHeight / 2 - 56, column - 32, 26)
        emptyBody.place(25, bodyHeight / 2 - 18, column - 50, 50)
        emptyButton.place(column / 2 - 81, bodyHeight / 2 + 37, 162, 32)
        blankPreview.place(right + 25, bodyHeight / 2 - 28, width - right - 50, 80)
        webTitle.isHidden = webSearch.isHidden || slim
        webTarget.isHidden = webSearch.isHidden
        if !webSearch.isHidden {
            let available = slim ? column - 174 : width - column - 36
            let buttonWidth = min(available, max(190, webSearch.intrinsicContentSize.width + 32))
            if slim {
                let start = (column - buttonWidth - 134) / 2
                webSearch.place(start, bodyHeight / 2 + 37, buttonWidth, 32)
                emptyButton.place(start + buttonWidth + 8, bodyHeight / 2 + 37, 126, 32)
                webTarget.place(18, bodyHeight / 2 + 78, width - 36, 36)
            } else {
                webTitle.place(right + 18, emptyTitle.frame.minY, available, 26)
                webTarget.place(right + 18, emptyBody.frame.minY, available, 50)
                webSearch.place((width + column - buttonWidth) / 2, emptyButton.frame.minY, buttonWidth, 32)
            }
        }
        let previewTop: CGFloat = slim && !inWebsite ? 29 : 0
        preview.place(right + 1, previewTop, width - right - 1, bodyHeight - previewTop)
        projectPreview.place(right + 1, slim ? 29 : 0, width - right - 1, bodyHeight - (slim ? 29 : 0))
        let hideDetails = listOnly || math || (slim && !showDetails)
        projectPreview.isHidden = !projectPreview.active || hideDetails
        preview.isHidden = !inWebsite && (projectPreview.active || hideDetails || headingEmpty)
        if singleColumn { blankPreview.isHidden = true }
        footer.place(0, h + bodyHeight, width, Style.footerHeight)
        footerLine.place(0, 0, width, 1)
        help.place(18, Style.footerHeight / 2 - 10, width - 36, 22)
        layoutActions(width: width)
        let noticeWidth = min(width - 24, toast.intrinsicContentSize.width + 36)
        messageBackground.place((width - noticeWidth) / 2, max(6, bounds.height - 78 - 39), noticeWidth, 31)
        toast.place(12, 6, noticeWidth - 24, 21)
    }

    private func layoutActions(width: CGFloat) {
        let pointSize = (slim ? 11.5 : 13) * list.textScale
        let font = NSFont.systemFont(ofSize: pointSize, weight: .semibold)
        let returnWidth = list.textScale > 1 ? ceil(("↩" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width) + 4 : 0
        func minimumWidth(_ button: Button) -> CGFloat {
            max(76, ceil((button.title as NSString).size(withAttributes: [.font: font]).width) + 12 + returnWidth)
        }
        let available = width - 16
        let capacity = max(2, Int(available / (slim ? 86 : 98)))
        let minimums = actionButtons.map(minimumWidth)
        var slots = minimums
        var count = actionButtons.count
        if count > 1 && (count > capacity || slots.reduce(0, +) > available) {
            // Size the interchangeable slot for every possible keyboard selection.
            count = min(count, capacity)
            repeat {
                count -= 1
                slots = Array(minimums.prefix(count - 1))
                slots.append(minimums.dropFirst(count - 1).max() ?? 0)
                slots.append(minimumWidth(more))
            } while count > 1 && slots.reduce(0, +) > available
        }
        more.isHidden = count == actionButtons.count
        // Keep the keyboard order intact. Reveal an overflow action in the last slot.
        var visible = Array(actionButtons.prefix(count))
        if actionIndex >= count, let chosen = actionButtons[safe: actionIndex] { visible[count - 1] = chosen }
        if !more.isHidden { visible.append(more) }
        for button in actionButtons { button.isHidden = !visible.contains(button) }
        let siteActions = inWebsite || activeActions.first == .openWebsite
        let used = siteActions ? min(available, max(slots.reduce(0, +), CGFloat(slots.count) * 180)) : available
        let extra = (used - slots.reduce(0, +)) / CGFloat(max(1, slots.count))
        var x: CGFloat = 10 + floor((available - used) / 2)
        for (index, button) in visible.enumerated() {
            let font = NSFont.systemFont(ofSize: pointSize, weight: button.currentlySelected ? .semibold : .medium)
            if button.font != font { button.font = font }
            let step = slots[index] + extra
            button.place(x, 8, step - 4, Style.footerHeight - 16)
            x += step
        }
    }

    private var headingEmpty: Bool { preview.heading.stringValue.isEmpty }
}
