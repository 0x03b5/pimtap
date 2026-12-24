import AppKit
import FinderSupport
import FinderSync

// NSExtensionMain loads this principal class. Finder's Objective-C protocol
// predates Swift isolation. All mutable state and all AppKit work stay on main.
@objc(PimTapFinderSync)
final class PimTapFinderSync: FIFinderSync, @unchecked Sendable {
    @MainActor private lazy var menus = FinderMenu()

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/", isDirectory: true)]
        Task { @MainActor in _ = self.menus }
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        guard kind == .contextualMenuForItems || kind == .contextualMenuForContainer else { return nil }
        let controller = FIFinderSyncController.default()
        let container = kind == .contextualMenuForContainer
        let target = controller.targetedURL()
        let selected = container ? nil : controller.selectedItemURLs()
        nonisolated(unsafe) var menu: NSMenu?
        let build = { @MainActor in
            menu = self.menus.make(container: container, target: target, selected: selected,
                                   owner: self, selector: #selector(self.chosen(_:)))
        }
        if Thread.isMainThread { MainActor.assumeIsolated { build() } }
        else { DispatchQueue.main.sync { build() } }
        return menu
    }

    @MainActor @objc private func chosen(_ sender: NSMenuItem) {
        let controller = FIFinderSyncController.default()
        menus.perform(tag: sender.tag, target: controller.targetedURL(), selected: controller.selectedItemURLs())
    }
}
