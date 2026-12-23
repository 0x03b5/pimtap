import AppKit
import Carbon.HIToolbox
import PowerSupport

@MainActor final class PowerController: NSObject {
    weak var launcher: PimTapController?
    var changed: (() -> Void)?
    private var assertion: WakeAssertion?
    private var duration: WakeDuration?
    private var deadline: ContinuousClock.Instant?
    private var lid: LidConnection?
    private var transition = false
    private var cancelTransition = false
    private var activity: NSObjectProtocol?
    private var standalone: Dialog?
    private var nextRenewal = ContinuousClock.now
    private var clock: Timer?
    private var preparing: Task<Void, Never>?
    private var display: Process?
    private var filter: KeyboardCleaning?
    private var panel: CleaningPanel?
    private var receipt: NSPanel?
    private weak var wakeItem: NSMenuItem?
    private weak var endItem: NSMenuItem?
    private var shuttingDown = false
    private let recoveryKey = "PimTapLidRecoveryPending"
    private var needsRecovery: Bool {
        get { UserDefaults.standard.bool(forKey: recoveryKey) }
        set { UserDefaults.standard.set(newValue, forKey: recoveryKey) }
    }
    var blockingKeys: Bool { filter != nil }
    private var cleaning: Bool { preparing != nil || filter != nil || display != nil }

