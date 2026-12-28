import AppKit

extension SettingsPage {
    var tabTitle: String {
        switch self {
        case .browsers: L.text("tab.browsers")
        case .privacy: L.text("tab.privacy")
        case .backup: L.text("tab.backup")
        case .features: L.text("tab.features")
        case .models: L.text("tab.models")
        default: displayName
        }
    }

    var heading: String {
        switch self {
        case .files: L.text("items.filesFolders")
        case .features: L.text("settingsNavigation.manageFeatures")
        case .plugins: L.text("settingsNavigation.pluginCenter")
        case .terminal: L.text("navigation.runTerminalCommands")
        default: displayName
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .launcherShortcut, .itemShortcut, .bindings: "keyboard"
        case .clips: "doc.on.clipboard"
        case .files: "folder"
        case .websites: "globe"
        case .browsers: "safari"
        case .features: "switch.2"
        case .plugins: "puzzlepiece.extension"
        case .privacy: "hand.raised"
        case .backup: "icloud"
        case .about: "info.circle"
        case .terminal: "terminal"
        case .models: "cpu"
        case .recognition: LanguageCommand.scan.symbol
        case .translation: LanguageCommand.translate.symbol
        case .conversation: LanguageCommand.chat.symbol
        case .capture: "camera.viewfinder"
        }
    }

    var section: String? {
        switch self {
        case .general: L.text("settingsNavigation.launchSearch")
        case .features: L.text("settingsNavigation.toolsExtensions")
        case .privacy: L.text("settingsNavigation.data")
        case .about: L.text("settingsNavigation.application")
        default: nil
        }
    }
}

/// The material sits behind the buttons, so accessibility changes never replace the key view.
final class SettingsNavigation: Canvas {
    private let title = Style.label(L.text("settings.pimtapSettings"), size: 16, weight: .semibold)
    private var sections: [SettingsPage: NSTextField] = [:]
    private var glass: NSView?

    init() {
        super.init(frame: .zero)
        radius = Style.panelRadius
        #if canImport(AppKit, _version: 2600)
        if #available(macOS 26, *) {
            let material = NSGlassEffectView(frame: bounds)
            material.style = .regular
            material.cornerRadius = radius
            material.autoresizingMask = [.width, .height]
            addSubview(material)
            glass = material
        }
        #endif
        addSubview(title)
        for page in SettingsPage.tabs {
            guard let section = page.section else { continue }
            let label = Style.label(section, size: 11.5, weight: .medium, color: Style.muted)
            addSubview(label)
            sections[page] = label
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func refresh() {
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        glass?.isHidden = solid
        fill = solid || glass == nil ? .windowBackgroundColor : nil
        // The sidebar is decorative. Its sibling buttons provide their own feedback.
        superview?.subviews.forEach { $0.needsDisplay = true }
    }

    func arrange(_ buttons: [Button]) {
        title.place(18, 10, bounds.width - 30, 27)
        var y: CGFloat = 42
        let rows = CGFloat(buttons.count)
        let groups = CGFloat(sections.count)
        let available = bounds.height - y - 6
        let short = available < groups * 26 + (groups - 1) * 19 + rows * 44
        let gap: CGFloat = short ? 6 : 19
        let header: CGFloat = short ? 22 : 26
        let step = min(44, floor((available - groups * header - (groups - 1) * gap) / rows))
        for (page, button) in zip(SettingsPage.tabs, buttons) {
            if let label = sections[page] {
                if page != .general { y += gap }
                label.place(18, y, bounds.width - 30, 18)
                y += header
            }
            button.place(8, y, bounds.width - 16, step - (short ? 2 : 4))
            y += step
        }
    }
}
