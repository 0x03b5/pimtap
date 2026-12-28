import AppKit
import Testing
@testable import PimTapKit

@MainActor @Test(arguments: [false, true])
func statusMenuKeepsOneSettingsEntryAndOffersShortcutRecoveryOnlyWhenNeeded(_ missing: Bool) throws {
    _ = NSApplication.shared
    var opened: [SettingsPage] = []
    let domain = "org.pimtap.menu-test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set("beta", forKey: "PimTapUpdateChannel")
    let updates = AppUpdates(defaults: defaults)
    #expect(updates.checkTitle == L.text("appUpdates.checkBeta"))
    var restarts = 0
    let menu = PimTapDelegate.buildStatusMenu(
        title: "PimTap", launcherHint: L.text(missing ? "pimTapDelegate.launcherShortcutUnavailable" : "pimTapDelegate.menuBarOnly"),
        missingShortcut: missing, preferences: Preferences(), clipHint: "", clipState: "",
        utilities: PowerController(), updateTitle: updates.menuCheckTitle,
        openSettings: { opened.append($0) }, restart: { restarts += 1 }
    )
    let titles = menu.items.map(\.title)
    let settings = try #require(titles.firstIndex(of: L.text("pimTapDelegate.settings")))
    let restart = try #require(titles.firstIndex(of: L.text("pimTapDelegate.restart")))
    #expect(menu.items[restart].keyEquivalent.isEmpty && menu.items.last?.keyEquivalent == "q")
    menu.performActionForItem(at: restart)
    #expect(restarts == 1 && opened.isEmpty)
    #expect(menu.items[settings].badge == nil)
    #expect(menu.items[settings].keyEquivalent == ",")
    #expect(menu.items[settings].keyEquivalentModifierMask == .command)
    menu.performActionForItem(at: settings)
    #expect(opened == [.general])

    let repair = L.text("pimTapDelegate.launcherShortcutUnavailableSetAnother")
    let launcher = try #require(titles.firstIndex(of: L.text("pimTapDelegate.showLauncher")))
    if missing {
        let index = try #require(titles.firstIndex(of: repair))
        #expect(index == launcher + 1)
        menu.performActionForItem(at: index)
        #expect(opened == [.general, .launcherShortcut])
    } else {
        #expect(!titles.contains(repair))
    }
    let groups = menu.items[launcher...].split(whereSeparator: { $0.isSeparatorItem }).map { $0.map(\.title) }
    #expect(groups == [
        [L.text("pimTapDelegate.showLauncher")] + (missing ? [repair] : []) +
            [L.text("capture.title"), Preferences().clipTitle, L.text("power.picker"), L.text("power.clean")],
        LanguageCommand.allCases.filter { $0.allowed(Preferences()) }.map(\.actionTitle),
        [L.text("pimTapDelegate.settings"), L.text("pimTapDelegate.quickStart"),
         L.text("pimTapDelegate.refreshAppsAndBookmarks"), L.text("pimTapDelegate.checkForUpdates")],
        [L.text("pimTapDelegate.restart"), L.text("pimTapDelegate.quitPimtap")]
    ])
}

@MainActor @Test func browserMenuMatchesInstalledBundlesAndKeepsTheAppIconSize() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    let board = NSPasteboard.withUniqueName()
    defer { fixture.remove(); board.releaseGlobally() }
    let launcher = PimTapController(store: PreferenceStore(directory: fixture.root), pasteboard: board,
                                    projects: ProjectCatalog(home: fixture.root), faviconSupport: fixture.root)
    let folder = try fixture.folder("Edge.app")
    let unrelated = try #require(DiskObject.read(folder.url, appID: "test.other-browser", name: "Edge"))
    let empty = launcher.scopeMenu(browserApps: [unrelated])
    #expect(empty.item(withTitle: Browser.edge.rawValue) == nil)
    #expect(empty.item(withTitle: L.text("navigation.filterByBrowser")) == nil)
    let installed = try #require(DiskObject.read(folder.url, appID: Browser.edge.bundleID, name: "Microsoft Edge"))
    let icon = Icons.shared.image(for: installed)
    let originalSize = icon.size
    let menu = launcher.scopeMenu(browserApps: [unrelated, installed, installed])
    #expect(menu.items.filter { $0.title == Browser.edge.rawValue }.count == 1)
    #expect(menu.item(withTitle: Browser.edge.rawValue)?.image?.size == NSSize(width: 16, height: 16))
    #expect(icon.size == originalSize)
}

