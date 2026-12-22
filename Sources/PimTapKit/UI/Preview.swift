import AppKit
@preconcurrency import QuickLookThumbnailing

final class Preview: NSScrollView {
    var tabIcons: TabIcons?
    private let canvas = Canvas()
    private let art = Canvas()
    let imageView = NSImageView()
    let heading = Style.paragraph(size: 20, weight: .semibold, color: .labelColor)
    let location = Style.paragraph()
    let shortcut = Button(icon: "keyboard", hint: L.text("preview.setAShortcutForThis"), size: 17)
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
                rows.append((L.text("preview.appStatus"), running ? L.text("preview.running") : L.text("preview.notRunning")))
                rows.append((L.text("preview.identifier"), disk.bundleID ?? ""))
                if let destination = item.object.destination { rows.append(("Tab", L.text("preview.searchIn", destination.name))) }
            } else {
                rows.append((L.text("preview.type"), disk.kind == .folder ? L.text("preview.folder") : L.text("preview.file", disk.url.pathExtension.uppercased())))
                if disk.isPlaceholder { rows.append(("iCloud", L.text("preview.cloudOnlyNotDownloaded"))) }
                if disk.kind == .file { rows.append((L.text("preview.size"), disk.size.formatted(.byteCount(style: .file).locale(L.locale)))) }
                if !disk.isSafeToOpen && !disk.isPlaceholder { rows.append((L.text("preview.opening"), L.text("preview.verifyFileSafetyInFinder"))) }
            }
            rows.append((L.text("preview.modified"), disk.modified.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: L.locale))))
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
            rows = [(L.text("preview.command"), command.keywords[0]), (L.text("preview.openPanel"), "↩"), (L.text("preview.back"), "Esc")]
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
        let keyWidth = min(width * 0.43, max(75, ceil(details.map { $0.0.intrinsicContentSize.width }.max() ?? 0)))
        for (key, value) in details {
            key.place(21, y, keyWidth, 20)
            key.toolTip = key.stringValue
            y += max(20, place(value, 29 + keyWidth, y, width - keyWidth - 8)) + 10
        }
        canvas.place(0, 0, contentSize.width, max(y + 10, contentSize.height))
    }
}
