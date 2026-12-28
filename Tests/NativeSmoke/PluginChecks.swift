#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    // Only run binaries from an explicitly supplied integration-test market.
    func exercisePluginRoutes(_ launcher: PimTapController) async throws {
        guard let path = ProcessInfo.processInfo.environment["PIMTAP_TEST_MARKET"] else { return }
        let store = launcher.store
        let previous = store.plugins
        defer { launcher.dismiss(restore: false); store.plugins = previous }
        let market = try testMarket(store, path)
        store.plugins = market
        try await exerciseInstallConfirmation(market, in: store)
        for release in market.catalog?.releases ?? [] {
            let command = release.command
            try await market.download(release)
            try check(market.active.isEmpty, "download does not activate the plugin")
            try market.setEnabled(true, for: release)
            launcher.show()
            launcher.navigate { launcher.session.type(command.keywords[0]) }
            try check(launcher.selected?.object == .plugin(command), "installed command appears in search")
            launcher.runDefault()
            guard let child = launcher.pluginProcess else { throw SmokeFailure("plugin process not started") }
            try await Task.sleep(for: .milliseconds(800))
            try check(child.running && launcher.suspended && !launcher.panel.isVisible, "plugin process owns the session")
            launcher.openPlugin(command)
            try check(launcher.pluginProcess === child, "no duplicate process")
            let exit = child.onExit
            var cleanExit = false
            child.onExit = { success in cleanExit = success; exit?(success) }
            child.disconnect()
            try await eventually("plugin EOF restores original query") {
                launcher.pluginProcess == nil && !launcher.suspended && launcher.selected?.object == .plugin(command)
            }
            try check(cleanExit, "closing plugin releases process cleanly")
            launcher.dismiss(restore: false)
            try market.setEnabled(false, for: release)
            try market.remove(release)
        }
        let ids = Set((market.catalog?.releases ?? []).map { $0.command.id })
        try check(ids.isSuperset(of: ["org.pimtap.chat", "org.pimtap.json", "org.pimtap.currency"]), "all packaged plugins exercised")
    }

    private func exerciseInstallConfirmation(_ original: PluginRegistry, in store: PreferenceStore) async throws {
        guard let entry = original.catalog?.releases.first(where: { $0.command.id == "org.pimtap.chat" }),
              let folder = original.source.directory else { throw SmokeFailure("missing test plugin") }
        let files = store.directory.appendingPathComponent("TestMarket", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let market = PluginRegistry(store: store, source: MarketSource(key: original.source.key, directory: files,
                                                                      snapshot: original.source.snapshot))
        store.plugins = market
        let settings = Settings(store: store, keys: HotKeys())
        defer { settings.close(); store.plugins = original }
        settings.panel.appearance = NSAppearance(named: .aqua)
        settings.show(.plugins)
        let install = L.text("pluginSettings.install")
        func confirm(_ label: String) throws -> Dialog {
            let button = settings.form.subviews.compactMap { $0 as? Button }.first {
                $0.accessibilityLabel() == label + " " + entry.command.displayTitle
            }
            button?.performClick(nil)
            guard let dialog = settings.helpDialog else { throw SmokeFailure("missing plugin confirmation") }
            return dialog
        }
        let review = try confirm(install)
        try check(review.firstResponder === review.cancel && review.cancel.currentlySelected &&
                  review.cancel.focusRingType == .none && review.ok.focusRingType == .none,
                  "plugin dialog defaults to Cancel with a single highlight")
        let fields = (review.surface.subviews + settings.form.subviews).compactMap { $0 as? NSTextField }
        try check(!fields.contains { $0.stringValue.contains("v" + String(entry.command.version)) }, "no plugin version labels")
        review.appearance = NSAppearance(named: .aqua)
        try capture(review.surface, "plugin-confirm-" + L.language)
        review.appearance = NSAppearance(named: .darkAqua)
        try capture(review.surface, "plugin-confirm-dark-" + L.language)
        review.sendEvent(event(36))
        try check(settings.helpDialog == nil && settings.marketTask == nil && market.installed.isEmpty, "Return cancels plugin install")
        let keyboard = try confirm(install)
        keyboard.sendEvent(event(48))
        try check(keyboard.firstResponder === keyboard.ok && keyboard.ok.currentlySelected && !keyboard.cancel.currentlySelected,
                  "Tab moves the plugin confirmation highlight")
        keyboard.sendEvent(event(53))
        try check(settings.helpDialog == nil && settings.marketTask == nil, "Escape cancels even on Install")
        try confirm(install).ok.performClick(nil)
        try await eventually("missing package leaves a visible recovery message") {
            settings.marketTask == nil && market.installed.isEmpty &&
            settings.note.stringValue == L.text("pluginSettings.operationFailed", install, entry.command.displayTitle) &&
            settings.form.subviews.contains { ($0 as? NSTextField)?.stringValue == L.text("pluginSettings.localPackageMissing") }
        }
        try capture(settings.surface, "plugin-missing-" + L.language)
        try FileManager.default.copyItem(at: folder.appendingPathComponent(entry.filename), to: files.appendingPathComponent(entry.filename))
        try confirm(install).ok.performClick(nil)
        try await eventually("retry installs signed package and exposes a disabled switch") {
            settings.marketTask == nil && market.installed[entry.command.id] == entry &&
            settings.note.stringValue == L.text("pluginSettings.operationComplete", install, entry.command.displayTitle) &&
            settings.form.subviews.contains { $0.identifier?.rawValue == "plugin." + entry.command.id && ($0 as? PreferenceSwitch)?.state == .off }
        }
        try capture(settings.surface, "plugin-installed-" + L.language)
        try market.remove(entry)

        // Development markets may retain a previous signed release. Never launch the old binary.
        let oldFile = folder.appendingPathComponent("\(entry.command.id)-\(entry.command.version - 1)-\(entry.architecture).pimtapplugin")
        if let package = try? market.localPackage(oldFile) {
            try market.install(package)
            settings.showInstalledPlugins = true
            settings.render()
            try capture(settings.surface, "plugin-update-" + L.language)
            let update = try confirm(L.text("pluginSettings.update"))
            update.sendEvent(event(48))
            update.sendEvent(event(36))
            try await eventually("updating in Installed preserves opt-in and clears Update") {
                settings.marketTask == nil && market.installed[entry.command.id] == entry && market.active.isEmpty &&
                !settings.form.subviews.contains { ($0 as? Button)?.title == L.text("pluginSettings.update") }
            }
            try market.remove(entry)
        }
    }

    private func testMarket(_ store: PreferenceStore, _ path: String) throws -> PluginRegistry {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let key = try String(contentsOf: folder.appendingPathComponent("public.key"), encoding: .utf8)
        return PluginRegistry(store: store, source: MarketSource(key: Data(base64Encoded: key), directory: folder,
                                                               snapshot: folder.appendingPathComponent("catalog.json")))
    }

    func exercisePluginSettings(_ settings: Settings) throws {
        let form = settings.form
        settings.page = .features
        settings.render()
        func toggle(_ name: String) throws {
            guard let control = form.subviews.compactMap({ $0 as? PreferenceSwitch }).first(where: { $0.accessibilityLabel() == name }) else {
                throw SmokeFailure("missing switch " + name)
            }
            guard let id = control.identifier, settings.panel.makeFirstResponder(control) else { throw SmokeFailure("switch focus " + name) }
            let before = control.state
            try check(settings.key(event(36)), "Return reaches the selected switch")
            guard let replacement = settings.panel.firstResponder as? PreferenceSwitch else { throw SmokeFailure("lost focus " + name) }
            try check(replacement.identifier == id && replacement.state != before && replacement.superview === form,
                      "rebuilt form retains the same feature or plugin switch")
        }
        try check(settings.tabs.options[settings.tabs.selectedSegment].title == L.text("pimTapController.features"), "function management owns its settings tab")
        try toggle(L.text("capture.title"))
        try check(!settings.defaults.enabled(.capture) && !form.subviews.contains { ($0 as? Button)?.title == L.text("capture.configure") },
                  "Disabling screenshots hides its settings action")
        try toggle(L.text("capture.title"))
        try check(settings.defaults.enabled(.capture) && form.subviews.contains { ($0 as? Button)?.title == L.text("capture.configure") },
                  "Re-enabling screenshots restores its settings action")
        settings.page = .clips
        settings.render()
        try toggle(L.text("clipLibrary.clipboard"))
        try check(!settings.defaults.enabled(.clipboard) && settings.defaults.hasClips, "snippet panel survives disabling history")
        settings.select(.clipboard)
        try toggle(L.text("clipController.snippets"))
        try check(!settings.defaults.hasClips && !settings.hasCandidate && settings.recorder == nil,
                  "disabling both panel commands discards the shortcut draft and hides recording")
        try toggle(L.text("clipController.snippets"))
        try check(settings.recorder != nil && settings.target == .clipboard, "either command restores shared shortcut recording")
        try toggle(L.text("clipLibrary.clipboard"))
        settings.page = .features
        settings.render()
        try toggle(L.text("featureSettings.calculator"))
        try check(!form.subviews.contains { $0.accessibilityLabel() == L.text("preferenceImport.calculateInTheSearchField") }, "calculator controls disappear when disabled")
        try toggle(L.text("featureSettings.calculator"))
        settings.page = .plugins
        settings.render()
        try check(!form.subviews.contains { ($0 as? Button)?.title == L.text("actions.open") }, "plugin center has no launch button")
        guard let path = ProcessInfo.processInfo.environment["PIMTAP_TEST_MARKET"] else { return }
        let store = settings.store
        let previous = store.plugins
        defer { store.plugins = previous }
        let market = try testMarket(store, path)
        store.plugins = market
        settings.render()
        try capture(settings.surface, "plugin-market")
        guard let search = form.subviews.compactMap({ $0 as? NSSearchField }).first,
              settings.panel.makeFirstResponder(search), let editor = search.currentEditor() as? NSTextView else {
            throw SmokeFailure("missing marketplace editor")
        }
        let change = Notification(name: NSControl.textDidChangeNotification, object: search)
        editor.setMarkedText("hui", selectedRange: NSRange(location: 3, length: 0), replacementRange: editor.selectedRange())
        settings.controlTextDidChange(change)
        settings.refreshPluginList()
        try check(editor.hasMarkedText() && settings.marketQuery.isEmpty && search.currentEditor() === editor,
                  "catalog refresh preserves uncommitted input")
        editor.insertText("汇率", replacementRange: editor.markedRange())
        settings.controlTextDidChange(change)
        try check(settings.marketQuery == "汇率" && search.currentEditor() === editor &&
                  form.subviews.compactMap { $0 as? Button }.filter { $0.title == L.text("pluginSettings.install") }.count == 1,
                  "Chinese marketplace filter keeps editor and narrows results")
        settings.panel.makeFirstResponder(nil)
        settings.marketQuery = ""
        settings.render()
        guard let entries = market.catalog?.releases, !entries.isEmpty else { throw SmokeFailure("empty plugin market") }
        for entry in entries {
            let package = try market.localPackage(URL(fileURLWithPath: path).appendingPathComponent(entry.filename))
            try market.install(package)
            settings.render()
            try toggle(entry.command.displayTitle)
            try check(market.active.contains(entry.command), "plugin switch registers installed command")
            for name in entry.command.searchTitles {
                try check(market.match(Query(name))?.item.object == .plugin(entry.command), "both plugin titles resolve to the signed command")
            }
        }
        func mode() throws -> SettingsChoices {
            guard let group = form.subviews.compactMap({ $0 as? SettingsChoices }).first else {
                throw SmokeFailure("missing plugin tabs")
            }
            return group
        }
        try mode().options[1].performClick(nil)
        let installed = try mode().options[1]
        try check(settings.showInstalledPlugins && installed.currentlySelected && settings.panel.firstResponder === installed &&
                  installed.focusRingType == .none && !installed.showsFocusMark, "Installed receives focus without a mouse focus box")
        try check(!form.subviews.contains { ($0 as? Button)?.title == L.text("actions.open") }, "enabled plugin has no open button")
        try capture(settings.surface, "plugin-focus-" + L.language)
        try capture(settings.surface, "plugins-active")
        settings.panel.appearance = NSAppearance(named: .darkAqua)
        try capture(settings.surface, "plugins-active-dark")
        try capture(settings.surface, "plugin-focus-dark-" + L.language)
        settings.panel.appearance = NSAppearance(named: .aqua)
        for (key, index) in [(123, 0), (124, 1)] {
            try check(settings.key(event(UInt16(key))), "plugin tabs handle arrow keys")
            let target = try mode().options[index]
            try check(settings.panel.firstResponder === target && target.showsFocusMark && target.currentlySelected &&
                      target.focusRingType == .none, "arrow navigation marks only the newly focused plugin tab")
            if index == 0 {
                settings.panel.appearance = NSAppearance(named: .accessibilityHighContrastAqua)
                try capture(settings.surface, "plugin-keyboard-contrast-" + L.language)
                settings.panel.appearance = NSAppearance(named: .aqua)
            }
        }
        try capture(settings.surface, "plugin-keyboard-" + L.language)
        settings.panel.appearance = NSAppearance(named: .darkAqua)
        try capture(settings.surface, "plugin-keyboard-dark-" + L.language)
        settings.panel.appearance = NSAppearance(named: .aqua)
        for entry in entries {
            try toggle(entry.command.displayTitle)
            try market.remove(entry)
        }
        try check(settings.defaults.pluginStates == nil && settings.defaults.pluginReceipts == nil, "uninstall removes receipts")
    }
}
#endif