@MainActor @Test func secondaryNavigationFitsShortAndNarrowPanels() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let settings = Settings(store: PreferenceStore(directory: fixture.root), keys: HotKeys())
    let tabs = settings.tabs
    for size in [Settings.defaultSize, NSSize(width: Settings.defaultSize.width, height: 472),
                 NSSize(width: 544, height: 510), Settings.defaultSize] {
        settings.panel.setContentSize(size)
        settings.page = .terminal
        settings.render()
        settings.surface.layoutSubtreeIfNeeded()
        #expect(tabs.sidebar == (size.width == Settings.defaultSize.width))
        #expect(!tabs.frame.intersects(settings.scroll.frame))
        #expect(settings.scroll.frame.maxY < settings.done.frame.minY)
        #expect(!settings.note.frame.intersects(settings.done.frame))
        #expect(tabs.options.filter(\.currentlySelected).map(\.title) == [tabs.sidebar ? SettingsPage.features.displayName : SettingsPage.features.tabTitle])
        for button in tabs.options {
            #expect(tabs.bounds.contains(button.frame))
            #expect(button.frame.width >= button.intrinsicContentSize.width - 8)
            #expect(!tabs.options.contains { $0 !== button && $0.frame.intersects(button.frame) })
        }
    }
    settings.panel.makeFirstResponder(tabs.options[tabs.selectedSegment])
    let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: settings.panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: 125))
    #expect(settings.key(down))
    #expect(settings.page == .models)
    #expect(settings.panel.firstResponder === tabs.options[tabs.selectedSegment])
    #expect(settings.key(down))
    #expect(settings.page == .plugins)
    #expect(settings.panel.firstResponder === tabs.options[tabs.selectedSegment])
    settings.cancelMarketTask()
}

@MainActor @Test func secondaryMenusKeepHintsSeparateAndDistinguishPins() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    let board = NSPasteboard.withUniqueName()
    defer { fixture.remove(); board.releaseGlobally() }
    let store = PreferenceStore(directory: fixture.root)
    let pins = try [fixture.folder("one/report"), fixture.folder("two/report")]
    try #require(store.update {
        $0.fileRoots = [fixture.root]
        $0.pins = pins
        $0.setEnabled(false, for: .calculator)
    })
    try #require(store.value.pins == pins)
    let launcher = PimTapController(store: store, pasteboard: board, projects: ProjectCatalog(home: fixture.root), faviconSupport: fixture.root)
    let scope = launcher.scopeMenu()
    #expect(scope.item(withTitle: L.text("searchSession.localCalculator")) == nil)
    let projects = try #require(scope.item(withTitle: L.text("actions.recentProjects")))
    #expect(projects.keyEquivalent.isEmpty && projects.badge?.stringValue == "prj")
    #expect(!scope.items.contains { $0.title == L.text("navigation.plugins") })
    let results = pins.map { Hit(Item(.local($0), title: $0.title, subtitle: $0.url.path)) }
    let generation = launcher.session.results.begin()
    launcher.session.results.merge(results, generation: generation)
    for index in pins.indices {
        launcher.session.results.select(pins[index].id)
        let menu = launcher.organizeMenu()
        menu.update()
        #expect(menu.items[0].isEnabled == (index == 1))
        #expect(menu.items[1].isEnabled == (index == 0))
        if #available(macOS 14.4, *) {
            #expect(menu.items.suffix(2).compactMap(\.subtitle) == pins.map { $0.url.deletingLastPathComponent().path })
        } else { #expect(menu.items[3].title != menu.items[4].title) }
    }
}

@MainActor @Test func secondaryClipMenuRespectsSearchAndHidesContents() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    let board = NSPasteboard.withUniqueName()
    defer { fixture.remove(); board.releaseGlobally() }
    let clips = ClipController(store: PreferenceStore(directory: fixture.root), board: board)
    clips.rows = [Clip(text: "sample-private-text")]
    clips.selected = 0
    let menu = clips.actionsMenu()
    #expect(!menu.items.contains { $0.title.contains("sample-private-text") })
    #expect(menu.item(withTitle: L.text("clipDialogs.deleteMenu"))?.badge?.stringValue == "⌘⌫")
    clips.view.input.stringValue = "sample"
    #expect(clips.actionsMenu().item(withTitle: L.text("clipDialogs.deleteMenu"))?.badge == nil)
    clips.selected = nil
    #expect(clips.actionsMenu().item(withTitle: L.text("clipDialogs.deleteMenu")) == nil)
}
