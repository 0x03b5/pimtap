import AppKit
import IOKit.pwr_mgt
import PowerSupport
import ServiceManagement

final class WakeAssertion {
    private let id: IOPMAssertionID
    init?(_ duration: WakeDuration) {
        var value: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            "PimTap" as CFString, nil, nil, nil, Double(duration.seconds),
            kIOPMAssertionTimeoutActionTurnOff as CFString, &value)
        guard result == kIOReturnSuccess else { return nil }
        id = value
    }
    deinit { IOPMAssertionRelease(id) }
}

@MainActor final class LidConnection {
    static let service = SMAppService.daemon(plistName: LidPolicy.name + ".plist")
    static var restriction: String? {
        guard let supported = Bundle.main.object(forInfoDictionaryKey: "PimTapLidHost") as? String,
              LidPolicy.requirement(for: LidPolicy.name) != nil else { return L.text("power.unsupported") }
        guard supported == LidPolicy.hardware else { return L.text("power.unverified") }
        guard LidPolicy.safe else { return L.text("power.unsafe") }
        return nil
    }
    static func requestApproval() -> Bool {
        do {
            if service.status == .notRegistered { try service.register() }
            guard service.status != .notFound else { return false }
            SMAppService.openSystemSettingsLoginItems()
            return true
        } catch { return false }
    }

    private let connection: NSXPCConnection
    private var pending = [UUID: (Bool) -> Void]()
    var lost: (() -> Void)?
    init?() {
        guard let requirement = LidPolicy.requirement(for: LidPolicy.name) else { return nil }
        connection = NSXPCConnection(machServiceName: LidPolicy.name, options: .privileged)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: LidService.self)
        let failed: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.close() } }
        connection.invalidationHandler = failed
        connection.interruptionHandler = failed
        connection.resume()
    }
    func close() {
        let notify = lost
        lost = nil
        connection.invalidate()
        let callbacks = pending.values
        pending.removeAll()
        notify?()
        for callback in callbacks { callback(false) }
    }
    enum Request { case apply(WakeDuration), renew, restore }
    func send(_ request: Request, completion: @escaping (Bool) -> Void) {
        let id = UUID()
        pending[id] = completion
        let reply: @Sendable (Bool) -> Void = { [weak self] ok in
            Task { @MainActor in self?.pending.removeValue(forKey: id)?(ok) }
        }
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in reply(false) }) as? LidService else {
            reply(false); return
        }
        switch request {
        case .apply(let duration): proxy.apply(hours: duration.rawValue, reply: reply)
        case .restore: proxy.restore(reply: reply)
        case .renew: proxy.renew(reply: reply)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if self?.pending[id] != nil { self?.close() }
        }
    }
}

