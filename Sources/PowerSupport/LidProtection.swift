import Foundation
import IOKit.ps
import Security

@objc public protocol LidService {
    func apply(hours: Int, reply: @escaping @Sendable (Bool) -> Void)
    func renew(reply: @escaping @Sendable (Bool) -> Void)
    func restore(reply: @escaping @Sendable (Bool) -> Void)
}

public enum LidPolicy {
    public static let name = "org.pimtap.app.lid"
    public static var onAC: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return type as String == kIOPSACPowerValue
    }
    public static var safe: Bool { onAC && ProcessInfo.processInfo.thermalState.rawValue < 2 }

    // Bind both ends to a hardened Developer ID build from our own team.
    public static func requirement(for identifier: String) -> String? {
        var code: SecCode?
        var identity: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &identity) == errSecSuccess, let identity,
              SecCodeCopySigningInformation(identity, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else { return nil }
        return requirement(for: identifier, team: team)
    }

    package static func requirement(for identifier: String, team: String) -> String? {
        guard identifier == name || identifier == "org.pimtap.app",
              team.wholeMatch(of: /[A-Z0-9]{10}/) != nil else { return nil }
        let rule = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and ! (entitlement[\"com.apple.security.get-task-allow\"] exists)"
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &parsed) == errSecSuccess, parsed != nil else { return nil }
        return rule
    }

    public static var hardware: String? {
        var bytes = [CChar](repeating: 0, count: 256)
        var length = bytes.count
        guard sysctlbyname("hw.model", &bytes, &length, nil, 0) == 0, length > 1 else { return nil }
        let model = String(decoding: bytes.prefix(length - 1).map(UInt8.init(bitPattern:)), as: UTF8.self)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(model)@\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }
}

/// Serialised by the daemon. Only a verified off → on transition is ever owned.
public struct LidLease {
    public let owner: UUID
    private var expires: ContinuousClock.Instant?
    private var heartbeat: ContinuousClock.Instant

    public init?(owner: UUID, hours: Int, now: ContinuousClock.Instant) {
        guard [0, 1, 2, 4, 8, 12, 24].contains(hours) else { return nil }
        self.owner = owner
        expires = hours == 0 ? nil : now + .seconds(hours * 3600)
        heartbeat = now + .seconds(30)
    }
    public func valid(at now: ContinuousClock.Instant) -> Bool {
        now < heartbeat && (expires.map { now < $0 } ?? true)
    }
    public mutating func renew(owner: UUID, now: ContinuousClock.Instant) -> Bool {
        guard self.owner == owner, valid(at: now) else { return false }
        heartbeat = now + .seconds(30)
        return true
    }
}
