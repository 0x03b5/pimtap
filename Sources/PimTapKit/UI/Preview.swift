import AppKit
@preconcurrency import QuickLookThumbnailing

final class Preview: NSScrollView {
    var tabIcons: TabIcons?
    private let canvas = Canvas()
    let imageView = NSImageView()
    let heading = Style.paragraph(size: 18, weight: .semibold, color: .labelColor)
    let location = Style.paragraph()
    let summary = Style.paragraph(size: 12.5)
    let failure = Style.paragraph(size: 12.5)
    var onInvalidFile: ((String) -> Void)?
    let searchSite = Button()
    private var sitePreview = false
    let shortcut = Button(icon: "keyboard", hint: L.text("preview.setAShortcutForThis"), size: 17)
    private let divider = Line()
    private var details: [(NSTextField, NSTextField)] = []
    private var task: Task<Void, Never>?
    private var request: QLThumbnailGenerator.Request?
    private var previous: UUID?
    private var previousObject: Object?
    private(set) var hasThumbnail = false
    private var previewToken = UUID()

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        scrollerStyle = .overlay
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = canvas
        canvas.install(imageView, heading, shortcut, searchSite, location, summary, failure, divider)
        searchSite.useTint = true
        searchSite.isHidden = true
        summary.alignment = .center
        failure.alignment = .center
        failure.isHidden = true
        summary.isHidden = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityLabel(L.text("preview.itemDetails"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func cancel() {
        previewToken = UUID()
        task?.cancel()
        task = nil
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        hasThumbnail = false
        failure.isHidden = true
        imageView.image = nil
    }

    func clear() {
        cancel()
        searchSite.isHidden = true
        sitePreview = false
        previous = nil
        previousObject = nil
        heading.stringValue = ""
        location.stringValue = ""
        summary.stringValue = ""
        summary.isHidden = true
        setDetails([])
        isHidden = true
    }

    func show(_ item: Item, generation: UUID, preferences: Preferences, running: Bool, shortcutAllowed: Bool, browser: DiskObject? = nil, browsingPath: Bool = false) {
        isHidden = false
        let refresh = previous != generation || previousObject != item.object
        sitePreview = item.kind == .website
        searchSite.isHidden = true
        let document = item.kind == .file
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
                loadThumbnail(disk, policy: browsingPath ? preferences.filePolicy.forPathBrowsing : preferences.filePolicy)
            }
            let alignment: NSTextAlignment = document || sitePreview ? .center : .left
            if heading.alignment != alignment || heading.font?.pointSize != (document ? 16 : 18) {
                heading.font = .systemFont(ofSize: document ? 16 : 18, weight: .semibold)
                heading.alignment = alignment
                location.alignment = alignment
            }
        }
        if refresh { location.font = .systemFont(ofSize: 13); location.textColor = Style.muted }
        summary.isHidden = !document
        heading.stringValue = item.title
        shortcut.isHidden = !shortcutAllowed
        var rows = [(String, String)]()
        switch item.object {
        case .local(let disk):
            if refresh { location.stringValue = (disk.url.path as NSString).abbreviatingWithTildeInPath }
            if disk.kind == .app {
                rows.append((L.text("preview.appStatus"), running ? L.text("preview.running") : L.text("preview.notRunning")))
                rows.append((L.text("preview.identifier"), disk.bundleID ?? ""))
                if let destination = item.object.destination { rows.append(("Tab", L.text("preview.searchIn", destination.name))) }
            } else {
                if document && refresh {
                    let size = disk.size.formatted(.byteCount(style: .file).locale(L.locale))
                    let type = disk.url.pathExtension.isEmpty ? disk.kind.displayName : L.text("preview.file", disk.url.pathExtension.uppercased())
                    summary.stringValue = L.text("preview.fileSummary", modifiedDate(disk), size, type)
                }
                if !document { rows.append((L.text("preview.type"), L.text("preview.folder"))) }
                if disk.isPlaceholder { rows.append(("iCloud", L.text("preview.cloudOnlyNotDownloaded"))) }
                if !disk.isSafeToOpen && !disk.isPlaceholder { rows.append((L.text("preview.opening"), L.text("preview.verifyFileSafetyInFinder"))) }
            }
            if !document { rows.append((L.text("preview.modified"), modifiedDate(disk))) }
        case .website(let site, let address):
            location.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            location.textColor = Style.toolLabel
            location.stringValue = address.original
            if site.hasSearch {
                let key = preferences.keyboardNavigation ? "⌃Tab" : "Tab"
                searchSite.title = L.text("website.enter", key, site.searchAction.displayName)
                searchSite.setAccessibilityLabel(searchSite.title)
                searchSite.isHidden = false
            }
        case .bookmark(let mark):
            location.stringValue = mark.address.original
            rows = [(L.text("preview.source"), mark.browser.rawValue + " · " + mark.profile), (L.text("preview.bookmarkFolder"), mark.folder), (L.text("preview.host"), mark.address.host),
                    (L.text("preview.openWith"), browser?.title ?? L.text("preview.defaultBrowser"))]
            if mark.address.url.scheme?.lowercased() == "http" { rows.append((L.text("preview.connection"), L.text("preview.httpUnencrypted"))) }
        case .tab(let tab):
            location.stringValue = tab.address.original
            rows = [(L.text("preview.browser"), tab.browser.rawValue), (L.text("preview.profile"), tab.profile), (L.text("preview.window"), "\(tab.window)"), (L.text("preview.host"), tab.address.host)]
        case .address(let address, let app):
            location.stringValue = address.original
            rows = [(L.text("preview.host"), address.host), (L.text("preview.openWith"), app.title), (L.text("preview.account"), L.text("preview.usesCurrentBrowserSettings"))]
        case .project(let project):
            location.stringValue = project.target.url.path
            rows = [(L.text("preview.openWith"), project.group)]
        case .command(let command):
            location.stringValue = L.text("preview.prefersANewTabIn")
            rows = [(L.text("preview.terminal"), preferences.terminal.application.displayName), (L.text("preview.commandSource"), command.source.map { L.text("terminalCommands.history", $0.rawValue) } ?? L.text("terminalCommands.currentInput"))]
            if command.source != nil { rows.append((L.text("actions.editCommand"), preferences.keyboardNavigation ? "⌃Tab" : "Tab")) }
        case .calculation, .running: break
        case .plugin(let command):
            location.stringValue = command.displayDetail
            rows = [(L.text("preview.command"), command.keywords[0]), (L.text("preview.back"), "Esc")]
        case .utility(let command):
            location.stringValue = command.detail
            rows = [(L.text("power.command"), item.title)]
        case .entry(let category):
            let activate = preferences.keyboardNavigation ? L.text("preview.tabOr") : L.text("preview.tabOrLabel")
            let back = preferences.keyboardNavigation ? "Esc" : L.text("preview.tabOrEsc")
            if category == .calculator {
                location.stringValue = L.text("preview.supportsArithmeticParenthesesAndFull")
                rows = [(L.text("preview.enter"), activate), (L.text("actions.copyResult"), L.text("preview.orC")), (L.text("preview.reuse"), L.text("preview.zUndo")), (L.text("preview.processing"), L.text("preview.localOnlyExpressionsArenT"))]
            } else if category == .clipboard {
                location.stringValue = item.subtitle
                rows = [(L.text("preview.openPanel"), activate), (L.text("preview.back"), back)]
            } else if category == .recentProjects {
                location.stringValue = L.text("preview.checksLocalEditorsOnlyAfter")
                rows = [(L.text("navigation.searchScope"), L.text("preview.availableLocalProjects")), (L.text("preview.filter"), L.text("preview.projectNamePathOrEditor")), (L.text("preview.enter"), activate), (L.text("preview.back"), back)]
            } else {
                location.stringValue = L.text("preview.usesEnabledBrowserSourcesOnly")
                rows = [(L.text("navigation.searchScope"), category.displayName), (L.text("preview.enter"), activate), (L.text("preview.back"), back)]
            }
        }
        if let binding = preferences.bindings.first(where: { $0.target.id == item.id }) {
            if let alias = binding.alias { rows.append((L.text("aliasEditor.alias"), alias)) }
            if let key = binding.shortcut { rows.append((L.text("backupSettings.shortcuts"), key.display)) }
        }
        if let index = preferences.pins.firstIndex(where: { $0.id == item.id }) { rows.append((L.text("pimTapController.quickAccess"), L.text("preview.pinnedPosition", index + 1))) }
        setDetails(rows)
        needsLayout = true
    }

