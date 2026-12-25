import AppKit
import Testing
@testable import PimTapFinder

private func checkpoint(_ phase: String) {
    FileHandle.standardError.write(Data(("Finder callback · " + phase + "\n").utf8))
}

// Use a multi-selection to avoid asking for app icons on headless hosts.
private struct TestFinderContext: FinderMenuContext {
    func targetedURL() -> URL? { checkpoint("target"); return URL(fileURLWithPath: "/") }
    func selectedItemURLs() -> [URL]? {
        checkpoint("selection")
        return [URL(fileURLWithPath: "/System"), URL(fileURLWithPath: "/Library")]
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
    checkpoint("initialize AppKit")
    _ = NSApplication.shared
    var reads = 0
    let context: @MainActor @Sendable () -> TestFinderContext = {
        checkpoint("read context")
        reads += 1
        return TestFinderContext()
    }
    checkpoint("create principal")
    let finder = PimTapFinderSync(controller: { MainActor.assumeIsolated { context() } })
    checkpoint("principal ready")
    let queue = DispatchQueue(label: "org.pimtap.tests.finder-callback")
    for step in 1...4 {
        checkpoint("request menu")
        let menu = try #require(finder.menu(for: .contextualMenuForItems))
        checkpoint("read menu")
        let command = try #require(menu.items.first?.submenu?.items.first)
        checkpoint("read action")
        let selector = try #require(command.action)
        try #require(command.target === finder && selector == NSSelectorFromString("chosen:"))
        checkpoint("verify selector")
        let method = try #require(class_getInstanceMethod(PimTapFinderSync.self, selector))
        let encoding = try #require(method_getTypeEncoding(method))
        try #require(method_getNumberOfArguments(method) == 3 && String(cString: encoding).hasPrefix("v"))
        let action = unsafeBitCast(method_getImplementation(method), to: FinderSender.Action.self)
        // A stale tag exercises the entry point without touching the clipboard.
        checkpoint("create sender")
        let item = NSMenuItem(title: command.title, action: selector, keyEquivalent: "")
        item.tag = -1
        let sender = FinderSender(item: item, action: action, selector: selector)
        checkpoint("dispatch")
        let before = reads
        if step.isMultiple(of: 2) {
            sender.send(to: finder)
        } else {
            await withCheckedContinuation { done in
                queue.async {
                    checkpoint("background delivery")
                    dispatchPrecondition(condition: .notOnQueue(.main))
                    sender.send(to: finder)
                    checkpoint("background returned")
                    done.resume()
                }
            }
        }
        checkpoint("check count")
        #expect(reads == before + 1)
    }
}
