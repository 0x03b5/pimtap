import AppKit
import FinderSync
import Testing
@testable import PimTapFinder

// A Finder extension running outside Finder has no default controller. A
// multi-selection makes a menu without asking for app icons on headless hosts.
private final class TestFinderController: FIFinderSyncController, @unchecked Sendable {
    override var directoryURLs: Set<URL>! {
        get { [] }
        set {}
    }
    override func targetedURL() -> URL? { URL(fileURLWithPath: "/") }
    override func selectedItemURLs() -> [URL]? {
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
    let controller = TestFinderController()
    let finder = PimTapFinderSync(controller: { controller })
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
