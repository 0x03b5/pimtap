import AppKit
import FinderSupport
import FinderSync

/// Finder owns the switch. Reading it again on return avoids an independent
/// local setting getting out of sync with System Settings or a restored backup.
struct FinderExtension {
    enum State {
        case unavailable, off, on
        var detail: String {
            switch self {
            case .unavailable: L.text("finder.notIncluded")
            case .off: L.text("finder.disabled")
            case .on: L.text("finder.enabled")
            }
        }
    }
    var state: @MainActor () -> State
    var manage: @MainActor () -> Void

    @MainActor static let system = FinderExtension(state: {
        guard let plugins = Bundle.main.builtInPlugInsURL, let host = Bundle.main.bundleIdentifier,
              let plugin = Bundle(url: plugins.appendingPathComponent("PimTapFinder.appex")),
              plugin.bundleIdentifier == host + ".finder", let executable = plugin.executableURL,
              let service = Bundle(url: plugin.bundleURL.appendingPathComponent(FinderLink.servicePath)),
              service.bundleIdentifier == host + ".finder.actions", let worker = service.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path),
              FileManager.default.isExecutableFile(atPath: worker.path) else { return .unavailable }
        return FIFinderSyncController.isExtensionEnabled ? .on : .off
    }, manage: { FIFinderSyncController.showExtensionManagementInterface() })
}

extension Settings {
    func features() {
        form.paragraph(L.text("featureSettings.builtInFeaturesComeWith"))
        let terminal = defaults.terminal
        feature(.calculator, L.text("featureSettings.calculator"), "plus.forwardslash.minus", L.text("featureSettings.calcOfflineReturnCopiesThe"))
        feature(.terminal, L.text("featureSettings.terminal"), "terminal", "\(terminal.trigger.rawValue) pwd  ·  \(terminal.application.displayName)", action: L.text("featureSettings.terminalMenu")) { [weak self] in
            self?.show(.terminal)
        }
        let clipKey = keys.active(.clipboard)?.display ?? L.text(defaults.clips.shortcut == nil ? "featureSettings.unassigned" : "featureSettings.inactive")
        detailRow(.clips, detail: defaults.hasClips ? L.text("featureSettings.sharedShortcut", clipKey) : L.text("preferences.off"))
        feature(.capture, L.text("capture.title"), "camera.viewfinder", L.text("capture.featureDetail"),
                action: L.text("capture.configure")) { [weak self] in
            self?.show(.capture)
        }
        detailRow(.bindings, detail: L.text("featureSettings.bindingDetail"))
        finderFeature()
        if defaults.enabled(.calculator) {
            form.toggle(L.text("preferenceImport.calculateInTheSearchField"), detail: L.text("featureSettings.typeAnExpressionToCalculate"), value: defaults.directCalculation == true) { [weak self] value in
                self?.store.update { $0.directCalculation = value } ?? false
            }
        }
        form.rule()
        form.button(L.text("featureSettings.browsePlugins"), icon: "puzzlepiece.extension", width: 138) { [weak self] in self?.show(.plugins) }
    }

    func clipSettings() {
        let recording = defaults.clips.recording ? L.text("featureSettings.recordingStopsWhenDisabled") : L.text("featureSettings.pausedResumeInHistorySettings")
        feature(.clipboard, L.text("clipLibrary.clipboard"), "doc.on.clipboard", "clip  ·  \(recording)", action: L.text("featureSettings.history")) { [weak self] in
            self?.openClips?(.clipboard)
        }
        feature(.snippets, L.text("clipController.snippets"), "text.quote", L.text("featureSettings.snippetSaveAndFindGrouped"), action: L.text("featureSettings.snippets")) { [weak self] in
            self?.openClips?(.snippets)
        }
        form.rule()
        if defaults.hasClips { keyboard() }
        else { form.paragraph(L.text("featureSettings.enableClips")) }
    }

    private func detailRow(_ page: SettingsPage, detail: String) {
        let y = form.y
        row(page.displayName, page.symbol, detail, height: 63)
        let button = SettingsAction(L.text("featureSettings.configure"), icon: "chevron.right", size: 11) { [weak self] in
            self?.show(page)
        }
        button.imagePosition = .imageTrailing
        button.identifier = .init(page.rawValue)
        button.setAccessibilityLabel(page.displayName)
        button.soft = true
        button.plainColor = .labelColor
        form.addSubview(button)
        button.place(form.width - 106, y + 16, 106, 31)
    }

    private func feature(_ feature: Builtin, _ title: String, _ symbol: String, _ detail: String,
                         action: String? = nil, handler: @escaping () -> Void = {}) {
        let enabled = defaults.enabled(feature)
        let y = form.y
        row(title, symbol, detail, height: 63)
        if let action, enabled {
            let button = SettingsAction(action, handler: handler)
            button.identifier = .init(feature.rawValue)
            button.soft = true
            button.plainColor = .labelColor
            form.addSubview(button)
            button.place(327, y + 16, 105, 31)
        }
        toggle(title, id: "feature." + feature.rawValue, enabled: enabled, y: y + 18) { [weak self] value in
            guard let self, store.update({ $0.setEnabled(value, for: feature) }) else { return false }
            if page == .clips && !defaults.hasClips { resetCandidate() }
            didChangeFeature?(feature)
            render(keepScroll: true)
            if feature == .capture, value, let shortcut = defaults.captureKey, keys.active(.capture) == nil {
                message(L.text("capture.shortcutInactive", shortcut.display), error: true)
            }
            return true
        }
    }

    private func finderFeature() {
        let y = form.y
        finderStatus = row(L.text("finder.title"), "contextualmenu.and.cursorarrow", "", height: 63)
        let button = SettingsAction(L.text("finder.manage"), handler: { [weak self] in self?.finderExtension.manage() })
        button.identifier = .init("finder.manage")
        button.soft = true
        button.plainColor = .labelColor
        button.toolTip = L.text("finder.managementHelp")
        button.setAccessibilityLabel(L.text("finder.managementHelp"))
        form.addSubview(button)
        button.place(form.width - 158, y + 16, 158, 31)
        finderManagement = button
        refreshFinderStatus()
    }

    func refreshFinderStatus() {
        guard let finderStatus, let finderManagement else { return }
        let state = finderExtension.state()
        finderStatus.stringValue = state.detail
        finderStatus.toolTip = state.detail
        finderManagement.isEnabled = state != .unavailable
        finderManagement.setAccessibilityHelp(state.detail)
    }

    @discardableResult
    private func row(_ title: String, _ symbol: String, _ detail: String, height: CGFloat) -> NSTextField {
        let icon = NSImageView()
        icon.image = Style.icon(symbol, size: 21)
        icon.contentTintColor = Style.blue
        let name = Style.label(title, size: 14, weight: .semibold)
        let description = Style.label(detail, size: 12, color: Style.muted)
        description.toolTip = detail
        form.add(Line(), height: 1, advance: 0)
        form.install(icon, name, description)
        icon.place(3, form.y + 15, 32, 32)
        name.place(47, form.y + 10, 270, 22)
        description.place(47, form.y + 32, 270, 20)
        form.y += height
        return description
    }

    func toggle(_ title: String, id: String, enabled: Bool, y: CGFloat, change: @escaping (Bool) -> Bool) {
        let control = PreferenceSwitch()
        control.identifier = .init(id)
        control.setAccessibilityLabel(title)
        control.state = enabled ? .on : .off
        control.changed = change
        form.addSubview(control)
        control.position(right: form.width, y: y)
    }
}
