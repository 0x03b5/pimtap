import AppKit
import Testing
@testable import PimTapKit

// Exercise active and inactive rendering without presenting a window or taking keyboard focus.
@MainActor
private final class AppearancePanel: NSPanel {
    var active = true
    override var isKeyWindow: Bool { active }
}

@MainActor @Test func toolbarMaterialFollowsSystemWithoutMovingButtons() throws {
    _ = NSApplication.shared
    let panel = SearchPanel()
    let surface = panel.view
    surface.frame = NSRect(origin: .zero, size: Style.fullSize)
    surface.layoutSubtreeIfNeeded()
    let toolbar = try #require(surface.subviews.compactMap { $0 as? SearchToolbar }.first)
    let buttons = [surface.filter, surface.top, surface.settings]
    let frames = buttons.map { surface.convert($0.bounds, from: $0) }
    let controls = try #require(surface.filter.superview as? Canvas)
    surface.input.stringValue = "同名文件"
    try #require(panel.makeFirstResponder(surface.input))
    let editor = try #require(surface.input.editor)
    for (level, reduceMotion, contrast) in [(70, false, false), (70, true, false), (0, false, false),
                                            (100, false, false), (25, false, true), (70, false, false)] {
        let solid = level == 0 || contrast
        toolbar.updateAppearance(GlassAppearance(level), contrast: contrast, reduceMotion: reduceMotion)
        surface.layoutSubtreeIfNeeded()
        #expect(surface.input.editor === editor && editor.string == "同名文件")
        #expect(buttons.allSatisfy { $0.superview === controls })
        #expect(buttons.map { surface.convert($0.bounds, from: $0) } == frames)
        for (button, frame) in zip(buttons, frames) {
            let point = surface.convert(NSPoint(x: frame.midX, y: frame.midY), to: surface.superview)
            #expect(surface.hitTest(point) === button)
        }
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *) {
            let background = try #require(toolbar.subviews.first as? NSGlassEffectView)
            #expect(background.style == .regular && background.frame == toolbar.bounds)
            #expect(background.isHidden == solid && (toolbar.fill != nil) == solid)
            #expect((background.contentView === controls) == !solid)
            #expect(buttons.allSatisfy { $0.isDescendant(of: background) == !solid })
            #if canImport(AppKit, _version: 2700)
            if #available(macOS 27, *) {
                #expect(background.effectIsInteractive == (!solid && !reduceMotion))
            }
            #endif
            continue
        }
        #endif
        #expect(toolbar.subviews.count == 1 && toolbar.fill != nil)
    }
}

@MainActor @Test func settingsSidebarDoesNotGivePressFeedbackOnEmptySpace() throws {
    _ = NSApplication.shared
    let sidebar = SettingsNavigation()
    #if canImport(AppKit, _version: 2600)
    if #available(macOS 26, *) {
        let glass = try #require(sidebar.subviews.compactMap { $0 as? NSGlassEffectView }.first)
        #if canImport(AppKit, _version: 2700)
        if #available(macOS 27, *) { #expect(!glass.effectIsInteractive) }
        #endif
        #expect(glass.contentView == nil)
        return
    }
    #endif
    #expect(sidebar.fill != nil)
}

@MainActor @Test func preferenceSwitchKeepsNativeSizeAndSharedHitArea() throws {
    _ = NSApplication.shared
    let form = SettingsForm()
    form.place(0, 0, form.width, 80)
    let panel = NSPanel(contentRect: form.frame, styleMask: .borderless, backing: .buffered, defer: false)
    panel.contentView = form
    let control = PreferenceSwitch()
    form.addSubview(control)
    control.position(right: form.width, y: 10)
    form.layoutSubtreeIfNeeded()
    #expect(control.frame.maxX == form.width)
    #expect(control.frame.size == control.fittingSize)
    #expect(abs(control.frame.midY - 23.5) <= 0.5)
    for x in [form.width - 55, form.width - 28, form.width - 1] {
        for y in [CGFloat(11), 23, 36] {
            let point = form.convert(NSPoint(x: x, y: y), to: form.superview)
            let hit = try #require(form.hitTest(point))
            #expect(hit === control || hit.isDescendant(of: control))
        }
    }
    // The left edge is outside the native switch on both legacy and glass systems.
    let edge = NSPoint(x: form.width - 55, y: 23)
    func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: form.convert(point, to: nil), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
    try #require(!control.frame.contains(edge))
    control.mouseDown(with: try mouse(.leftMouseDown, at: edge))
    control.mouseUp(with: try mouse(.leftMouseUp, at: .zero))
    #expect(control.state == .off)
    control.mouseDown(with: try mouse(.leftMouseDown, at: edge))
    control.mouseUp(with: try mouse(.leftMouseUp, at: edge))
    #expect(control.state == .on)
    control.isHidden = true
    #expect(form.hitTest(form.convert(NSPoint(x: form.width - 55, y: 11), to: form.superview)) === form)
}

