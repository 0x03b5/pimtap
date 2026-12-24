#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    // Use a separately packaged test driver with a fresh identifier. The real
    // Sparkle controller is started, but this check never asks it to go online.
    func updateChecks() async throws {
        guard Bundle.main.bundleIdentifier?.hasPrefix("org.pimtap.update-test.") == true else {
            throw SmokeFailure("Use the isolated update test app")
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let settings = Settings(store: PreferenceStore(directory: scratch), keys: HotKeys(),
                                loginItem: .init(status: { .off }, register: {}, unregister: {}, showSystemSettings: {}))
        defer { settings.close(); settings.keys.stop() }
        settings.updates.start()
        try check(settings.updates.unavailable == nil && !settings.updates.automatic, "Update driver starts with checks off")
        settings.panel.ignoresMouseEvents = true
        settings.show(.about)
        try await eventually("About window is visible") { settings.panel.isVisible }
        for (size, look, tag) in [(Settings.defaultSize, NSAppearance.Name.aqua, "light"),
                                  (NSSize(width: 544, height: 490), .darkAqua, "narrow-dark")] {
            settings.panel.setContentSize(size)
            settings.panel.appearance = NSAppearance(named: look)
            settings.render()
            guard let group = settings.form.subviews.compactMap({ $0 as? SettingsChoices }).first(where: {
                $0.identifier?.rawValue == "updates.channel"
            }), let checkButton = settings.checkUpdateButton else { throw SmokeFailure("No channel selection") }
            try check(group.options.map(\.title) == UpdateChannel.allCases.map(\.title), "Both update channel labels in " + tag)
            checkButton.scrollToVisible(checkButton.bounds.insetBy(dx: 0, dy: -8))
            for (index, channel) in UpdateChannel.allCases.enumerated() {
                let prior = group.selectedSegment
                try check(settings.panel.makeFirstResponder(group.options[prior]), "Channel selection accepts focus")
                if prior != index { try check(settings.key(event(index == 1 ? 124 : 123)), "Arrow key changes update channel") }
                try check(settings.updates.channel == channel && group.selectedSegment == index &&
                          settings.panel.firstResponder === group.options[index] && group.options[index].currentlySelected &&
                          group.options[index].accessibilityHelp() == channel.detail &&
                          checkButton.title == settings.updates.checkTitle && checkButton.accessibilityLabel() == checkButton.title &&
                          !settings.updates.automatic, "Selection, accessibility and button title stay in sync for " + channel.rawValue)
                let labels = settings.form.subviews.compactMap { $0 as? NSTextField }
                guard let hint = labels.first(where: { $0.stringValue == channel.detail }) else { throw SmokeFailure("No update channel description") }
                let used = hint.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: hint.frame.width, height: 1000)).height ?? 0
                try check(used <= hint.frame.height && settings.form.visibleRect.contains(checkButton.frame) &&
                          settings.form.visibleRect.contains(group.frame), "Channel and action are visible together")
                settings.panel.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                let name = "updates-\(L.language)-\(tag)-\(channel.rawValue).png"
                try captureOwnedWindow(settings.panel.windowNumber, to: output.appendingPathComponent(name).path)
            }
            group.options[0].performClick(nil)
            try check(settings.updates.channel == .stable && group.selectedSegment == 0, "Mouse switches back to stable")
        }
    }
}
#endif
