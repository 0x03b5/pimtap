import AppKit
import FinderSupport
import FinderSync

// Only Finder can supply an extension context. Tests provide these two
// queries without constructing an NSExtensionContext outside its host.
protocol FinderMenuContext {
    func targetedURL() -> URL?
    func selectedItemURLs() -> [URL]?
}

extension FIFinderSyncController: FinderMenuContext {}

// NSExtensionMain loads this principal class. Finder's Objective-C protocol
// predates Swift isolation. All mutable state and all AppKit work stay on main.
@objc(PimTapFinderSync)
final class PimTapFinderSync: FIFinderSync, @unchecked Sendable {
    private let controller: @Sendable () -> any FinderMenuContext
    @MainActor private lazy var menus = FinderMenu()

    // The synchronous Finder callback only hands the finished menu back to
    // the system. Never capture mutable storage across the main-actor hop.
    private struct MenuResult: @unchecked Sendable {
        let value: NSMenu?
    }

    // Finder owns the sender and can keep using it after the callback. Hold a
    // normal reference for the synchronous hop and read it only on main.
    private struct MenuSender: @unchecked Sendable {
        let item: NSMenuItem
        @MainActor var tag: Int { item.tag }
    }

    override convenience init() {
        self.init(controller: { FIFinderSyncController.default() })
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/", isDirectory: true)]
    }

    init(controller: @escaping @Sendable () -> any FinderMenuContext) {
        self.controller = controller
        super.init()
        Task { @MainActor in _ = self.menus }
    }

    // Finder can invoke both callbacks on its XPC queue. Consume the menu tag
    // while the Finder context is valid, before a new menu can replace it.
    private static func onMain<T: Sendable>(_ body: @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
        return DispatchQueue.main.sync { body() }
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        guard kind == .contextualMenuForItems || kind == .contextualMenuForContainer else { return nil }
        let controller = controller()
        let container = kind == .contextualMenuForContainer
        let target = controller.targetedURL()
        let selected = container ? nil : controller.selectedItemURLs()
        return Self.onMain {
            MenuResult(value: self.menus.make(container: container, target: target, selected: selected,
                                              owner: self, selector: #selector(self.chosen(_:))))
        }.value
    }

    // An @MainActor Objective-C entry point would trap before the first line
    // of Swift executes when Finder delivers the action off the main thread.
    @objc nonisolated private func chosen(_ sender: NSMenuItem) {
        let input = MenuSender(item: sender)
        Self.onMain {
            let controller = self.controller()
            self.menus.perform(tag: input.tag, target: controller.targetedURL, selected: controller.selectedItemURLs)
        }
    }
}
