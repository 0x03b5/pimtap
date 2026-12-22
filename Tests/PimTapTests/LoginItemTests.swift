import AppKit
import ServiceManagement
import Testing
@testable import PimTapKit

@MainActor @Test func unseenLoginServiceCanBeRegisteredOnlyByClicking() {
    var system = SMAppService.Status.notFound
    var attempts = 0
    let item = LoginItem(status: { LoginItem.state(for: system) }, register: {
        attempts += 1
        if attempts == 1 { throw CocoaError(.fileWriteNoPermission) }
        system = .enabled
    }, unregister: { system = .notRegistered }, showSystemSettings: {})
    #expect(item.status() == .notFound && attempts == 0)
    #expect(item.setRegistered(true) == .notFound && attempts == 1)
    system = .notRegistered
    #expect(item.status() == .off && attempts == 1)
    #expect(item.setRegistered(true) == .enabled && attempts == 2)
    system = .requiresApproval
    #expect(item.status() == .requiresApproval && attempts == 2)
    #expect(item.setRegistered(false) == .off && system == .notRegistered)
}

@MainActor @Test func loginRegistrationFollowsSystemAndChangesOnlyOnRequest() {
    var status = LoginItem.State.off
    var registrations = 0
    var removals = 0
    var failure = false
    let item = LoginItem(status: { status }, register: {
        registrations += 1
        if failure { throw CocoaError(.fileWriteNoPermission) }
        status = .requiresApproval
    }, unregister: {
        removals += 1
        if failure { throw CocoaError(.fileWriteNoPermission) }
        status = .off
    }, showSystemSettings: {})
    #expect(item.status() == .off && registrations == 0 && removals == 0)
    #expect(item.setRegistered(false) == .off && removals == 0)
    #expect(item.setRegistered(true) == .requiresApproval && registrations == 1)
    #expect(item.setRegistered(true) == .requiresApproval && registrations == 1)
    status = .enabled
    #expect(item.status() == .enabled)
    failure = true
    #expect(item.setRegistered(false) == .enabled && removals == 1)
    failure = false
    #expect(item.setRegistered(false) == .off && removals == 2)
    failure = true
    #expect(item.setRegistered(true) == .off && registrations == 2)
    status = .unavailable
    #expect(item.setRegistered(true) == .unavailable && registrations == 2)
}

@MainActor @Test func onlyUnconfiguredInteractiveLaunchOffersSetup() {
    var state = LoginItem.State.off
    let item = LoginItem(status: { state }, register: { Issue.record("unexpected registration") },
                         unregister: { Issue.record("unexpected removal") }, showSystemSettings: {})
    let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                                       targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    #expect(item.shouldPresentSetup(configured: false, event: nil))
    #expect(item.shouldPresentSetup(configured: false, event: event))
    #expect(!item.shouldPresentSetup(configured: true, event: event))
    event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
    #expect(!item.shouldPresentSetup(configured: false, event: event))
    #expect(!item.shouldPresentSetup(configured: true, event: event))
    state = .enabled
    #expect(!item.shouldPresentSetup(configured: false, event: nil))
}
