import Foundation
import Security

@objc(PimTapFinderRequests)
package protocol FinderRequests {
    func perform(_ request: Data, reply: @escaping @Sendable (Data?) -> Void)
}

/// Bind both ends of this private XPC service to the exact signed code in
/// the same extension, including locally built ad-hoc versions with no Team ID.
package enum FinderLink {
    package static let servicePath = "Contents/XPCServices/PimTapFinderActions.xpc"
    static let hosts = ["org.pimtap.app.finder", "org.pimtap.app.dev.finder"]

    static func requirement(at location: URL, identifier: String) -> String? {
        var code: SecStaticCode?
        var record: CFDictionary?
        var current: SecCode?
        var localCode: SecStaticCode?
        var localRecord: CFDictionary?
        guard SecStaticCodeCreateWithPath(location as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, [], &record) == errSecSuccess, let fields = record as? [String: Any],
              fields[kSecCodeInfoIdentifier as String] as? String == identifier,
              SecCodeCopySelf([], &current) == errSecSuccess, let current,
              SecCodeCopyStaticCode(current, [], &localCode) == errSecSuccess, let localCode,
              SecCodeCopySigningInformation(localCode, [], &localRecord) == errSecSuccess,
              let local = localRecord as? [String: Any],
              let hash = fields[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else { return nil }
        // A re-signed copy cannot act as the peer of a Developer ID build.
        // Local ad-hoc builds have no team on either side.
        let team = local[kSecCodeInfoTeamIdentifier as String] as? String
        guard team == fields[kSecCodeInfoTeamIdentifier as String] as? String else { return nil }
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        var rule = "identifier \"\(identifier)\" and cdhash H\"\(hex)\""
        if let team { rule += " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { return nil }
        return rule
    }

    package static func callerRequirement(for service: Bundle) -> String? {
        let location = service.bundleURL
        let host = location.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard host.pathExtension == "appex", host.appendingPathComponent(servicePath).path == location.path,
              let id = Bundle(url: host)?.bundleIdentifier, hosts.contains(id),
              service.bundleIdentifier == id + ".actions" else { return nil }
        return requirement(at: host, identifier: id)
    }

    // The service is application-scoped, with no globally registered port,
    // URL scheme or user-writable inbox. Never retry an ambiguous delivery.
    static func send(_ command: FinderCommand) async -> FinderReply {
        guard let id = Bundle.main.bundleIdentifier, hosts.contains(id),
              let rule = requirement(at: Bundle.main.bundleURL.appendingPathComponent(servicePath), identifier: id + ".actions"),
              let data = try? PropertyListEncoder().encode(FinderRequest(command: command)) else { return .failure(.service) }
        let connection = NSXPCConnection(serviceName: id + ".actions")
        connection.setCodeSigningRequirement(rule)
        connection.remoteObjectInterface = NSXPCInterface(with: FinderRequests.self)
        let (stream, response) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(1))
        connection.interruptionHandler = { response.finish() }
        connection.invalidationHandler = { response.finish() }
        connection.resume()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            response.finish()
        }
        defer { timeout.cancel(); connection.invalidate() }
        guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in response.finish() }) as? FinderRequests
        else { return .failure(.service) }
        remote.perform(data) { result in
            if let result { response.yield(result) }
            response.finish()
        }
        for await answer in stream {
            return (try? PropertyListDecoder().decode(FinderReply.self, from: answer)) ?? .failure(.service)
        }
        return .failure(.service)
    }
}
