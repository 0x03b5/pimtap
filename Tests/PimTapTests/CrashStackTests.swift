import Foundation
import Testing
@testable import PimTapKit

private let imageUUID = "F1A428AD-F2CD-4329-ACD0-8D7EFA6E9700"
private let incident = "41B22676-E3C9-4C17-93E8-A8EE2992833A"

// Like a macOS 309 report, the header and body are separate JSON objects.
private func crashFixture(at time: Date, build: Int = 19) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
    return """
    {"bug_type":"309","bundleID":"org.pimtap.app","slice_uuid":"\(imageUUID)","incident_id":"\(incident)"}
    {
      "procName":"PimTap", "procPath":"/Users/private-name/PimTap.app/Contents/MacOS/PimTap",
      "bundleInfo":{"CFBundleIdentifier":"org.pimtap.app","CFBundleVersion":"\(build)"},
      "captureTime":"\(formatter.string(from: time))", "crashReporterKey":"private-device",
      "exception":{"type":"EXC_CRASH","signal":"SIGABRT","codes":"private-address"},
      "asi":{"PimTap":["private-message https://example.invalid/?token=value"]},
      "faultingThread":1,
      "threads":[
        {"frames":[{"imageIndex":1,"imageOffset":65535}]},
        {"triggered":true,"name":"private-queue","threadState":{"pc":{"value":99887654}},"frames":[
          {"imageIndex":0,"imageOffset":321,"symbol":"private-symbol"},
          {"imageIndex":1,"imageOffset":6768,"sourceFile":"private-path","symbol":"secret"},
          {"imageIndex":2,"imageOffset":444}, {"imageIndex":999,"imageOffset":33},
          {"imageIndex":1,"imageOffset":99999999}]}
      ],
      "lastExceptionBacktrace":[{"imageIndex":1,"imageOffset":1234}],
      "usedImages":[
        {"name":"libsystem_kernel.dylib","base":12345678,"size":32768},
        {"name":"PimTap","arch":"arm64","uuid":"\(imageUUID)","base":99999999,"size":100000},
        {"name":"private-extension.dylib","size":123456,"uuid":"\(incident)"}]
    }
    """
}

@Test func crashStacksRequireConsentAndDiscardPrivateFields() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let source = crashFixture(at: Date().addingTimeInterval(-30))
    let file = try f.file("reports/PimTap-2026-12-01-100000.ips", text: source)
    let settings = f.root.appendingPathComponent("settings")
    let output = f.root.appendingPathComponent("diagnostics.txt")
    let log = DiagnosticLog(directory: f.root.appendingPathComponent("logs"))
    log.record(.started)
    try await log.export(to: output, excluding: settings)
    let plain = try String(contentsOf: output, encoding: .utf8)
    #expect(!plain.contains("crashStacks") && !plain.contains(imageUUID))
    let count = try await log.export(to: output, excluding: settings, crashesFrom: file.deletingLastPathComponent())
    #expect(count == 1)
    let exported = try String(contentsOf: output, encoding: .utf8)
    #expect(exported.contains("crashStacks=1") && exported.contains("imageUUID=\(imageUUID) build=19 exception=EXC_CRASH signal=SIGABRT"))
    #expect(exported.contains("Crashed thread\n#0 libsystem_kernel.dylib +0x141\n#1 PimTap +0x1a70\n#2 <omitted>\n#3 <omitted>\n#4 <omitted>"))
    #expect(exported.contains("Last exception backtrace\n#0 PimTap +0x4d2"))
    for forbidden in ["private", "secret", incident, "/Users/", "example.invalid", "token=", "0xffff", "99887654", "12345678", "99999999", "+0x1bc"] {
        #expect(!exported.contains(forbidden))
    }
    let events = try String(contentsOf: f.root.appendingPathComponent("logs/events.json"), encoding: .utf8)
    #expect(!events.contains(imageUUID) && !events.contains("private"))
    try await log.clear()
    #expect(try String(contentsOf: file, encoding: .utf8) == source)
}

