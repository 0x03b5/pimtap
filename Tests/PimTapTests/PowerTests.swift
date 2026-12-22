import AppKit
import PowerSupport
import Security
import Testing
@testable import PimTapKit

@Test func powerCommandsAreExactAndIndependentOfLocale() {
    for time in WakeDuration.allCases {
        let value = time == .unlimited ? "∞" : "\(time.rawValue)h"
        #expect(PowerCommand.matches(Query("WAKE " + value)) == [.wake(time, lid: false)])
        #expect(PowerCommand.matches(Query("合盖 " + value)) == [.wake(time, lid: true)])
    }
    #expect(PowerCommand.matches(Query("保持唤醒 8 小时")) == [.wake(.eight, lid: false)])
    #expect(PowerCommand.matches(Query("lid inf")) == [.wake(.unlimited, lid: true)])
    #expect(PowerCommand.matches(Query("wake off")) == [.stop])
    for invalid in ["wake 0", "wake 3h", "合盖 2d", "wake 1 h 2", "wake 24 extra"] {
        #expect(PowerCommand.matches(Query(invalid)) == [.invalid])
    }
    for word in ["screen 4h", "keyboard", "kb x", "wakeful", "> wake 1", "screen\n"] {
        #expect(PowerCommand.matches(Query(word)).isEmpty)
    }
    #expect(PowerCommand.matches(Query("screen", scope: .category(.files))).isEmpty)
    #expect(PowerCommand.matches(Query("键盘清洁")) == [.keyboard])
    #expect(PowerCommand.matches(Query("息屏")) == [.display])
}

@Test func powerCommandScopeAndRawInputLimits() {
    let query = Query("  WAKE  2H  ", scope: .category(.all))
    #expect(query.normalized == "wake 2h")
    #expect(PowerCommand.matches(query) == [.wake(.two, lid: false)])
    #expect(PowerCommand.matches(Query("合盖 2", scope: .category(.apps))).isEmpty)
    #expect(PowerCommand.matches(Query("clean", scope: .browser(.chrome))).isEmpty)
    for command in ["wake\t2h", "合盖\n2", "clean\u{0}", "kb\u{200E}"] {
        #expect(PowerCommand.matches(Query(command)).isEmpty)
    }
    let boundary = "息屏" + String(repeating: " ", count: 128 - "息屏".utf8.count)
    #expect(PowerCommand.matches(Query(boundary)) == [.display])
    #expect(PowerCommand.matches(Query(boundary + " ")).isEmpty)
}

@MainActor @Test func utilityResultsNeedExplicitSelectionAndDoNotBecomeShellCommands() throws {
    let f = try Fixture()
    defer { f.remove() }
    let session = SearchSession(store: PreferenceStore(directory: f.root))
    session.start()
    session.type("清洁")
    #expect(session.results.rows.map(\.item.object) == [.utility(.display), .utility(.keyboard)])
    #expect(session.results.numberSelectsOnly && session.results.selected == nil)
    session.type("kb")
    #expect(session.results.selected?.object == .utility(.keyboard))
    session.type("wake 3h")
    let item = try #require(session.results.selected)
    #expect(Action.available(for: item, in: .root, running: false, isPath: false, canSave: true).isEmpty)
    session.type("wake 2")
    #expect(session.results.selected?.object == .utility(.wake(.two, lid: false)))
    session.close()
}

@Test func lidPeerRequirementsCompileForBothEndsWithoutSigningTheTestRunner() throws {
    let team = "A123456789"
    for peer in ["org.pimtap.app", LidPolicy.name] {
        let rule = try #require(LidPolicy.requirement(for: peer, team: team))
        var parsed: SecRequirement?
        let status = SecRequirementCreateWithString(rule as CFString, [], &parsed)
        #expect(status == errSecSuccess && parsed != nil)
        #expect(rule.contains("identifier \"\(peer)\""))
        #expect(rule.contains(team))
    }
    #expect(LidPolicy.requirement(for: "org.pimtap.other", team: team) == nil)
    #expect(LidPolicy.requirement(for: LidPolicy.name, team: "") == nil)
}

@Test func ownerOnlyLeaseUsesAbsoluteDeadlineEvenWithContinuousRenewals() throws {
    let now = ContinuousClock.now, user = UUID()
    #expect(LidLease(owner: user, hours: -1, now: now) == nil)
    #expect(LidLease(owner: user, hours: 5, now: now) == nil)
    var lease = try #require(LidLease(owner: user, hours: 1, now: now))
    let wrongOwner = !lease.renew(owner: UUID(), now: now + .seconds(5))
    #expect(wrongOwner)
    for t in stride(from: 10, to: 3600, by: 10) {
        let renewed = lease.renew(owner: user, now: now + .seconds(t))
        #expect(renewed)
    }
    let expired = !lease.renew(owner: user, now: now + .seconds(3600))
    #expect(expired)
    var indefinite = try #require(LidLease(owner: user, hours: 0, now: now))
    let responsive = indefinite.renew(owner: user, now: now + .seconds(29))
    #expect(responsive)
    let disconnected = !indefinite.renew(owner: user, now: now + .seconds(59))
    #expect(disconnected)
}

@Test func keyboardFilterAllowsPointerAndUnrelatedSystemEvents() {
    for type in [CGEventType.keyDown, .keyUp, .flagsChanged] { #expect(KeyboardCleaning.suppress(type)) }
    for type in [CGEventType.leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel, .tapDisabledByTimeout] {
        #expect(!KeyboardCleaning.suppress(type))
    }
    let system = CGEventType(rawValue: UInt32(NSEvent.EventType.systemDefined.rawValue))!
    #expect(KeyboardCleaning.suppress(system, mediaSubtype: 8))
    #expect(!KeyboardCleaning.suppress(system, mediaSubtype: 1))
}

@Test func powerResourcesAreBilingualAndKeepArguments() throws {
    #expect(L.translation("power.wake", in: "en") == "Keep Awake")
    #expect(L.translation("power.wake", in: "zh-Hans") == "保持唤醒")
    #expect(L.translation("power.wake", in: "fr") == "Keep Awake")
    #expect(PowerCommand.wake(.four, lid: true).title.contains(WakeDuration.four.label))
    #expect(PowerCommand.keyboard.title == L.text("power.keyboard"))
}