@MainActor @Test func unavailableSymbolsKeepButtonsAndPluginEntriesVisible() throws {
    _ = NSApplication.shared
    let missing = "pimtap.nonexistent.symbol"
    let button = Button(icon: missing, hint: "查看详情")
    #expect(button.image != nil && button.accessibilityLabel() == "查看详情")
    let command = PluginCommand(id: "org.fixture.icon", title: "示例", symbol: missing, keywords: ["demo"],
                                detail: "示例", author: "示例", version: 1, network: false)
    for size in [CGFloat(13), 22, 36] {
        let icon = try #require(command.icon(size: size))
        let fallback = try #require(Style.icon("puzzlepiece.extension", size: size))
        #expect(icon.size == fallback.size)
    }
    for action in Action.allCases {
        #expect(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil)
    }
}

@MainActor @Test func launcherToolsFollowEachWindowsAppearance() throws {
    _ = NSApplication.shared
    let color = Style.toolLabel
    for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
        let appearance = try #require(NSAppearance(named: name))
        var brightness: CGFloat?
        appearance.performAsCurrentDrawingAppearance {
            brightness = color.usingColorSpace(.genericGray)?.whiteComponent
        }
        let level = try #require(brightness)
        #expect(name == .darkAqua ? level > 0.7 : level < 0.3)
    }
}

