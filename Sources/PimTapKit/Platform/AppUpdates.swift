import AppKit
#if PIMTAP_UPDATES
import Sparkle
#endif

enum UpdateChannel: String, CaseIterable {
    case stable, beta

    var title: String {
        switch self {
        case .stable: L.text("appUpdates.stable")
        case .beta: L.text("appUpdates.beta")
        }
    }

    var detail: String {
        switch self {
        case .stable: L.text("appUpdates.stableDetail")
        case .beta: L.text("appUpdates.betaDetail")
        }
    }

    static func initial(saved: String?, prerelease: String?) -> Self {
        if let saved { return Self(rawValue: saved) ?? .stable }
        guard let prerelease, prerelease.wholeMatch(of: /beta\.[1-9][0-9]*/) != nil else { return .stable }
        return .beta
    }
}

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
    private static let preferenceKey = "PimTapUpdateChannel"
    private let defaults: UserDefaults
    private(set) var channel: UpdateChannel

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        channel = UpdateChannel.initial(saved: defaults.string(forKey: Self.preferenceKey),
                                        prerelease: Bundle.main.infoDictionary?["PimTapPrerelease"] as? String)
        super.init()
    }

    static func displayVersion(_ info: [String: Any]) -> String? {
        guard let version = info["CFBundleShortVersionString"] as? String else { return nil }
        guard let suffix = info["PimTapPrerelease"] as? String, UpdateChannel.initial(saved: nil, prerelease: suffix) == .beta else { return version }
        return version + "-" + suffix
    }

    var menuCheckTitle: String {
        if let pendingVersion { return L.text("pimTapDelegate.versionAvailable", pendingVersion) }
        return L.text("pimTapDelegate.checkForUpdates")
    }

    var checkTitle: String {
        channel == .beta && pendingVersion == nil ? L.text("appUpdates.checkBeta") : menuCheckTitle
    }

    #if PIMTAP_UPDATES
    private(set) var controller: SPUStandardUpdaterController?
    private var feeds: Feeds?
    #endif

    func start() {
        #if PIMTAP_UPDATES
        guard controller == nil, let info = Bundle.main.infoDictionary else { return }
        guard let source = Feeds(info) else {
            unavailable = L.text("appUpdates.onlineUpdatesAreOffBecause")
            return
        }
        feeds = source
        let driver = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        driver.updater.clearFeedURLFromUserDefaults()
        do {
            try driver.updater.start()
            controller = driver
            unavailable = nil
            // A beta installation can receive a newer stable build. Keep its
            // subscription across that update until the user opts out.
            if channel == .beta, defaults.object(forKey: Self.preferenceKey) == nil {
                defaults.set(channel.rawValue, forKey: Self.preferenceKey)
            }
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

    struct Feeds {
        let stable: String
        let beta: String

        @MainActor init?(_ info: [String: Any]) {
            guard let feed = info["SUFeedURL"] as? String,
                  let parts = feed.wholeMatch(of: /https:\/\/github\.com\/([A-Za-z0-9][A-Za-z0-9-]*)\/([A-Za-z0-9_.-]+)\/releases\/latest\/download\/([a-z0-9_.-]+)/),
                  parts.2 != ".", parts.2 != "..", parts.3 == AppUpdates.feedName,
                  let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
                  info["SURequireSignedFeed"] as? Bool == true, info["SURequireFeedBundleIdentifier"] as? Bool == true,
                  info["SUVerifyUpdateBeforeExtraction"] as? Bool == true, info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false,
                  info["SUAllowsPackageUpdates"] as? Bool == false, info["SUAllowsAutomaticUpdates"] as? Bool == false else { return nil }
            stable = feed
            // GitHub's "latest" URL excludes pre-releases. A separate branch
            // holds the two signed feeds for people who opt in to betas.
            beta = "https://raw.githubusercontent.com/\(parts.1)/\(parts.2)/updates-beta/\(parts.3)"
        }

        subscript(_ channel: UpdateChannel) -> String { channel == .beta ? beta : stable }
    }

    static func isConfigured(_ info: [String: Any]) -> Bool { Feeds(info) != nil }

    func setChannel(_ choice: UpdateChannel) -> Bool {
        #if PIMTAP_UPDATES
        // A pending Sparkle window belongs to the old feed. Do not relabel it
        // or silently install an update from a channel the user just left.
        guard let updater = controller?.updater, !updater.sessionInProgress, pendingVersion == nil else { return false }
        guard choice != channel else { return true }
        defaults.set(choice.rawValue, forKey: Self.preferenceKey)
        channel = choice
        onChange?()
        if automatic { updater.resetUpdateCycleAfterShortDelay() }
        return true
        #else
        return false
        #endif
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
extension AppUpdates: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { feeds?[channel] }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        channel == .beta ? [UpdateChannel.beta.rawValue] : []
    }
}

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
