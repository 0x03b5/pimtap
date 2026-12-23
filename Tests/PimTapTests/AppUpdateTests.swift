import Foundation
import Testing
@testable import PimTapKit

@MainActor @Test func updatesRequireTrustedReleaseConfiguration() {
    let base = "https://github.com/example/PimTap/releases/latest/download/"
    let source = base + AppUpdates.feedName
    let otherFeed = AppUpdates.feedName == "appcast.xml" ? "appcast-x86_64.xml" : "appcast.xml"
    let info: [String: Any] = [
        "SUFeedURL": source, "SUPublicEDKey": Data(repeating: 1, count: 32).base64EncodedString(),
        "SURequireSignedFeed": true, "SURequireFeedBundleIdentifier": true, "SUVerifyUpdateBeforeExtraction": true,
        "SUAllowsKeyRotationBeforeExtraction": false, "SUAllowsPackageUpdates": false, "SUAllowsAutomaticUpdates": false
    ]
    #expect(AppUpdates.isConfigured(info))
    for key in info.keys {
        var missing = info
        missing[key] = nil
        #expect(!AppUpdates.isConfigured(missing))
    }
    for value in ["", base + otherFeed, source + "?token=test", source.replacingOccurrences(of: "https:", with: "http:"),
                  source.replacingOccurrences(of: "github.com", with: "github.com.example.org"),
                  source.replacingOccurrences(of: "PimTap", with: ".."), source.replacingOccurrences(of: "latest", with: "beta")] {
        var invalid = info
        invalid["SUFeedURL"] = value
        #expect(!AppUpdates.isConfigured(invalid))
    }
    var brokenKey = info
    brokenKey["SUPublicEDKey"] = "abcd"
    #expect(!AppUpdates.isConfigured(brokenKey))
}

@MainActor @Test func offlineBuildNeverEnablesBackgroundUpdates() {
    let updates = AppUpdates()
    updates.start()
    #expect(updates.unavailable != nil)
    #expect(!updates.setAutomatic(true))
    #expect(!updates.automatic)
    #expect(updates.pendingVersion == nil)
}