@MainActor @Test func launcherPreservesInputAndActionGeometry() throws {
    _ = NSApplication.shared
    let panel = AppearancePanel(contentRect: NSRect(origin: .zero, size: Style.fullSize),
                                styleMask: .borderless, backing: .buffered, defer: true)
    let view = SearchSurface()
    panel.contentView = view
    let actions: [Action] = [.open, .inspect, .reveal, .copyPath, .openWith, .copyFile, .alias]
    func visible() -> [Button] {
        view.layoutSubtreeIfNeeded()
        return view.footer.subviews.compactMap { $0 as? Button }.filter { !$0.isHidden }
    }
    for (width, scale): (CGFloat, CGFloat) in [(854, 1), (710, 1), (620, 1), (520, 1), (390, 1), (854, 1.35), (520, 1.35)] {
        view.list.textScale = scale
        view.setExpanded(false)
        view.setFrameSize(NSSize(width: width, height: Style.headingHeight))
        view.layoutSubtreeIfNeeded()
        let origin = view.input.frame.origin
        view.setExpanded(true)
        view.setFrameSize(NSSize(width: width, height: Style.fullSize.height))
        view.showActions(actions, selected: 0, option: false)
        let initial = visible()
        #expect(view.input.frame.origin == origin && view.input.frame.width > 0)
        for button in [view.filter, view.top, view.settings] {
            let rect = view.convert(button.bounds, from: button)
            #expect(view.bounds.contains(rect) && rect.minX >= view.input.frame.maxX)
            let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: view.superview)
            #expect(view.hitTest(point) === button)
            for x in [rect.minX + 1, rect.maxX - 1] {
                let edge = view.convert(NSPoint(x: x, y: rect.midY), to: view.superview)
                #expect(view.hitTest(edge) === button)
            }
            button.isHidden = true
            #expect(view.hitTest(point) !== button)
            button.isHidden = false
        }
        #expect(view.list.selectionStyle == .row)
        #expect(initial.filter { $0.keyHint == "↩" }.map(\.title) == [L.text("actions.open")])
        #expect(!initial.contains { $0.prominent })
        if width >= 620 && scale == 1 { #expect(initial.map(\.title) == actions.map(\.displayName)) }
        else if width >= 620 { #expect(!initial.isEmpty) }
        else { #expect(initial.last?.title == L.text("searchSurface.more")) }
        let frames = initial.map(\.frame)
        view.showActions(actions, selected: 0, option: true)
        #expect(visible().map(\.frame) == frames)
        #expect(initial.first?.keyHint == "⌥1")
        for index in actions.indices {
            view.showActions(actions, selected: index, option: false)
            let shown = visible()
            #expect(shown.filter { $0.keyHint == "↩" }.map(\.title) == [actions[index].displayName])
            #expect(shown.filter { $0.prominent }.count == (index == 0 ? 0 : 1))
            #expect(view.list.selectionStyle == (index == 0 ? .row : .action))
            #expect(shown.allSatisfy { view.footer.bounds.contains($0.frame) })
            #expect(shown.map(\.frame) == frames)
            for button in shown {
                let font = try #require(button.font)
                let titleWidth = (button.title as NSString).size(withAttributes: [.font: font]).width
                #expect(titleWidth <= button.bounds.width)
                if scale > 1 && button.keyHint == "↩" {
                    let hintWidth = ("↩" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
                    #expect(titleWidth + hintWidth + 12 <= button.bounds.width)
                }
            }
        }
    }
    let menu = NSMenu()
    NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
    #expect(view.list.selectionStyle == .inactive)
    #expect(visible().allSatisfy { $0.keyHint.isEmpty })
    NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
    #expect(view.list.selectionStyle == .action)
    #expect(visible().contains { $0.keyHint == "↩" && $0.title == L.text("actions.setAlias") })
    panel.active = false
    view.updateActionFocus()
    #expect(view.list.selectionStyle == .inactive)
    #expect(visible().allSatisfy { $0.keyHint.isEmpty && !$0.prominent })
    view.showActions([], selected: 0, option: false)
    #expect(visible().isEmpty && !view.help.isHidden)
}

@MainActor @Test func launcherNumberingPreservesPathWidth() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let hit = Hit(Item(try fixture.folder("交付版")))
    var results = Results()
    let generation = results.begin()
    results.merge([hit], generation: generation)
    let list = ResultList()
    list.frame = NSRect(x: 0, y: 0, width: 450, height: 120)
    list.layoutSubtreeIfNeeded()
    list.show(results, tagForHit: { _ in "最近项目  ⌃Tab" })
    let row = try #require(list.documentView?.subviews.first)
    row.layoutSubtreeIfNeeded()
    let frames = row.subviews.map(\.frame)
    list.numberVisible()
    row.layoutSubtreeIfNeeded()
    #expect(list.numberedIDs == [hit.id] && list.visibleTagsFit)
    #expect(frames == row.subviews.map(\.frame))
}

@MainActor @Test func resultLabelsFollowTheViewport() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let hits = try (0..<40).map { Hit(Item(try fixture.folder("项目-\($0)"))) }
    var results = Results()
    let generation = results.begin()
    results.merge(hits, generation: generation)
    let list = ResultList()
    list.frame = NSRect(x: 0, y: 0, width: 450, height: 120)
    list.layoutSubtreeIfNeeded()
    var seen = Set<String>()
    list.show(results, tagForHit: { hit in seen.insert(hit.id); return nil })
    #expect(seen.contains(hits[0].id) && seen.count <= 3)
    results.select(hits[39].id)
    list.show(results, tagForHit: { hit in seen.insert(hit.id); return nil }, reveal: true)
    #expect(seen.contains(hits[39].id) && seen.count <= 6)
}

@MainActor @Test func largeTextKeepsSelectedFileVisibleAndDetailsReachable() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let hits = try (1...9).map { index -> Hit in
        let file = try fixture.file("文稿/很长的上级目录名称/版本-\(index)/评审纪要.pdf")
        return Hit(Item(try #require(DiskObject.read(file))))
    }
    var results = Results()
    let generation = results.begin(.last)
    results.merge(hits, generation: generation)
    let panel = SearchPanel(), selected = hits[8].item
    let view = panel.view
    view.setExpanded(true)
    var preferences = Preferences()
    preferences.showThumbnails = false
    view.preview.show(selected, generation: generation, preferences: preferences, running: false, shortcutAllowed: true)
    view.list.textScale = 1
    view.layoutSubtreeIfNeeded()
    view.list.show(results, reveal: true)
    view.list.numberVisible()
    #expect(view.list.numberedIDs.count == 6 && view.list.numberedIDs.last == selected.id)
    #expect(view.detail.isHidden && !view.preview.isHidden && view.preview.heading.alignment == .center)
    #expect(view.preview.location.stringValue.contains("版本-9") && view.preview.summary.stringValue.contains("PDF"))
    view.list.textScale = 1.35
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    #expect(view.slim && !view.detail.isHidden && view.preview.isHidden && view.list.numberedIDs.isEmpty)
    view.list.numberVisible()
    #expect(view.list.numberedIDs.count == 4 && view.list.numberedIDs.last == selected.id)
    let offset = view.list.offset
    view.showDetails = true
    view.layoutSubtreeIfNeeded()
    #expect(view.list.isHidden && view.list.numberedIDs.isEmpty && !view.preview.isHidden)
    #expect(view.detail.accessibilityLabel() == L.text("searchSurface.backToList"))
    view.showDetails = false
    view.layoutSubtreeIfNeeded()
    #expect(view.list.offset == offset && view.detail.title == L.text("searchSurface.details"))
    view.preview.clear()
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    #expect(view.detail.isHidden && view.preview.imageView.image == nil && view.preview.summary.stringValue.isEmpty)
}

@Test func glassStrengthRespectsAccessibilityAndKeepsContentReadable() {
    let solid = GlassAppearance(0)
    #expect(GlassAppearance(-10) == solid && GlassAppearance(120) == GlassAppearance(100))
    #expect(GlassAppearance(nil).percent == 70)
    #expect(GlassAppearance(100, solid: true, contrast: true) == solid)
    #expect(GlassAppearance(85, contrast: true) == GlassAppearance(25))
    #expect(GlassAppearance(10, contrast: true) == GlassAppearance(10))
    #expect(solid.headerAlpha == 1 && solid.contentAlpha == 1 && solid.footerAlpha == 1)
    for value in 1...100 {
        let previous = GlassAppearance(value - 1), current = GlassAppearance(value)
        #expect(current.headerAlpha < previous.headerAlpha && current.contentAlpha < previous.contentAlpha)
        #expect(current.contentAlpha > current.footerAlpha && current.footerAlpha > current.headerAlpha)
        #expect(current.headerAlpha >= 0.25 && current.contentAlpha >= 0.50)
    }
}

@MainActor @Test func glassLevelSurvivesRelaunchWithoutFadingForeground() throws {
    _ = NSApplication.shared
    let fixture = try Fixture()
    defer { fixture.remove() }
    let store = PreferenceStore(directory: fixture.root)
    #expect(store.update { $0.configured = true })
    let old = PreferenceStore(directory: fixture.root)
    #expect(!old.readOnly && old.value.glassTransparency == nil)
    let panel = SearchPanel()
    let backdrop = try #require(panel.contentView as? NSVisualEffectView)
    let mask = try #require(backdrop.maskImage)
    let previews = SettingsChoices(["简约", "完整"], layout: .previews, name: "唤起时")
    let slider = GlassSlider(store: old, previews: previews)
    #expect(slider.integerValue == GlassAppearance.standard)
    for value in [0, 100, 40] {
        slider.integerValue = value
        slider.sendAction(slider.action, to: slider.target)
        let restored = PreferenceStore(directory: fixture.root)
        #expect(restored.value.glassTransparency == value && restored.value.configured)
        panel.view.configure(SearchSession(store: restored), pinned: false)
        #expect(backdrop.blendingMode == .behindWindow && backdrop.state == .active)
        #expect(backdrop.maskImage === mask)
        #expect(panel.view.glass == .current(value) && previews.previewGlass == panel.view.glass)
        #expect(panel.alphaValue == 1 && panel.view.alphaValue == 1 && panel.view.input.alphaValue == 1)
    }
}
