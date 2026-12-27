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
    let feeds = AppUpdates.Feeds(info)
    #expect(feeds?[.stable] == source)
    #expect(feeds?[.beta] == "https://raw.githubusercontent.com/example/PimTap/updates-beta/" + AppUpdates.feedName)
    for version in ["0.8.0-beta.3", "1.0.0"] {
        let body = "<sparkle:shortVersionString>\(version)</sparkle:shortVersionString>"
        let asset = "https://github.com/example/PimTap/releases/download/v\(version)/" + AppUpdates.feedName
        #expect(feeds?.releaseURL(for: Data(body.utf8)) == asset)
    }
    for version in ["", "0.8", "0.8.0-beta.0", "0.8.0-beta.2/other", "0.8.0?x", "https://example.org"] {
        let body = "<sparkle:shortVersionString>\(version)</sparkle:shortVersionString>"
        #expect(feeds?.releaseURL(for: Data(body.utf8)) == nil)
    }
    for key in info.keys {
        var missing = info
        missing[key] = nil
        #expect(!AppUpdates.isConfigured(missing))
    }
    for value in ["", base + otherFeed, source + "?token=test", source.replacingOccurrences(of: "https:", with: "http:"),
                  source.replacingOccurrences(of: "github.com", with: "github.com.example.org"),
                  source.replacingOccurrences(of: "PimTap", with: ".."), source.replacingOccurrences(of: "latest", with: "beta"),
                  source.replacingOccurrences(of: "PimTap", with: "%2e%2e"), source + "#beta", source + "/more"] {
        var invalid = info
        invalid["SUFeedURL"] = value
        #expect(!AppUpdates.isConfigured(invalid))
    }
    var brokenKey = info
    brokenKey["SUPublicEDKey"] = "abcd"
    #expect(!AppUpdates.isConfigured(brokenKey))
    for key in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction",
                "SUAllowsKeyRotationBeforeExtraction", "SUAllowsPackageUpdates", "SUAllowsAutomaticUpdates"] {
        var unsafe = info
        unsafe[key] = !(info[key] as! Bool)
        #expect(AppUpdates.Feeds(unsafe) == nil)
    }
}

@MainActor @Test func updateChannelsRespectExplicitChoicesAndBuildType() {
    #expect(UpdateChannel.initial(saved: nil, prerelease: nil) == .stable)
    #expect(UpdateChannel.initial(saved: nil, prerelease: "beta.1") == .beta)
    #expect(UpdateChannel.initial(saved: "stable", prerelease: "beta.2") == .stable)
    #expect(UpdateChannel.initial(saved: "beta", prerelease: nil) == .beta)
    #expect(UpdateChannel.initial(saved: "https://example.org", prerelease: "beta.1") == .stable)
    for invalid in ["beta", "beta.0", "beta..1", "../beta", "beta.1/extra"] {
        #expect(UpdateChannel.initial(saved: nil, prerelease: invalid) == .stable)
    }
    let info = ["CFBundleShortVersionString": "0.7.0", "PimTapPrerelease": "beta.1"]
    #expect(AppUpdates.displayVersion(info) == "0.7.0-beta.1")
    #expect(AppUpdates.displayVersion(["CFBundleShortVersionString": "0.7.0"]) == "0.7.0")
}

@MainActor @Test func offlineBuildNeverEnablesBackgroundUpdates() {
    let updates = AppUpdates()
    updates.start()
    #expect(updates.unavailable != nil)
    #expect(!updates.setAutomatic(true))
    #expect(!updates.setChannel(.beta))
    #expect(!updates.automatic)
    #expect(updates.pendingVersion == nil)
}
