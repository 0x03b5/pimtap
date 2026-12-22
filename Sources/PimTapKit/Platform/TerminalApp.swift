import AppKit
import Carbon
import Security

enum TerminalApp: String, CaseIterable, Codable, Sendable {
    case system = "系统终端", ghostty = "Ghostty"

    var displayName: String {
        switch self {
        case .system: L.text("terminalApp.terminal")
        case .ghostty: "Ghostty"
        }
    }

    enum Failure: String, Error {
        case unavailable = "终端不可用，请在终端设置中重新选择。"
        case denied = "请在系统设置 → 隐私与安全性 → 自动化中允许 PimTap 控制终端。"
        case delivery = "无法确认命令是否送达，请先检查终端窗口。"

        var displayName: String {
            switch self {
            case .unavailable: L.text("terminalApp.terminalUnavailableChooseAnotherIn")
            case .denied: L.text("terminalApp.inSystemSettingsPrivacySecurity")
            case .delivery: L.text("terminalApp.deliveryUncertainCheckYourTerminal")
            }
        }
    }

    var bundleID: String { self == .system ? "com.apple.Terminal" : "com.mitchellh.ghostty" }

    @MainActor var installedURL: URL? {
        if self == .system { return URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app") }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    // A bundle ID alone can resolve to an unrelated copy registered with Launch Services.
    func trusted(_ url: URL) -> Bool {
        let signer = self == .system ? "anchor apple" : "anchor apple generic and certificate leaf[subject.OU] = \"24VZTF6M5V\""
        let rule = "identifier \"\(bundleID)\" and \(signer)"
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    @MainActor func run(_ command: String) async throws {
        guard TerminalCommand.valid(command), let url = installedURL,
              await Task.detached(priority: .userInitiated, operation: { trusted(url) }).value else { throw Failure.unavailable }
        try Task.checkCancellation()
        let app: NSRunningApplication
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: {
            !$0.isTerminated && $0.bundleURL?.path == url.path
        }) {
            app = running
        } else {
            // The macOS 15 SDK's async overload sends OpenConfiguration across
            // isolation boundaries. Keep it on the main actor and return only a PID.
            let launchedPID: pid_t = try await withCheckedThrowingContinuation { continuation in
                NSWorkspace.shared.openApplication(at: url, configuration: launchConfiguration()) { launched, error in
                    if let error { continuation.resume(throwing: error) }
                    else if let launched { continuation.resume(returning: launched.processIdentifier) }
                    else { continuation.resume(throwing: Failure.unavailable) }
                }
            }
            guard let launched = NSRunningApplication(processIdentifier: launchedPID) else { throw Failure.unavailable }
            app = launched
        }
        guard !app.isTerminated, app.bundleIdentifier == bundleID, app.bundleURL?.path == url.path else { throw Failure.unavailable }
        let pid = app.processIdentifier
        try Task.checkCancellation()
        let delivery = Task.detached(priority: .userInitiated) {
            let target = NSAppleEventDescriptor(processIdentifier: pid)
            let permission = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
            if permission == errAEEventNotPermitted { throw Failure.denied }
            guard permission == noErr else { throw Failure.unavailable }
            let supportsTabs = self == .system && Self.supportsNewTab(at: url)
            try TerminalEvents(pid: pid).execute(command, in: self, systemTabs: supportsTabs)
        }
        try await withTaskCancellationHandler { try await delivery.value } onCancel: { delivery.cancel() }
        app.activate()
    }

    // The normal open/reopen event may create an untitled window before the
    // command arrives. Launch without opening a document, even in a startup race.
    @MainActor func launchConfiguration() -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        config.activates = false
        config.allowsRunningApplicationSubstitution = false
        config.appleEvent = NSAppleEventDescriptor(eventClass: OSType(kASAppleScriptSuite), eventID: OSType(kASLaunchEvent),
                                                   targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if self == .ghostty { config.arguments = ["--initial-window=false"] }
        return config
    }

    // Older releases of Terminal only expose do script. Check before sending:
    // retrying a failed command could execute it twice.
    static func supportsNewTab(at url: URL) -> Bool {
        let dictionary = url.appendingPathComponent("Contents/Resources/Terminal.sdef")
        return (try? String(contentsOf: dictionary, encoding: .utf8))?.contains("trmxdstb") == true
    }
}

struct TerminalEvents {
    typealias Descriptor = NSAppleEventDescriptor
    typealias Failure = TerminalApp.Failure
    let pid: pid_t
    private let transport: (Descriptor) throws -> Descriptor

    init(pid: pid_t, transport: @escaping (Descriptor) throws -> Descriptor = {
        try $0.sendEvent(options: [.waitForReply, .neverInteract], timeout: 5)
    }) {
        self.pid = pid
        self.transport = transport
    }

    private func event(_ suite: OSType, _ id: OSType) -> Descriptor {
        Descriptor(eventClass: suite, eventID: id, targetDescriptor: Descriptor(processIdentifier: pid),
                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    private func send(_ event: Descriptor) throws -> Descriptor? {
        try Task.checkCancellation()
        let reply: Descriptor
        do { reply = try transport(event) }
        catch let error as NSError where error.code == Int(errAEEventNotPermitted) { throw Failure.denied }
        let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0
        if error == errAEEventNotPermitted { throw Failure.denied }
        guard error == 0 else { throw Failure.delivery }
        return reply.paramDescriptor(forKeyword: keyDirectObject)
    }

    private func ghosttyFrontWindow() throws -> Descriptor? {
        let property = Descriptor.record()
        property.setDescriptor(Descriptor(typeCode: typeProperty), forKeyword: OSType(keyAEDesiredClass))
        property.setDescriptor(.null(), forKeyword: OSType(keyAEContainer))
        property.setDescriptor(Descriptor(enumCode: OSType(formPropertyID)), forKeyword: OSType(keyAEKeyForm))
        property.setDescriptor(Descriptor(typeCode: 0x4746576E), forKeyword: OSType(keyAEKeyData)) // GFWn
        guard let spec = property.coerce(toDescriptorType: typeObjectSpecifier) else { throw Failure.unavailable }
        let get = event(kAECoreSuite, kAEGetData)
        get.setParam(spec, forKeyword: keyDirectObject)
        guard let window = try send(get) else { throw Failure.unavailable }
        if window.descriptorType == typeType && window.typeCodeValue == OSType(cMissingValue) { return nil }
        guard window.descriptorType == typeObjectSpecifier else { throw Failure.unavailable }
        return window
    }

    func execute(_ command: String, in app: TerminalApp, systemTabs: Bool) throws {
        let request: Descriptor
        switch app {
        case .system:
            // trmx/dstb uses the front window, or creates one if none exists.
            request = systemTabs ? event(0x74726D78, 0x64737462) : event(kAECoreSuite, 0x646F7363) // core/dosc
            request.setParam(Descriptor(string: command), forKeyword: keyDirectObject)
        case .ghostty:
            // Bind the new tab to the returned window, never an existing shell.
            let window = try ghosttyFrontWindow()
            request = event(0x47687374, window == nil ? 0x4E57696E : 0x4E546162) // Ghst/NWin or NTab
            if let window { request.setParam(window, forKeyword: 0x474E7457) } // GNtW
            let config = Descriptor.record()
            config.setDescriptor(Descriptor(string: command + "\r"), forKeyword: 0x47536349) // GScI
            request.setParam(config, forKeyword: window == nil ? 0x474E7753 : 0x474E7453) // GNwS or GNtS
        }
        _ = try send(request)
    }
}
