#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    func exercisePower() throws {
        let picker = WakePicker(.four, closed: false, changing: false)
        let dialog = picker.dialog
        try check(picker.selection.segmentCount == 7 && picker.duration == .four, "Seven wake durations")
        dialog.makeFirstResponder(picker.selection)
        try check(dialog.handleKey?(event(124)) == true && picker.duration == .eight, "Right arrow advances duration")
        picker.selection.selectedSegment = 6
        picker.update()
        try check(picker.end.stringValue.contains("∞") && dialog.ok.isEnabled, "Unlimited ordinary wake is available")
        try capture(dialog.surface, "keep-awake")
        picker.lid.performClick(nil)
        try check(!dialog.ok.isEnabled && !picker.reason.stringValue.isEmpty, "Unsigned builds cannot claim lid support")
        try check(dialog.validate?() == false, "Return cannot confirm unavailable lid protection")
        try capture(dialog.surface, "lid-unavailable")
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
        if let view = window.contentView { try capture(view, "keyboard-cleaning") }
    }
}
#endif
