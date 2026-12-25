import AppKit
import Testing
@testable import PimTapFinder

// Use a multi-selection to avoid asking for app icons on headless hosts.
private struct TestFinderContext: FinderMenuContext {
    func targetedURL() -> URL? { URL(fileURLWithPath: "/") }
    func selectedItemURLs() -> [URL]? {
        [URL(fileURLWithPath: "/System"), URL(fileURLWithPath: "/Library")]
    }
}

// The test models Finder's synchronous Objective-C handoff. The queue only
// relays the reference and never accesses any property of the menu item.
private struct FinderSender: @unchecked Sendable {
    let item: NSMenuItem

    // A menu action returns void. NSObject.perform(_:with:) expects an
    // object return value, which is not the ABI of this selector.
    typealias Action = @convention(c) (AnyObject, Selector, NSMenuItem) -> Void
    let action: Action
    let selector: Selector

    func send(to finder: PimTapFinderSync) { action(finder, selector, item) }
}

@Test @MainActor func finderActionAcceptsBackgroundAndMainThreadCallbacks() async throws {
    _ = NSApplication.shared
    var reads = 0
    let context: @MainActor @Sendable () -> TestFinderContext = {
        reads += 1
        return TestFinderContext()
    }
    let finder = PimTapFinderSync(controller: { MainActor.assumeIsolated { context() } })
    let queue = DispatchQueue(label: "org.pimtap.tests.finder-callback")
    for step in 1...4 {
        let menu = try #require(finder.menu(for: .contextualMenuForItems))
        let command = try #require(menu.items.first?.submenu?.items.first)
        let selector = try #require(command.action)
        try #require(command.target === finder && selector == NSSelectorFromString("chosen:"))
        let method = try #require(class_getInstanceMethod(PimTapFinderSync.self, selector))
        let encoding = try #require(method_getTypeEncoding(method))
        try #require(method_getNumberOfArguments(method) == 3 && String(cString: encoding).hasPrefix("v"))
        let action = unsafeBitCast(method_getImplementation(method), to: FinderSender.Action.self)
        // A stale tag exercises the entry point without touching the clipboard.
        let item = NSMenuItem(title: command.title, action: selector, keyEquivalent: "")
        item.tag = -1
        let sender = FinderSender(item: item, action: action, selector: selector)
        let before = reads
        if step.isMultiple(of: 2) {
            sender.send(to: finder)
        } else {
            await withCheckedContinuation { done in
                queue.async {
                    dispatchPrecondition(condition: .notOnQueue(.main))
                    sender.send(to: finder)
                    done.resume()
                }
            }
        }
        #expect(reads == before + 1)
        // Finder retains the sender and the menu after the action returns.
        #expect(item.tag == -1)
        #expect(command.target === finder)
    }
}
