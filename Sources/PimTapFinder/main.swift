import AppKit
import FinderSupport
import FinderSync

// NSExtensionMain loads this principal class. Finder's Objective-C protocol
// predates Swift isolation. All mutable state and all AppKit work stay on main.
@objc(PimTapFinderSync)
final class PimTapFinderSync: FIFinderSync, @unchecked Sendable {
    @MainActor private lazy var menus = FinderMenu()

    // The synchronous Finder callback only hands the finished menu back to
    // the system. Never capture mutable storage across the main-actor hop.
    private struct MenuResult: @unchecked Sendable {
        let value: NSMenu?
    }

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
        let build = { @MainActor in
            MenuResult(value: self.menus.make(container: container, target: target, selected: selected,
                                              owner: self, selector: #selector(self.chosen(_:))))
        }
        if Thread.isMainThread { return MainActor.assumeIsolated { build() }.value }
        return DispatchQueue.main.sync { build() }.value
    }

    @MainActor @objc private func chosen(_ sender: NSMenuItem) {
        let controller = FIFinderSyncController.default()
        menus.perform(tag: sender.tag, target: controller.targetedURL(), selected: controller.selectedItemURLs())
    }
}
