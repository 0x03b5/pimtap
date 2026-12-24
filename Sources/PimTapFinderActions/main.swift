import FinderSupport
import Foundation

private final class Actions: NSObject, FinderRequests, Sendable {
    func perform(_ request: Data, reply: @escaping @Sendable (Data?) -> Void) {
        Task { reply(await FinderWorker.shared.process(request)) }
    }
}

private final class Listener: NSObject, NSXPCListenerDelegate {
    private let requirement = FinderLink.callerRequirement(for: .main)

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement, connection.effectiveUserIdentifier == geteuid() else { return false }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: FinderRequests.self)
        connection.exportedObject = Actions()
        connection.resume()
        return true
    }
}

private let delegate = Listener()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