    func showSearch(_ site: WebsiteShortcut, session: SearchSession) {
        guard previous != session.results.generation else { return }
        clear()
        previous = session.results.generation
        sitePreview = true
        shortcut.isHidden = true
        imageView.image = Icons.shared.website
        imageView.contentTintColor = Style.blue
        heading.alignment = .center
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        let destination = session.results.selected?.object.webAddress ?? site.sample
        heading.stringValue = destination?.host ?? site.name
        location.alignment = .center
        if let address = session.results.selected?.object.webAddress {
            location.attributedStringValue = site.highlightedAddress(address)
            summary.stringValue = L.text("website.privacy")
            summary.isHidden = false
        } else {
            location.stringValue = session.issue.isEmpty ? L.text("website.wait") : session.issue
        }
        contentView.scroll(to: .zero)
        needsLayout = true
    }

    private func modifiedDate(_ disk: DiskObject) -> String {
        disk.modified.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: L.locale))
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
            guard !Task.isCancelled, let self, token == previewToken else { return }
            guard let current = policy.verifiedFile(disk), current.modified == disk.modified else {
                onInvalidFile?(disk.id)
                return
            }
            let request = QLThumbnailGenerator.Request(fileAt: disk.url, size: NSSize(width: 360, height: 162),
                                                       scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
            self.request = request
            let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled, token == previewToken else { return }
            self.request = nil
            guard policy.verifiedFile(disk)?.modified == current.modified else {
                onInvalidFile?(disk.id)
                return
            }
            guard let rep else {
                failure.stringValue = L.text("preview.thumbnailUnavailable")
                failure.isHidden = false
                needsLayout = true
                return
            }
            hasThumbnail = true
            imageView.image = rep.nsImage
            needsLayout = true
        }
    }

    private func layoutWebsite(width: CGFloat) {
        divider.isHidden = true
        let icon: CGFloat = previousObject == nil ? 54 : 96
        let labels = [heading, location, summary].filter { !$0.isHidden }
        let heights = labels.map { ceil($0.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 100000)).height ?? 20) + 2 }
        let total = icon + 16 + heights.reduce(0, +) + CGFloat(labels.count - 1) * 8 + (searchSite.isHidden ? 0 : 40)
        var y: CGFloat = previousObject == nil ? max(16, floor((contentSize.height - total) / 2)) : 18
        imageView.place((contentSize.width - icon) / 2, y, icon, icon)
        y += icon + 16
        for (label, height) in zip(labels, heights) {
            label.place(21, y, width, height)
            y += height + 8
        }
        let buttonWidth = min(width, searchSite.intrinsicContentSize.width + 28)
        searchSite.place((contentSize.width - buttonWidth) / 2, y, buttonWidth, 32)
        canvas.place(0, 0, contentSize.width, max(contentSize.height, total + 36))
    }

    override func layout() {
        super.layout()
        let width = contentSize.width - 42
        guard width > 80 else { return }
        if sitePreview {
            layoutWebsite(width: width)
            return
        }
        let document = !summary.isHidden
        let imageHeight = max(88, min(document ? 147 : 124, contentSize.height * 0.37))
        let inset: CGFloat = hasThumbnail ? 0 : 14
        let top = document && details.isEmpty ? max(16, floor((contentSize.height - imageHeight - 104) / 2)) : 16
        imageView.place(21, top + inset, width, imageHeight - 2 * inset)
        func place(_ label: NSTextField, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
            let height = ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10000)).height ?? 20) + 2
            label.place(x, y, width, height)
            return height
        }
        var y = top + imageHeight + 14
        let side: CGFloat = shortcut.isHidden ? 0 : 36
        let leading = document ? side : 0
        let titleEnd = ceil((width + heading.intrinsicContentSize.width) / 2)
        let shortcutX = document ? min(width - 32, titleEnd + 4) : width - 32
        shortcut.place(21 + shortcutX, y - 3, 32, 28)
        y += place(heading, 21 + leading, y, width - side - leading) + 4
        y += place(location, 21, y, width) + 4
        if document { y += place(summary, 21, y, width) + 4 }
        if !failure.isHidden { y += place(failure, 21, y, width) + 4 }
        divider.isHidden = details.isEmpty
        y += 8
        divider.place(21, y, width, 1)
        y += 12
        let keyWidth = min(width * 0.43, max(75, ceil(details.map { $0.0.intrinsicContentSize.width }.max() ?? 0) + 6))
        for (key, value) in details {
            key.place(21, y, keyWidth, 20)
            key.toolTip = key.stringValue
            y += max(20, place(value, 29 + keyWidth, y, width - keyWidth - 8)) + 10
        }
        canvas.place(0, 0, contentSize.width, max(y + 10, contentSize.height))
    }
}
