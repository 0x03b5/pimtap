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

// Reading a stale tag exercises the actual Objective-C action without
// changing the general pasteboard, opening an application or showing an alert.
private final class FinderCallbackItem: NSMenuItem {
    var record: @MainActor @Sendable () -> Void = {}
    override var tag: Int {
        get {
            let record = record
            MainActor.assumeIsolated { record() }
            return -1
        }
        set {}
    }
}

// The test models Finder's synchronous Objective-C handoff. The queue only
// relays the reference and never accesses any property of the menu item.
private struct FinderSender: @unchecked Sendable {
    let item: NSMenuItem
}

@Test @MainActor func finderActionAcceptsBackgroundAndMainThreadCallbacks() async throws {
    _ = NSApplication.shared
    let finder = PimTapFinderSync(controller: { TestFinderContext() })
    let item = FinderCallbackItem(title: "", action: nil, keyEquivalent: "")
    var reads = 0
    item.record = { reads += 1 }
    let sender = FinderSender(item: item)
    let queue = DispatchQueue(label: "org.pimtap.tests.finder-callback")
    for step in 1...4 {
        let menu = try #require(finder.menu(for: .contextualMenuForItems))
        let command = try #require(menu.items.first?.submenu?.items.first)
        let action = try #require(command.action)
        #expect(command.target === finder)
        let before = reads
        if step.isMultiple(of: 2) {
            _ = finder.perform(action, with: sender.item)
        } else {
            await withCheckedContinuation { done in
                queue.async {
                    dispatchPrecondition(condition: .notOnQueue(.main))
                    _ = finder.perform(action, with: sender.item)
                    done.resume()
                }
            }
        }
        #expect(reads == before + 1)
    }
}
