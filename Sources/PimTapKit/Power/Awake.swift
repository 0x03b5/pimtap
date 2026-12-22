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

@MainActor final class WakePicker: NSObject {
    let dialog: Dialog
    let selection: NSSegmentedControl
    let lid: Check
    let reason: NSTextField
    let end: NSTextField
    var duration: WakeDuration { WakeDuration.allCases[selection.selectedSegment] }
    var closed: Bool { lid.state == .on }
    let submit: String

    init(_ time: WakeDuration, closed: Bool, changing: Bool) {
        submit = L.text(changing ? "power.change" : "power.start")
        dialog = Dialog(L.text("power.wake"), size: NSSize(width: 486, height: 268), confirm: submit)
        dialog.cancel.title = L.text("power.cancel")
        dialog.cancel.setAccessibilityLabel(dialog.cancel.title)
        _ = dialog.note(L.text(changing ? "power.replaceHint" : "power.wakeHint"), y: 15, height: 38, size: 14, title: true)
        selection = NSSegmentedControl(labels: WakeDuration.allCases.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
        selection.setAccessibilityLabel(L.text("power.duration"))
        selection.selectedSegment = WakeDuration.allCases.firstIndex(of: time) ?? 1
        selection.segmentDistribution = .fillEqually
        selection.setToolTip(L.text("power.unlimited"), forSegment: selection.segmentCount - 1)
        lid = Check(L.text("power.lidOption"), value: closed) { _ in }
        dialog.surface.install(selection, lid)
        selection.place(18, 54, 450, 34)
        lid.place(21, 97, 440, 24)
        reason = dialog.note("", y: 127, height: 80)
        end = dialog.note("", y: 221, height: 36)
        end.place(22, 217, 226, 40)
        super.init()
        selection.target = self
        selection.action = #selector(update)
        lid.change = { [weak self] _ in self?.update() }
        dialog.validate = { [weak self] in self?.dialog.ok.isEnabled == true }
        dialog.routeReview([lid])
        let route = dialog.handleKey
        dialog.handleKey = { [weak self] event in
            guard let self else { return false }
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if dialog.firstResponder === selection, mods.isEmpty, [123,124].contains(event.keyCode) {
                let count = selection.segmentCount
                selection.selectedSegment = (selection.selectedSegment + (event.keyCode == 123 ? -1 : 1) + count) % count
                update()
                return true
            }
            if (event.keyCode == 48 && (mods.isEmpty || mods == .shift)) ||
                ([125,126].contains(event.keyCode) && mods.isEmpty) {
                let controls: [NSControl] = [selection, lid, dialog.cancel] + (dialog.ok.isEnabled ? [dialog.ok] : [])
                let i = controls.firstIndex { dialog.firstResponder === $0 } ?? 0
                dialog.makeFirstResponder(controls[(i + (mods == .shift || event.keyCode == 126 ? -1 : 1) + controls.count) % controls.count])
                return true
            }
            if [36,76].contains(event.keyCode), dialog.firstResponder === selection, mods.isEmpty {
                if !event.isARepeat && dialog.ok.isEnabled { dialog.end(true) }
                return true
            }
            return route?(event) ?? false
        }
        update()
    }
    @objc func update() {
        let failure = closed ? LidConnection.restriction : nil
        let approval = closed && failure == nil && LidConnection.service.status != .enabled
        reason.stringValue = failure ?? L.text(approval ? "power.approval" : closed ? "power.lidWarning" : "power.openOnly")
        reason.toolTip = reason.stringValue
        end.stringValue = duration.endLabel()
        dialog.ok.title = approval ? L.text("power.authorize") : submit
        dialog.ok.setAccessibilityLabel(dialog.ok.title)
        dialog.ok.isEnabled = failure == nil
        if !dialog.ok.isEnabled && dialog.firstResponder === dialog.ok {
            dialog.makeFirstResponder(dialog.cancel)
        }
    }
}
