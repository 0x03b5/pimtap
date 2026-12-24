import AppKit
import Testing
@testable import PimTapKit

@Test func installationReminderOnlyAppliesToInteractiveReleaseCopies() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    func prompt(_ url: URL, _ identifier: String? = "org.pimtap.app", background: Bool = false) -> Bool {
        InstallLocation.needsReminder(bundle: url, identifier: identifier, background: background, home: fixture.root)
    }
    let build = fixture.root.appendingPathComponent("build/PimTap.app")
    #expect(prompt(build))
    #expect(!InstallLocation.isTranslocated(build))
    #expect(InstallLocation.isTranslocated(URL(fileURLWithPath: "/private/var/folders/example/AppTranslocation/UUID/d/PimTap.app")))
    #expect(prompt(URL(fileURLWithPath: "/Volumes/PimTap/PimTap.app")))
    #expect(prompt(URL(fileURLWithPath: "/private/tmp/PimTap.app")))
    #expect(prompt(URL(fileURLWithPath: "/Applications-old/PimTap.app")))
    #expect(!prompt(URL(fileURLWithPath: "/Applications/PimTap.app")))
    #expect(!prompt(fixture.root.appendingPathComponent("Applications/Tools/PimTap.app")))
    #expect(!prompt(build, "org.pimtap.app.dev"))
    #expect(!prompt(build, nil))
    #expect(!prompt(build, background: true))
    let fm = FileManager.default
    try fm.createDirectory(at: build, withIntermediateDirectories: true)
    let apps = fixture.root.appendingPathComponent("Applications")
    try fm.createDirectory(at: apps, withIntermediateDirectories: true)
    let link = apps.appendingPathComponent("PimTap.app")
    try fm.createSymbolicLink(at: link, withDestinationURL: build)
    #expect(prompt(link))
}

@Test @MainActor func developmentSettingsNeverMigrateOrModifyReleaseData() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let dev = AppLocations(support: fixture.root, development: true)
    let release = AppLocations(support: fixture.root)
    #expect(release.data.lastPathComponent == "PimTap")
    #expect(dev.data.lastPathComponent == "PimTap Dev")
    #expect(dev.socket != release.socket && dev.bridge != release.bridge)
    let previous = PreferenceStore(directory: fixture.root.appendingPathComponent("Keyaroo"))
    try #require(previous.update { $0.configured = true; $0.captureKey = .capture })
    let preview = PreferenceStore(locations: dev)
    #expect(!preview.value.configured && preview.value.captureKey == nil)
    let installed = PreferenceStore(locations: release)
    try #require(installed.value.captureKey == .capture)
    let original = try Data(contentsOf: installed.file)
    try #require(preview.update { $0.configured = true; $0.setEnabled(false, for: .capture) })
    #expect(try Data(contentsOf: installed.file) == original)
    #expect(!PreferenceStore(locations: dev).value.enabled(.capture))
    #expect(PreferenceStore(locations: release).value.enabled(.capture))
}
