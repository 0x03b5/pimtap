#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    // Exercise all adapter controls even on a Mac with only the system browser.
    func browserFixtures(in directory: URL) throws -> [DiskObject] {
        let installed = WebBrowsers.installed()
        return try Browser.allCases.map { browser in
            if let app = installed.first(where: { $0.bundleID == browser.bundleID }) { return app }
            let url = directory.appendingPathComponent(browser.rawValue + ".app", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            guard let app = DiskObject.read(url, appID: browser.bundleID, name: browser.rawValue) else {
                throw SmokeFailure("missing browser fixture")
            }
            return app
        }
    }

    func exerciseBookmarkConfirmation(in directory: URL) throws {
        let store = PreferenceStore(directory: directory.appendingPathComponent("BookmarkConfirmation"))
        guard let url = WebAddress("https://fixture.invalid/reading") else { throw SmokeFailure("fixture bookmark") }
        let mark = Bookmark(browser: .chrome, sourceID: UUID(), profile: "个人", key: "1", folder: "阅读", address: url)
        let item = Item(.bookmark(mark), title: "阅读", subtitle: "示例")
        store.update {
            $0.bookmarks[.chrome] = .scope
            $0.tabs[.chrome] = .direct
            $0.editBinding(for: item) { $0.alias = "reading" }
        }
        let settings = Settings(store: store, keys: HotKeys())
        let apps = try browserFixtures(in: directory)
        settings.installedBrowsers = { apps }
        settings.show(.browsers)
        try check(settings.key(event(3, flags: .command)) && settings.browserDirectory.search.currentEditor() != nil,
                  "Command F focuses the browser filter")
        try check(settings.key(event(125)) && settings.key(event(36)) && settings.selectedBrowser == .chrome,
                  "Down and Return open the highlighted browser")
        defer { settings.close() }
        func disable() throws -> Dialog {
            let modes = settings.form.subviews.first { $0.identifier?.rawValue == "web.bookmarks" } as? SettingsChoices
            modes?.options[0].performClick(nil)
            guard let dialog = settings.helpDialog else { throw SmokeFailure("missing bookmark confirmation") }
            return dialog
        }
        let dialog = try disable()
        try check(dialog.firstResponder === dialog.cancel, "turning off bound bookmarks defaults to Cancel")
        dialog.sendEvent(event(36))
        try check(settings.helpDialog == nil && store.value.bindings.count == 1 && store.value.bookmarks[.chrome] == .scope,
                  "Return keeps the bookmark binding and search mode")
        let confirmed = try disable()
        confirmed.ok.performClick(nil)
        try check(store.value.bindings.isEmpty && store.value.bookmarks[.chrome] == .off && store.value.tabs[.chrome] == .direct,
                  "confirmed bookmark removal preserves tab settings")
    }

    func exerciseBrowserSettings(_ settings: Settings) throws {
        let form = settings.form
        func group(_ id: String) throws -> SettingsChoices {
            guard let group = form.subviews.first(where: { $0.identifier?.rawValue == id }) as? SettingsChoices else {
                throw SmokeFailure("missing browser settings group " + id)
            }
            return group
        }
        func button(_ id: String) -> Button? {
            form.subviews.first { $0.identifier?.rawValue == id } as? Button
        }
        func hasHint(_ text: String) -> Bool {
            form.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == text }
        }
        func select(_ browser: Browser) throws {
            if settings.selectedBrowser != nil { _ = settings.key(event(53)) }
            guard let choice = settings.browserDirectory.rows.first(where: { $0.identifier?.rawValue == browser.bundleID }) else {
                throw SmokeFailure("missing browser row")
            }
            choice.performClick(nil)
        }
        try check(button("web.disk") == nil && form.y <= settings.scroll.contentSize.height,
                  "browser settings fit without exposing full disk access by default")
        let directory = settings.browserDirectory
        let realIDs = Set(WebBrowsers.installed().compactMap(\.bundleID))
        let expected = Browser.allCases.map(\.bundleID).filter(realIDs.contains)
        try check(directory.rows.compactMap { $0.identifier?.rawValue } == expected,
                  "browser list matches only installed, supported bundle identifiers")
        let apps = try browserFixtures(in: settings.store.directory)
        let withoutEdge = apps.filter { $0.bundleID != Browser.edge.bundleID }
        settings.installedBrowsers = { withoutEdge }
        settings.store.update { $0.tabs[.edge] = .scope }
        settings.openBrowser(.edge)
        try check(settings.selectedBrowser == nil && !directory.rows.contains { $0.identifier?.rawValue == Browser.edge.bundleID }
                  && settings.store.value.tabs[.edge] == .scope, "missing Edge stays hidden even with preferences, without erasing them")
        settings.store.update { $0.tabs[.edge] = .off }
        settings.installedBrowsers = { apps }
        settings.render()
        try check(directory.rows.count == Browser.allCases.count, "installing a supported browser restores its row")
        let many = (1...16).map { BrowserDirectory.Entry(browser: .chrome, name: "Browser \($0)", detail: "Test", status: "Off", icon: NSImage()) }
        directory.update(many)
        try check(form.frame.height > settings.scroll.contentSize.height && directory.rows.allSatisfy { directory.bounds.contains($0.frame) },
                  "sixteen browser entries scroll vertically and stay within the list")
        directory.search.stringValue = "Browser 16"
        directory.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        try check(directory.rows.count == 1, "filtering a long list reaches its last item")
        directory.search.stringValue = "chrom"
        settings.updateBrowserDirectory(apps)
        try select(.chrome)
        try check(settings.key(event(53)) && settings.selectedBrowser == nil && directory.search.stringValue == "chrom" &&
                  directory.rows.count == 1 && settings.panel.firstResponder === directory.rows.first,
                  "Escape restores the filtered directory and the original row")
        settings.render(keepScroll: true)
        try check(settings.panel.firstResponder === directory.rows.first, "background refresh keeps the current browser row focused")
        try check(settings.key(event(53)) && directory.rows.count == Browser.allCases.count, "Escape clears the directory filter")
        try select(.chrome)
        let navigation = settings.defaults.keyboardNavigation
        settings.store.update { $0.keyboardNavigation = false }
        try group("web.bookmarks").options[1].performClick(nil)
        try check(hasHint(L.text("browserSettings.bookmarksCommand", "bmk", "Tab", "Chrome")) &&
                  hasHint(L.text("browserSettings.tabsOff", "Chrome")), "bookmark command hint and disabled tab hint are independent")
        settings.store.update { $0.keyboardNavigation = true }
        try group("web.bookmarks").options[2].performClick(nil)
        try group("web.tabs").options[1].performClick(nil)
        try check(hasHint(L.text("browserSettings.bookmarksGlobal", "Chrome")) &&
                  hasHint(L.text("browserSettings.tabsCommand", "tabs", "⌃Tab", "Chrome")) &&
                  !hasHint(L.text("browserSettings.bookmarksCommand", "bmk", "Tab", "Chrome")),
                  "switching modes replaces the previous hint and honors keyboard navigation")
        settings.store.update { $0.keyboardNavigation = navigation }
        settings.render(keepScroll: true)
        let tabs = try group("web.tabs")
        try check(settings.panel.firstResponder === tabs.options[1] && settings.defaults.bookmarks[.chrome] == .direct &&
                  settings.defaults.tabs[.chrome] == .scope && settings.defaults.webBrowserID == nil,
                  "browser status refresh preserves keyboard focus and independent visibility modes")
        settings.panel.appearance = NSAppearance(named: .darkAqua)
        try capture(settings.surface, "settings-browsers-dark")
        settings.returnToBrowsers()
        try capture(settings.surface, "settings-browser-directory-dark")
        try select(.safari)
        try check(!form.subviews.contains { $0.identifier?.rawValue == "web.tabs" } && button("web.automation") == nil && button("web.files") != nil,
                  "Safari shows a bookmark picker and no unsupported tab control")
        try capture(settings.surface, "settings-safari")
        try select(.edge)
        try check(button("web.automation")?.isEnabled == false, "automation stays inactive until Edge is enabled")
        try group("web.tabs").options[2].performClick(nil)
        try check(hasHint(L.text("browserSettings.bookmarksOff", "Edge")) && hasHint(L.text("browserSettings.tabsGlobal", "Edge")),
                  "global tab hint and disabled bookmark hint use the selected browser")
        try check(button("web.automation")?.isEnabled == true && settings.defaults.tabs[.edge] == .direct && settings.defaults.tabs[.chrome] == .scope,
                  "Edge tab access does not change Chrome")
        try select(.chrome)
        settings.panel.appearance = NSAppearance(named: .aqua)
        settings.needsBookmarkAccess = { $0 == .chrome }
        settings.render(keepScroll: true)
        try check(button("web.grant")?.currentlySelected == true && button("web.disk") != nil,
                  "directory access is the first remedy for restricted bookmarks")
        try capture(settings.surface, "settings-browser-restricted")
        settings.needsBookmarkAccess = { _ in false }
        settings.render()
        button("web.help")?.performClick(nil)
        try check(button("web.disk") != nil, "optional disk access can be reached through the disclosure")
        try capture(settings.surface, "settings-browser-help")
        button("web.help")?.performClick(nil)
        try check(button("web.disk") == nil, "closing the disclosure removes the advanced actions")
        let longPath = settings.store.directory.appendingPathComponent(String(repeating: "long-path-", count: 12) + "/Bookmarks")
        let source = BookmarkSource(id: UUID(), location: longPath, browser: .chrome, profile: "工作")
        settings.store.update { $0.bookmarkSources = [source] }
        settings.panel.setContentSize(NSSize(width: 544, height: 510))
        settings.render()
        button("web.help")?.performClick(nil)
        try capture(settings.surface, "settings-browsers-compact")
        try check(form.subviews.contains { $0.toolTip?.contains(longPath.path) == true && $0.frame.maxX < 406 } &&
                  settings.scroll.frame.maxY < settings.done.frame.minY, "compact layout keeps the full path in help and the footer clear")
        settings.panel.setContentSize(Settings.defaultSize)
        settings.showBrowserHelp = false
        settings.installedBrowsers = WebBrowsers.installed
        settings.selectedBrowser = nil
        settings.store.update { $0.bookmarks = [:]; $0.tabs = [:]; $0.bookmarkSources = [] }
        settings.render()
    }
}
#endif
