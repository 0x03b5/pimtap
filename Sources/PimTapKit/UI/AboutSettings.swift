import AppKit

extension Settings {
    private static let projectURL = URL(string: "https://github.com/0x03b5/pimtap")!

    func about() {
        let icon = NSImageView()
        icon.image = Bundle.main.bundleURL.pathExtension == "app" ? NSApp.applicationIconImage : Style.icon("hare.fill", size: 56)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        form.add(icon, width: 84, height: 84, advance: 14)
        form.add(Style.label(AppLocations.current.name, size: 24, weight: .semibold), x: 96, height: 32, advance: 34)
        let version = AppUpdates.displayVersion(Bundle.main.infoDictionary ?? [:])
        let detail = version.map { L.text("about.version", $0) } ?? L.text("about.developmentBuild")
        form.add(Style.label(detail, color: Style.muted), x: 96, height: 20, advance: 52)
        form.paragraph(L.text("about.description"), size: 14, color: .labelColor)
        form.paragraph(L.text("about.offline"), size: 13)
        form.rule()
        form.title(L.text("about.homepage"))
        let url = Self.projectURL
        let link = form.button(url.absoluteString, icon: "arrow.up.right.square", width: 272) { [weak self] in
            Task { await self?.openHomepage() }
        }
        link.soft = true
        link.setAccessibilityLabel(L.text("about.openHomepage", url.absoluteString))
        link.toolTip = link.accessibilityLabel()
        form.rule()
        form.title(L.text("settings.softwareUpdate"))
        if let reason = updates.unavailable {
            form.paragraph(reason)
        } else {
            updateChannel()
            form.toggle(L.text("settings.checkDailyForUpdates"), detail: L.text("settings.checksGithubReleasesDownloadsAnd"), value: updates.automatic) { [weak self] value in
                self?.updates.setAutomatic(value) ?? false
            }
            checkUpdateButton = form.button(updates.checkTitle, icon: "arrow.down.circle", width: 256) { [weak self] in self?.updates.check() }
        }
        showAboutStatus()
    }

    func refreshUpdateButton() {
        checkUpdateButton?.title = updates.checkTitle
        checkUpdateButton?.toolTip = updates.checkTitle
        checkUpdateButton?.setAccessibilityLabel(updates.checkTitle)
    }

    private func updateChannel() {
        let title = L.text("appUpdates.channel")
        let channels = UpdateChannel.allCases
        let choices = SettingsChoices(channels.map(\.title), layout: .segments, name: title)
        choices.identifier = .init("updates.channel")
        choices.selectedSegment = channels.firstIndex(of: updates.channel) ?? 0
        for (button, channel) in zip(choices.options, channels) {
            button.setAccessibilityHelp(channel.detail)
            button.toolTip = channel.detail
        }
        let hint = Style.paragraph(updates.channel.detail, size: 12, color: Style.muted)
        choices.change = { [weak self] index in
            guard let self else { return false }
            let channel = channels[index]
            guard updates.setChannel(channel) else {
                message(L.text("appUpdates.busy"), error: true)
                return false
            }
            hint.stringValue = channel.detail
            refreshUpdateButton()
            showAboutStatus()
            return true
        }
        form.label(title, width: 220)
        form.add(choices, x: 244, height: 32, advance: 37)
        let height = channels.map { channel in
            let label = Style.paragraph(channel.detail, size: 12, color: Style.muted)
            return ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: form.width, height: 1000)).height ?? 18) + 3
        }.max() ?? 21
        form.add(hint, height: height, advance: height + 7)
    }

    private func showAboutStatus() {
        message(store.readOnly ? L.text("settings.settingsUnreadableOriginalFileProtected") : L.text("about.back"), error: store.readOnly)
    }

    private func openHomepage() async {
        let browser = defaults.webBrowserID.flatMap { id in installedBrowsers().first { $0.bundleID == id } }
        do {
            try await openWebPage(Self.projectURL, browser?.url)
            if page == .about { showAboutStatus() }
        } catch {
            if page == .about { message(L.text("about.openFailed"), error: true) }
        }
    }
}
