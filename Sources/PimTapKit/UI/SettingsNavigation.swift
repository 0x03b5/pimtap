import AppKit

extension SettingsPage {
    var tabTitle: String {
        switch self {
        case .browsers: L.text("tab.browsers")
        case .privacy: L.text("tab.privacy")
        case .backup: L.text("tab.backup")
        case .keys: L.text("tab.keys")
        case .features: L.text("tab.features")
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
        case .keys: "keyboard"
        case .files: "folder"
        case .browsers: "book"
        case .features: "switch.2"
        case .plugins: "puzzlepiece.extension"
        case .privacy: "hand.raised"
        case .backup: "icloud"
        case .terminal: "terminal"
        }
    }

    var section: String? {
        switch self {
        case .general: L.text("settingsNavigation.launchSearch")
        case .features: L.text("settingsNavigation.toolsExtensions")
        case .privacy: L.text("settingsNavigation.data")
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
        let short = bounds.height < 540
        var y: CGFloat = 42
        for (page, button) in zip(SettingsPage.tabs, buttons) {
            if let label = sections[page] {
                if page != .general { y += short ? 6 : 19 }
                label.place(18, y, bounds.width - 30, 18)
                y += short ? 22 : 26
            }
            button.place(8, y, bounds.width - 16, short ? 36 : 40)
            y += short ? 39 : 44
        }
    }
}
