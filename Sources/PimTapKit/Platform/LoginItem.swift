import AppKit
import ServiceManagement

/// macOS owns this setting. Reading status must never register or repair an item.
@MainActor
struct LoginItem {
    enum State: Equatable {
        case off, enabled, requiresApproval, unavailable

        var registered: Bool { self == .enabled || self == .requiresApproval }
        var statusText: String {
            switch self {
            case .off: "登录后静默驻留菜单栏"
            case .enabled: "已开启 · 静默驻留菜单栏"
            case .requiresApproval: "已登记 · 需在系统设置中允许"
            case .unavailable: "请使用已签名的 PimTap.app"
            }
        }
    }

    let status: () -> State
    let register: () throws -> Void
    let unregister: () throws -> Void
    let showSystemSettings: () -> Void

    static func state(for status: SMAppService.Status) -> State {
        switch status {
        // A freshly signed app can be unknown to Service Management until
        // the first explicit registration. Keep the switch usable in that case.
        case .notFound, .notRegistered: .off
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        @unknown default: .unavailable
        }
    }

    static var system: LoginItem {
        LoginItem(status: {
            guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil,
                  Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String == "PimTap" else { return .unavailable }
            return state(for: SMAppService.mainApp.status)
        }, register: { try SMAppService.mainApp.register() },
           unregister: { try SMAppService.mainApp.unregister() },
           showSystemSettings: { SMAppService.openSystemSettingsLoginItems() })
    }

    /// Check the actual state again after every attempt, including failed requests.
    func setRegistered(_ enabled: Bool) -> State {
        let current = status()
        guard current != .unavailable, current.registered != enabled else { return current }
        do {
            if enabled { try register() } else { try unregister() }
        } catch {
            // The switch should still reflect a concurrent change in System Settings.
        }
        return status()
    }

    static func isLoginEvent(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem ||
            event.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil
    }

    func shouldPresentSetup(configured: Bool, event: NSAppleEventDescriptor?) -> Bool {
        !configured && !Self.isLoginEvent(event) && !status().registered
    }
}