@MainActor final class WakePicker {
    let dialog: Dialog
    let selection: SettingsChoices
    let lid = PreferenceSwitch()
    let reason = Style.paragraph(size: 12.5, color: Style.panelNote)
    let end = Style.label(color: Style.panelNote)
    // Use the same scalable cup artwork as the approved design.
    static let badge: NSImage? = {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
          <path fill="none" stroke="white" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"
            d="M3 9h14v6a5 5 0 0 1-5 5H8a5 5 0 0 1-5-5ZM17 10h2a3 3 0 0 1 0 6h-2M6 2v3m4-3v3m4-3v3"/>
        </svg>
        """
        return NSImage(data: Data(svg.utf8)) ?? Style.icon("cup.and.saucer", size: 21)
    }()
    private let submit: String
    var duration: WakeDuration { WakeDuration.allCases[selection.selectedSegment] }
    var selectedButton: Button { selection.options[selection.selectedSegment] }
    var closed: Bool { lid.state == .on }

    init(_ time: WakeDuration, closed: Bool, previousEnd: String? = nil) {
        let title = L.text(previousEnd == nil ? "power.wake" : "power.editTitle")
        submit = L.text(previousEnd == nil ? "power.start" : "power.change")
        dialog = Dialog(title, size: NSSize(width: 470, height: 298), confirm: submit, floating: true)
        dialog.cancel.title = L.text("power.cancel")
        let detail = previousEnd.map { L.text("power.replaceHint", $0) } ?? L.text("power.pickerHint")
        dialog.addHeading(image: Self.badge, detail: detail, height: 34)
        let options = WakeDuration.allCases.map { time in
            time == .unlimited ? "∞" : L.text("power.shortHours", time.rawValue.formatted(.number.locale(L.locale)))
        }
        selection = SettingsChoices(options, layout: .segments, name: L.text("power.duration"))
        selection.selectedSegment = WakeDuration.allCases.firstIndex(of: time) ?? 1
        for (choice, value) in zip(selection.options, WakeDuration.allCases) {
            choice.font = .systemFont(ofSize: value == .unlimited ? 21 : 14, weight: .medium)
            choice.toolTip = value == .unlimited ? L.text("power.unlimited") : value.label
            choice.setAccessibilityLabel(choice.toolTip)
        }
        let lidTitle = Style.label(L.text("power.lidOption"), size: 14, weight: .semibold)
        lid.setAccessibilityLabel(lidTitle.stringValue)
        lid.controlSize = .small
        lid.state = closed ? .on : .off
        let clock = NSImageView()
        clock.image = Style.icon("clock", size: 13, weight: .regular)
        clock.contentTintColor = Style.panelNote
        clock.setAccessibilityElement(false)
        dialog.surface.install(selection, lidTitle, lid, reason, clock, end)
        selection.place(22, 89, 426, 40)
        lidTitle.place(20, 148, 360, 21)
        lid.position(right: 448, y: 144)
        reason.place(20, 174, 430, 48)
        clock.place(22, 252, 15, 16)
        selection.change = { [weak self] index in
            self?.update(time: WakeDuration.allCases[index])
            return true
        }
        lid.changed = { [weak self] _ in self?.update(); return true }
        dialog.validate = { [weak dialog] in dialog?.ok.isEnabled == true }
        dialog.handleKey = { [weak self] event in self?.handle(event) ?? false }
        update()
    }

    private func handle(_ event: NSEvent) -> Bool {
        let key = event.keyCode
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard mods.isEmpty || (key == 48 && mods == .shift) else { return false }
        let focus = dialog.firstResponder
        if key == 123 || key == 124 {
            if focus === selectedButton { selection.move(key == 123 ? -1 : 1) }
            else { dialog.makeFirstResponder(key == 124 && dialog.ok.isEnabled ? dialog.ok : dialog.cancel) }
            return true
        }
        if [48, 125, 126].contains(key) {
            let controls: [NSControl] = [selectedButton, lid, dialog.cancel] + (dialog.ok.isEnabled ? [dialog.ok] : [])
            let index = controls.firstIndex { $0 === focus } ?? 0
            let delta = key == 126 || mods == .shift ? -1 : 1
            dialog.makeFirstResponder(controls[(index + delta + controls.count) % controls.count])
            return true
        }
        if focus === lid, [36, 76, 49].contains(key) {
            if !event.isARepeat { lid.performClick(nil) }
            return true
        }
        if focus === selectedButton, [36, 76].contains(key) {
            if !event.isARepeat && dialog.ok.isEnabled { dialog.end(true) }
            return true
        }
        return false
    }

    func update(time: WakeDuration? = nil) {
        let failure = closed ? LidConnection.restriction : nil
        let approval = closed && failure == nil && LidConnection.service.status != .enabled
        reason.stringValue = failure ?? L.text(approval ? "power.approval" : closed ? "power.lidWarning" : "power.openOnly")
        lid.setAccessibilityHelp(reason.stringValue)
        end.stringValue = (time ?? duration).endLabel()
        dialog.ok.title = approval ? L.text("power.authorize") : submit
        dialog.ok.isEnabled = failure == nil
        dialog.layoutFloatingActions()
        end.place(43, 250, dialog.cancel.frame.minX - 51, 20)
        if !dialog.ok.isEnabled && dialog.firstResponder === dialog.ok {
            dialog.makeFirstResponder(dialog.cancel)
        }
    }
}