    func observe() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(pause), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(pause),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(tick), name: NSWorkspace.didWakeNotification, object: nil)
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateEndTime), name: name, object: nil)
        }
    }
    @objc private func updateEndTime() { wakeItem?.badge = NSMenuItemBadge(string: endLabel) }
    @objc private func reposition() {
        if NSScreen.screens.isEmpty { endCleaning() }
        else { panel?.position() }
    }
    @objc private func pause(_ note: Notification) {
        preparing?.cancel()
        preparing = nil
        receipt?.orderOut(nil)
        standalone?.end(false)
        endCleaning()
        if note.name == NSWorkspace.sessionDidResignActiveNotification, lid != nil {
            if transition { cancelTransition = true }
            else { stopWake() }
        }
    }
    func shutdown() {
        shuttingDown = true
        standalone?.end(false)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        preparing?.cancel()
        endCleaning()
        clock?.invalidate()
        assertion = nil
        // Disconnect also releases the daemon lease if the app cannot wait for a reply.
        lid?.lost = nil
        lid?.close()
        lid = nil
    }
    private func refresh() {
        guard !shuttingDown else { return }
        if lid != nil || filter != nil {
            if activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                 reason: "PimTap")
            }
        } else if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        if filter != nil || duration != nil {
            if clock == nil {
                let timer = Timer(timeInterval: 0.5, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
                RunLoop.main.add(timer, forMode: .common)
                clock = timer
            }
        } else { clock?.invalidate(); clock = nil }
        changed?()
    }
    private func remaining(_ date: ContinuousClock.Instant) -> Int {
        let time = ContinuousClock.now.duration(to: date).components
        return max(0, Int(time.seconds) + (time.attoseconds > 0 ? 1 : 0))
    }
    private var timeLeft: String {
        guard let end = filter?.deadline else { return L.text("power.preparing") }
        let seconds = remaining(end)
        return String(format: "%02d:%02d", locale: L.locale, seconds / 60, seconds % 60)
    }
    private var endLabel: String {
        duration?.endLabel(after: deadline.map { Double(remaining($0)) }) ?? ""
    }
    @objc private func tick() {
        if let end = filter?.deadline {
            if end <= .now { endCleaning() }
            else {
                let time = timeLeft
                panel?.clockLabel.stringValue = L.text("power.cleaning", time)
                endItem?.badge = NSMenuItemBadge(string: time)
            }
        }
        guard !transition else { return }
        if let deadline, deadline <= .now { stopWake(); return }
        if let lid, nextRenewal <= .now {
            nextRenewal = .now + .seconds(10)
            lid.send(.renew) { [weak self, weak lid] ok in
                guard let self, let lid, self.lid === lid, !transition else { return }
                if !ok { stopWake(); report("power.lidLost") }
            }
        }
    }

    func addActiveItems(to menu: NSMenu) {
        if filter != nil {
            let item = MenuItem(L.text("power.endKeyboard"), icon: "stop.circle", hint: timeLeft) { [weak self] in self?.endCleaning() }
            endItem = item
            menu.addItem(item)
        }
        if transition { menu.addItem(.sectionHeader(title: L.text("power.checking"))) }
        else if needsRecovery && lid == nil {
            menu.addItem(MenuItem(L.text("power.recover"), icon: "exclamationmark.triangle") { [weak self] in self?.recover() })
        }
        if duration != nil && !transition {
            let item = MenuItem(L.text(lid == nil ? "power.stop" : "power.stopLid"), icon: "stop.circle", hint: endLabel) { [weak self] in self?.run(.stop) }
            wakeItem = item
            menu.addItem(item)
        }
    }
    func addCommands(to menu: NSMenu, perform: @escaping (PowerCommand) -> Void) {
        if !transition {
            menu.addItem(MenuItem(L.text(duration == nil ? "power.picker" : "power.edit"), icon: "cup.and.saucer", hint: "wake") {
                perform(.wake(nil, lid: false))
            })
        }
        let item = NSMenuItem(title: L.text("power.clean"), action: nil, keyEquivalent: "")
        item.image = Style.icon("sparkles", size: 13)
        let submenu = NSMenu(title: item.title)
        if cleaning { submenu.addItem(.sectionHeader(title: L.text("power.busy"))) }
        else {
            for command in [PowerCommand.display, .keyboard] {
                submenu.addItem(MenuItem(command.title, icon: command.symbol, hint: command.id) { perform(command) })
            }
        }
        item.submenu = submenu
        menu.addItem(item)
    }
    func run(_ command: PowerCommand) {
        guard !shuttingDown else { return }
        if let standalone { standalone.makeKeyAndOrderFront(nil); return }
        if let dialog = launcher?.openDialog { dialog.makeKeyAndOrderFront(nil); return }
        if command != .stop && launcher?.field.isComposing == true { return }
        receipt?.orderOut(nil)
        switch command {
        case .invalid: break
        case .wake(let time, let closed):
            guard !transition else { report("power.checking"); return }
            if let time, !closed, duration == nil { start(time, closed: false); return }
            let picker = WakePicker(time ?? duration ?? .two, closed: closed || (time == nil && lid != nil), previousEnd: duration == nil ? nil : endLabel)
            present(picker.dialog, responder: picker.selectedButton) { [weak self] accepted in
                guard let self, accepted else { return }
                if picker.closed && LidConnection.restriction == nil && LidConnection.service.status != .enabled {
                    report(LidConnection.requestApproval() ? "power.approval" : "power.registrationFailed")
                    return
                }
                confirmIfNeeded(removing: !picker.closed) { [weak self] in self?.start(picker.duration, closed: picker.closed) }
            }
        case .stop:
            guard duration != nil else { report("power.inactive"); return }
            confirmIfNeeded(removing: true) { [weak self] in self?.stopWake(); self?.launcher?.dismiss(restore: true) }
        case .display, .keyboard:
            guard !cleaning else { report("power.busy"); return }
            if command == .keyboard && !AXIsProcessTrusted() {
                alert("power.permission", button: "power.settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
                return
            }
            launcher?.dismiss(restore: true)
            prepare(command)
        }
    }
    private func confirmIfNeeded(removing: Bool, action: @escaping () -> Void) {
        guard !transition else { return }
        if removing && lid != nil { alert("power.disconnect", button: "power.proceed", action: action) }
        else { action() }
    }
    private func present(_ dialog: Dialog, responder: NSResponder? = nil, completion: @escaping (Bool) -> Void) {
        if let launcher, launcher.hasSession {
            launcher.present(dialog, responder: responder, completion: completion)
            return
        }
        standalone = dialog
        dialog.completion = { [weak self] result in
            self?.standalone = nil
            completion(result)
        }
        dialog.center()
        dialog.makeKeyAndOrderFront(nil)
        dialog.makeFirstResponder(responder ?? dialog.cancel)
    }
    private func alert(_ message: String, button: String, action: @escaping () -> Void) {
        let permission = message == "power.permission"
        let title = L.text(permission ? "power.keyboard" : "power.disconnectTitle")
        let detailHeight: CGFloat = permission ? 80 : 40
        let dialog = Dialog(title, size: NSSize(width: 470, height: 138 + detailHeight), confirm: L.text(button), floating: true)
        dialog.addHeading(image: permission ? Style.icon("keyboard", size: 20) : WakePicker.badge,
                          detail: L.text(message), height: detailHeight)
        dialog.routeReview()
        present(dialog) { accepted in if accepted { action() } }
    }
    private func report(_ key: String) {
        guard !shuttingDown else { return }
        showReceipt(L.text(key))
    }
    private func showReceipt(_ text: String) {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let label = Style.paragraph(text, size: 14, weight: .semibold, color: .labelColor)
        let width = min(area.width - 32, min(460, ceil(label.intrinsicContentSize.width) + 40))
        let size = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width - 20, height: 500))
        let height = max(48, ceil(size?.height ?? 22) + 26)
        let frame = NSRect(x: area.midX - width / 2, y: area.maxY - height - 32, width: width, height: height)
        let window = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        label.alignment = .center
        window.contentView?.addSubview(label)
        label.place(10, 13, width - 20, height - 26)
        receipt?.orderOut(nil)
        receipt = window
        window.orderFrontRegardless()
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        Task { [weak self, weak window] in
            try? await Task.sleep(for: .seconds(height > 48 ? 8 : 3))
            guard let self, let window, receipt === window else { return }
            window.orderOut(nil)
            receipt = nil
        }
    }
    private func start(_ time: WakeDuration, closed: Bool) {
        guard !transition, !shuttingDown else { return }
        if closed, let reason = LidConnection.restriction { showReceipt(reason); return }
        guard let next = WakeAssertion(time) else { report("power.wakeFailed"); return }
        let session = launcher?.sessionID
        let end: ContinuousClock.Instant? = time == .unlimited ? nil : .now + .seconds(time.seconds)
        let commit = { [weak self] in
            guard let self, !shuttingDown else { return }
            assertion = next
            duration = time
            deadline = end
            nextRenewal = .now + .seconds(10)
            refresh()
            if session == launcher?.sessionID { launcher?.dismiss(restore: true) }
            showReceipt(L.text(closed ? "power.lidDuration" : "power.wakeDuration", endLabel))
        }
        if closed {
            guard !needsRecovery || lid != nil else { report("power.recoveryHint"); return }
            guard LidConnection.service.status == .enabled, let client = lid ?? LidConnection() else { report("power.approval"); return }
            let modifying = lid != nil
            lid = client
            needsRecovery = true
            transition = true
            refresh()
            showReceipt(L.text("power.checking"))
            client.lost = { [weak self] in self?.lostConnection() }
            client.send(.apply(time)) { [weak self, weak client] ok in
                guard let self, let client, self.lid === client else { return }
                transition = false
                if cancelTransition { cancelTransition = false; stopWake(); return }
                if ok { commit(); return }
                if !modifying { stopWake(keepingOrdinary: true) }
                report("power.lidFailed")
            }
        } else if lid != nil { stopWake(then: commit) }
        else { commit() }
    }
    private func lostConnection() {
        cancelTransition = false
        lid = nil
        transition = false
        assertion = nil
        duration = nil
        deadline = nil
        refresh()
        report("power.recoveryHint")
    }
    private func recover() {
        guard !transition, lid == nil, let client = LidConnection() else { report("power.recoveryHint"); return }
        lid = client
        stopWake()
    }
    private func stopWake(keepingOrdinary: Bool = false, then completion: (() -> Void)? = nil) {
        guard !transition else { return }
        if !keepingOrdinary && completion == nil {
            assertion = nil
            duration = nil
            deadline = nil
        }
        guard let client = lid else { refresh(); completion?(); return }
        transition = true
        refresh()
        client.send(.restore) { [weak self, weak client] ok in
            guard let self, let client, self.lid === client else { return }
            self.lid = nil
            client.lost = nil
            client.close()
            transition = false
            needsRecovery = !ok
            refresh()
            if !cancelTransition { completion?() }
            cancelTransition = false
            if !ok { report("power.recoveryHint") }
        }
    }

    private func prepare(_ command: PowerCommand) {
        preparing = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(400))
                for _ in 0..<30 where !Self.released {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try Task.checkCancellation()
            } catch { return }
            guard let self else { return }
            preparing = nil
            guard Self.released else { refresh(); report("power.release"); return }
            if command == .keyboard { cleanKeyboard() } else { sleepDisplay() }
        }
        refresh()
    }
    private static var released: Bool {
        let mods = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
        return mods.isEmpty && NSEvent.pressedMouseButtons == 0 &&
            ![36,76].contains { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
    }
    private func sleepDisplay() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.terminationHandler = { [weak self] task in
            Task { @MainActor in
                guard let self, self.display === task else { return }
                self.display = nil
                self.refresh()
                if task.terminationStatus != 0 { self.report("power.displayFailed") }
            }
        }
        display = process
        do { try process.run() } catch { display = nil; refresh(); report("power.displayFailed"); return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, display === process, process.isRunning else { return }
            process.terminate()
            display = nil
            refresh()
            report("power.displayFailed")
        }
    }
    private func cleanKeyboard() {
        guard !IsSecureEventInputEnabled(), AXIsProcessTrusted(), !NSScreen.screens.isEmpty else { refresh(); report("power.keyFailed"); return }
        let worker = KeyboardCleaning(), window = CleaningPanel()
        filter = worker
        panel = window
        window.stop = { [weak self] in self?.endCleaning() }
        window.clockLabel.stringValue = L.text("power.preparing")
        window.position()
        window.orderFrontRegardless()
        refresh()
        worker.start(ready: { [weak self, weak worker] in
            guard let self, let worker, filter === worker else { return }
            tick()
        }, finished: { [weak self, weak worker] in
            guard let self, let worker, filter === worker else { return }
            let expired = worker.deadline.map { $0 <= .now } ?? false
            endCleaning()
            if !expired { report("power.keyFailed") }
        })
    }
    private func endCleaning() {
        filter?.stop()
        filter = nil
        panel?.orderOut(nil)
        panel = nil
        refresh()
    }
}
