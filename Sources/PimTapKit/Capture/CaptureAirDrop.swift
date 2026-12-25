import AppKit
import UniformTypeIdentifiers
import os

/// Hand off only the encoded result. AppKit owns the recipient picker.
@MainActor final class CaptureAirDrop: NSObject, NSSharingServiceDelegate {
    enum Outcome { case shared, cancelled, failed }

    // AppKit may ask for the bytes on a background queue after the user has
    // dismissed the picker or locked the screen. Revoke any unread data.
    struct Payload {
        let item = NSItemProvider()
        private let bytes: OSAllocatedUnfairLock<Data?>

        init(_ data: Data, gif: Bool) {
            bytes = OSAllocatedUnfairLock(initialState: data)
            let type: UTType = gif ? .gif : .png
            let base = (CaptureFiles.filename(gif: gif) as NSString).deletingPathExtension
            item.suggestedName = base.replacingOccurrences(of: ".", with: "-")
            item.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { [bytes] complete in
                if let data = bytes.withLock({ $0 }) { complete(data, nil) }
                else { complete(nil, CocoaError(.userCancelled)) }
                return nil
            }
        }

        func revoke() { bytes.withLock { $0 = nil } }
    }

    private var service: NSSharingService?
    private var payload: Payload?
    private var pending: CheckedContinuation<Outcome, Never>?
    var active: Bool { pending != nil }

    func share(_ payload: Payload, using service: NSSharingService? = NSSharingService(named: .sendViaAirDrop)) async -> Outcome {
        guard !active, let service, service.canPerform(withItems: [payload.item]) else { return .failed }
        return await withCheckedContinuation { continuation in
            pending = continuation
            self.payload = payload
            self.service = service
            service.delegate = self
            service.perform(withItems: [payload.item])
        }
    }

    func cancel() { complete(.cancelled) }

    private func complete(_ outcome: Outcome) {
        service?.delegate = nil
        service = nil
        if outcome != .shared { payload?.revoke() }
        payload = nil
        let continuation = pending
        pending = nil
        continuation?.resume(returning: outcome)
    }

    func sharingService(_ sender: NSSharingService, didShareItems items: [Any]) {
        guard sender === service else { return }
        complete(.shared)
    }

    func sharingService(_ sender: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        guard sender === service else { return }
        var cause = error as NSError
        for _ in 0..<8 {
            if (cause.domain == NSCocoaErrorDomain && cause.code == NSUserCancelledError) ||
                (cause.domain == NSURLErrorDomain && cause.code == NSURLErrorCancelled) ||
                (cause.domain == NSOSStatusErrorDomain && cause.code == userCanceledErr) {
                complete(.cancelled)
                return
            }
            guard let next = cause.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            cause = next
        }
        complete(.failed)
    }
}
