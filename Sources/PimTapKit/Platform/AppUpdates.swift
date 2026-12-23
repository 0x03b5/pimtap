import AppKit
#if PIMTAP_UPDATES
import Sparkle
#endif

/// The update source and verification key belong to the installed application.
/// Neither is a transferable preference or a value supplied by search results.
@MainActor
final class AppUpdates: NSObject {
    static let offline = L.text("appUpdates.thisBuildHasNoOnline")
    private(set) var unavailable: String? = AppUpdates.offline
    private(set) var pendingVersion: String? { didSet { onChange?() } }
    var onChange: (() -> Void)?
    var onCheckStarted: (() -> Void)?
    var onCheckFinished: (() -> Void)?

    var checkTitle: String {
        pendingVersion.map { L.text("pimTapDelegate.versionAvailable", $0) } ?? L.text("pimTapDelegate.checkForUpdates")
    }

    #if PIMTAP_UPDATES
    private var controller: SPUStandardUpdaterController?
    #endif

    func start() {
        #if PIMTAP_UPDATES
        guard controller == nil, let info = Bundle.main.infoDictionary else { return }
        guard Self.isConfigured(info) else {
            unavailable = L.text("appUpdates.onlineUpdatesAreOffBecause")
            return
        }
        let driver = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        driver.updater.clearFeedURLFromUserDefaults()
        do {
            try driver.updater.start()
            controller = driver
            unavailable = nil
        } catch {
            unavailable = L.text("appUpdates.canTStartUpdatesCheck")
        }
        #endif
    }

    #if arch(x86_64)
    static let feedName = "appcast-x86_64.xml"
    #else
    static let feedName = "appcast.xml"
    #endif

    static func isConfigured(_ info: [String: Any]) -> Bool {
        guard let feed = info["SUFeedURL"] as? String,
              feed.hasSuffix("/" + feedName),
              feed.dropLast(feedName.count).wholeMatch(of: /https:\/\/github\.com\/[A-Za-z0-9][A-Za-z0-9-]*\/[A-Za-z0-9_.-]+\/releases\/latest\/download\//) != nil,
              !feed.contains("/../"), !feed.contains("/./"),
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32 else { return false }
        return info["SURequireSignedFeed"] as? Bool == true && info["SURequireFeedBundleIdentifier"] as? Bool == true &&
            info["SUVerifyUpdateBeforeExtraction"] as? Bool == true && info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false &&
            info["SUAllowsPackageUpdates"] as? Bool == false && info["SUAllowsAutomaticUpdates"] as? Bool == false
    }

    var automatic: Bool {
        #if PIMTAP_UPDATES
        controller?.updater.automaticallyChecksForUpdates ?? false
        #else
        false
        #endif
    }

    func setAutomatic(_ enabled: Bool) -> Bool {
        #if PIMTAP_UPDATES
        controller?.updater.automaticallyChecksForUpdates = enabled
        #endif
        return unavailable == nil && automatic == enabled
    }

    func check() {
        #if PIMTAP_UPDATES
        if let controller, controller.updater.canCheckForUpdates {
            onCheckStarted?()
            controller.checkForUpdates(nil)
            return
        }
        #endif
        let alert = NSAlert()
        alert.messageText = L.text("appUpdates.pimtapSoftwareUpdate")
        alert.informativeText = unavailable ?? L.text("appUpdates.updateInProgressTryAgain")
        alert.runModal()
    }
}

#if PIMTAP_UPDATES
extension AppUpdates: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    // Background checks should not interrupt typing in another application.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate { pendingVersion = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingVersion = nil
        onCheckFinished?()
    }
}
#endif
