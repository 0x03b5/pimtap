#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    // Use a temporary system status item. No pointer movement or global input injection.
    func exerciseMenuRabbit(in product: URL) async throws {
        guard let bundle = Bundle(url: product), let icon = Style.menuIcon(in: bundle) else {
            throw SmokeFailure("missing menu rabbit in package")
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { throw SmokeFailure("no status button") }
        var reduced = false
        let rabbit = MenuRabbit(item: item, image: icon, reduceMotion: { reduced })
        defer { rabbit.detach() }
        let menu = NSMenu(title: "PimTap")
        item.menu = menu
        button.setAccessibilityLabel("PimTap")
        let original = button.bounds
        guard let area = button.trackingAreas.first(where: { $0.owner as? MenuRabbit === rabbit }),
              let target = area.owner as? NSObject else { throw SmokeFailure("no hover tracking area") }
        try check(area.options.isSuperset(of: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited]),
                  "hover remains active with another app in front")
        func send(_ type: NSEvent.EventType) throws {
            let selector = type == .mouseEntered ? #selector(NSResponder.mouseEntered(with:)) : #selector(NSResponder.mouseExited(with:))
            guard target.responds(to: selector), let message = NSEvent.enterExitEvent(with: type, location: .zero,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: button.window?.windowNumber ?? 0,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) else {
                throw SmokeFailure("AppKit mouse tracking selector")
            }
            target.perform(selector, with: message)
        }
        try send(.mouseEntered)
        try send(.mouseExited)
        try await Task.sleep(for: .milliseconds(100))
        try check(button.image === icon, "passing over the menu bar cancels the pending hop")
        try send(.mouseEntered)
        try await eventually("mouse entry starts a template animation") { button.image !== icon && button.image?.isTemplate == true }
        let first = button.image
        try await eventually("rabbit advances through distinct frames") { button.image !== first && button.image !== icon }
        try check(button.bounds == original && item.menu === menu && button.accessibilityLabel() == "PimTap" &&
                  button.trackingAreas.contains(area), "animation preserves the menu, tracking area, hit target and label")
        try await eventually("one hop returns to the original vector template") { button.image === icon }
        try send(.mouseEntered)
        try await Task.sleep(for: .milliseconds(120))
        try check(button.image === icon, "continued hover does not loop")
        try send(.mouseExited)
        try send(.mouseEntered)
        try await eventually("re-entry starts another hop") { button.image !== icon }
        try send(.mouseExited)
        try check(button.image === icon, "leaving restores the icon immediately")
        try send(.mouseEntered)
        try await eventually("rapid exit and re-entry keeps the new hop") { button.image !== icon }
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        try send(.mouseEntered)
        try await Task.sleep(for: .milliseconds(100))
        try check(button.image === icon, "opening the menu cancels motion until it closes")
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        try send(.mouseEntered)
        try await eventually("hover recovers after menu tracking") { button.image !== icon }
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        let replacement = NSMenu(title: "PimTap")
        item.menu = replacement
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        try send(.mouseEntered)
        try await eventually("closing a replaced menu unblocks the next hover") { button.image !== icon }
        reduced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        try check(button.image === icon, "Reduce Motion takes effect during a hop")
        try send(.mouseExited)
        try send(.mouseEntered)
        try await Task.sleep(for: .milliseconds(120))
        try check(button.image === icon, "Reduce Motion leaves the original icon alone")
        reduced = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        try await Task.sleep(for: .milliseconds(100))
        try check(button.image === icon, "changing motion preferences does not replay a previous hover")
        rabbit.detach()
        try check(!button.trackingAreas.contains(area) && item.menu === replacement, "detaching removes only the hover tracker")
    }
}
#endif