@Test func crashStacksRejectUnrelatedMalformedAndRedirectedReports() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let reports = try f.folder("reports").url
    let now = Date()
    let source = crashFixture(at: now.addingTimeInterval(-60))
    let outside = try f.file("other/PimTap-1.ips", text: source)
    try FileManager.default.createSymbolicLink(at: reports.appendingPathComponent("PimTap-3.ips"), withDestinationURL: outside)
    try FileManager.default.createSymbolicLink(at: reports.appendingPathComponent("Retired"), withDestinationURL: outside.deletingLastPathComponent())
    try f.file("reports/AnotherApp-1.ips", text: source)
    try f.file("reports/PimTap-Plugin-1.ips", text: source)
    try f.file("reports/PimTap-0.ips", text: "{broken")
    try f.file("reports/PimTap-1.ips", text: crashFixture(at: now.addingTimeInterval(-DiagnosticLog.lifetime - 1000)))
    try f.file("reports/PimTap-2.ips", text: crashFixture(at: now.addingTimeInterval(1000)))
    for (i, pair) in [("309", "298"), ("org.pimtap.app", "org.other.app"), ("\"procName\":\"PimTap\"", "\"procName\":\"Other\""),
                      ("\"faultingThread\":1", "\"faultingThread\":-1"), ("\"slice_uuid\":\"\(imageUUID)\"", "\"slice_uuid\":\"\(incident)\"")].enumerated() {
        try f.file("reports/PimTap-4\(i).ips", text: source.replacingOccurrences(of: pair.0, with: pair.1))
    }
    let output = f.root.appendingPathComponent("log.txt")
    let log = DiagnosticLog()
    log.record(.ready)
    let count = try await log.export(to: output, excluding: outside.deletingLastPathComponent(), crashesFrom: reports)
    #expect(count == 0)
    let text = try String(contentsOf: output, encoding: .utf8)
    #expect(text.contains("INFO ready") && text.contains("crashStacks=0") && !text.contains("imageUUID"))
}

@Test func crashStacksLimitFramesAndSortByCaptureTime() throws {
    let f = try Fixture()
    defer { f.remove() }
    let now = Date()
    for i in 1...5 {
        let source = crashFixture(at: now.addingTimeInterval(Double(-i * 60)), build: i)
            .replacingOccurrences(of: "\"faultingThread\":1,", with: "")
            .replacingOccurrences(of: "\"signal\":\"SIGABRT\"", with: "\"signal\":\"private\"")
            .replacingOccurrences(of: "{\"imageIndex\":2,\"imageOffset\":444},", with: String(repeating: "{\"imageIndex\":1,\"imageOffset\":444},", count: 100))
        try f.file("reports/PimTap-\(i).ips", text: source)
        if i == 1 { try f.file("reports/Retired/PimTap-1.ips", text: source) }
    }
    let stacks = CrashStack.recent(in: f.root.appendingPathComponent("reports"), now: now)
    #expect(stacks.count == 3)
    for (i, stack) in stacks.enumerated() {
        #expect(stack.text.contains("build=\(i + 1) "))
        #expect(stack.text.contains("#63 ") && !stack.text.contains("#64 ") && !stack.text.contains("private"))
    }
}

@Test func crashStacksDistinguishRepeatedCrashesWithinASecond() throws {
    let f = try Fixture()
    defer { f.remove() }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    for i in 1...2 {
        let source = crashFixture(at: now.addingTimeInterval(-Double(i) / 10))
        try f.file("reports/PimTap-\(i).ips", text: source)
        try f.file("reports/Retired/PimTap-\(i).ips", text: source)
    }
    let stacks = CrashStack.recent(in: f.root.appendingPathComponent("reports"), now: now)
    #expect(stacks.count == 2)
}
