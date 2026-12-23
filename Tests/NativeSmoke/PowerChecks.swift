#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    func exercisePower() throws {
        let picker = WakePicker(.two, closed: false)
        let dialog = picker.dialog
        dialog.appearance = NSAppearance(named: .aqua)
        dialog.surface.layoutSubtreeIfNeeded()
        let surface = dialog.surface
        try check(!dialog.styleMask.contains(.titled) && dialog.contentView is NSVisualEffectView &&
                  surface.bounds.size == NSSize(width: 470, height: 298) && surface.subviews.contains { $0 is DialogBadge },
                  "Wake picker has a borderless material panel and a heading badge")
        try check(picker.selection.frame == NSRect(x: 22, y: 89, width: 426, height: 40) &&
                  picker.selection.options.allSatisfy { $0.bounds.height == 34 && $0.bounds.width >= 58 } &&
                  picker.lid.frame.maxX.rounded() == picker.selection.frame.maxX && picker.lid.frame.minY > picker.selection.frame.maxY,
                  "Equal duration targets and right-aligned lid switch")
        guard let separator = surface.subviews.first(where: { $0 is Line }) else { throw SmokeFailure("Missing action divider") }
        try check(picker.reason.frame.maxY < separator.frame.minY && separator.frame.maxY < dialog.ok.frame.minY &&
                  dialog.ok.prominent && dialog.ok.frame.maxX == picker.selection.frame.maxX && picker.end.frame.maxX < dialog.cancel.frame.minX,
                  "Wake status and primary action have a separate footer")
        try check(picker.selection.options.count == 7 && picker.duration == .two, "Seven wake durations")
        dialog.makeFirstResponder(picker.selectedButton)
        try check(dialog.firstResponder === picker.selectedButton && picker.selection.options.allSatisfy { $0.focusRingType == .none },
                  "All wake durations keep their own selection without a second system focus ring")
        try capture(dialog.surface, "keep-awake")
        dialog.appearance = NSAppearance(named: .darkAqua)
        try capture(dialog.surface, "keep-awake-dark")
        dialog.appearance = NSAppearance(named: .aqua)
        try check(dialog.handleKey?(event(124)) == true && picker.duration == .four && dialog.firstResponder === picker.selectedButton, "Arrow keeps the duration focused")
        try check(dialog.handleKey?(event(124)) == true && picker.duration == .eight, "Right arrow advances duration")
        picker.selection.options[6].performClick(nil)
        try check(picker.end.stringValue.contains("∞") && dialog.ok.isEnabled, "Unlimited ordinary wake is available")
        try capture(dialog.surface, "keep-awake-unlimited")
        dialog.makeFirstResponder(picker.selectedButton)
        try check(dialog.intercept?(event(48)) == true && dialog.firstResponder === picker.lid,
                  "Tab skips unselected durations and reaches the switch")
        try check(dialog.intercept?(event(48, flags: .shift)) == true && dialog.firstResponder === picker.selectedButton &&
                  picker.selectedButton.focusRingType == .none && picker.duration == .unlimited,
                  "Shift-Tab restores the selected duration without adding a system ring")
        _ = dialog.intercept?(event(48))
        try check(dialog.intercept?(event(36)) == true && picker.closed, "Return toggles the lid switch")
        try check(!dialog.ok.isEnabled && !picker.reason.stringValue.isEmpty, "Unsigned builds cannot claim lid support")
        try check(dialog.validate?() == false, "Return cannot confirm unavailable lid protection")
        try check(dialog.intercept?(event(48)) == true && dialog.firstResponder === dialog.cancel &&
                  dialog.intercept?(event(48)) == true && dialog.firstResponder === picker.selectedButton,
                  "Tab skips the disabled action")
        var accepted: Bool?
        dialog.completion = { accepted = $0 }
        _ = dialog.intercept?(event(36))
        try check(accepted == nil, "Disabled lid mode ignores Return")
        _ = dialog.intercept?(event(53))
        try check(accepted == false, "Escape cancels the borderless picker")
        let edit = WakePicker(.day, closed: true, previousEnd: WakeDuration.two.endLabel())
        try capture(edit.dialog.surface, "lid-unavailable")
        // Measure the signed-build warning without granting lid protection in the test process.
        let note = edit.reason
        note.stringValue = L.text("power.lidWarning")
        let size = note.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: note.frame.width, height: 500))
        try check((size?.height ?? 500) <= note.frame.height && note.frame.maxY + 6 <= separator.frame.minY,
                  "The full lid warning fits above the action divider")
        edit.update()
        edit.lid.performClick(nil)
        try check(!edit.closed && edit.dialog.ok.isEnabled && edit.dialog.ok.title == L.text("power.change"),
                  "Returning to ordinary wake restores the change action")
        edit.dialog.completion = { accepted = $0 }
        edit.dialog.makeFirstResponder(edit.selectedButton)
        _ = edit.dialog.intercept?(event(36))
        try check(accepted == true, "Return confirms a valid focused duration")
        let controller = PowerController(), menu = NSMenu()
        var submitted: PowerCommand?
        controller.addCommands(to: menu) { submitted = $0 }
        let clean = menu.items.last?.submenu
        try check(clean?.items.count == 2 && clean?.items.first?.badge != nil, "Cleaning submenu and command hints")
        (clean?.items.last as? MenuItem)?.handler()
        try check(submitted == .keyboard, "Cleaning selects the keyboard command without installing a tap")
        let window = CleaningPanel()
        window.clockLabel.stringValue = L.text("power.cleaning", "04:59")
        var ended = false
        window.stop = { ended = true }
        window.end.performClick(nil)
        try check(ended && !window.canBecomeKey, "Floating stop control works without keyboard focus")
        try capture(window.surface, "keyboard-cleaning")
    }
}
#endif
