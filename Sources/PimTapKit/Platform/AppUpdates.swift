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
    private var showingAlert = false
    private var resolvingBetaFeed = false { didSet { onChange?() } }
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
        if resolvingBetaFeed { return L.text("appUpdates.retrying") }
        if let pendingVersion { return L.text("pimTapDelegate.versionAvailable", pendingVersion) }
        return L.text("pimTapDelegate.checkForUpdates")
    }

    var checkTitle: String {
        if channel == .beta, pendingVersion == nil, !resolvingBetaFeed { return L.text("appUpdates.checkBeta") }
        return menuCheckTitle
    }

    var screenshotWindow: NSWindow? {
        if showingAlert { return NSApp.modalWindow }
        #if PIMTAP_UPDATES
        // Sparkle's progress and install windows have their own window controllers.
        if let window = NSApp.keyWindow, let owner = window.windowController,
           Bundle(for: type(of: owner)) == Bundle(for: SPUUpdater.self) { return window }
        #endif
        return nil
    }

    #if PIMTAP_UPDATES
    private(set) var updater: SPUUpdater?
    private var feeds: Feeds?
    private var releaseFeed: String?
    private var loadedAppcast = false
    #endif

    func start() {
        #if PIMTAP_UPDATES
        guard updater == nil, let info = Bundle.main.infoDictionary else { return }
        guard let source = Feeds(info) else {
            unavailable = L.text("appUpdates.onlineUpdatesAreOffBecause")
            return
        }
        feeds = source
        let driver = UpdateDriver(hostBundle: .main, delegate: self)
        driver.updates = self
        let service = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        service.clearFeedURLFromUserDefaults()
        do {
            try service.start()
            updater = service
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
        private let repository: String

        @MainActor init?(_ info: [String: Any]) {
            guard let feed = info["SUFeedURL"] as? String,
                  let parts = feed.wholeMatch(of: /https:\/\/github\.com\/([A-Za-z0-9][A-Za-z0-9-]*)\/([A-Za-z0-9_.-]+)\/releases\/latest\/download\/([a-z0-9_.-]+)/),
                  parts.2 != ".", parts.2 != "..", parts.3 == AppUpdates.feedName,
                  let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
                  info["SURequireSignedFeed"] as? Bool == true, info["SURequireFeedBundleIdentifier"] as? Bool == true,
                  info["SUVerifyUpdateBeforeExtraction"] as? Bool == true, info["SUAllowsKeyRotationBeforeExtraction"] as? Bool == false,
                  info["SUAllowsPackageUpdates"] as? Bool == false, info["SUAllowsAutomaticUpdates"] as? Bool == false else { return nil }
            stable = feed
            repository = "\(parts.1)/\(parts.2)"
            // GitHub's "latest" URL excludes pre-releases. A separate branch
            // holds the two signed feeds for people who opt in to betas.
            beta = "https://raw.githubusercontent.com/\(repository)/updates-beta/\(parts.3)"
        }

        subscript(_ channel: UpdateChannel) -> String { channel == .beta ? beta : stable }

        // GitHub also publishes the same signed appcast as a release asset. Use
        // the branch only to locate the tag, never to supply a URL or install data.
        @MainActor func releaseURL(for data: Data) -> String? {
            guard let xml = String(data: data, encoding: .utf8),
                  let version = xml.firstMatch(of: #/<sparkle:shortVersionString>([0-9]+\.[0-9]+\.[0-9]+(?:-beta\.[1-9][0-9]*)?)</sparkle:shortVersionString>/#) else { return nil }
            return "https://github.com/\(repository)/releases/download/v\(version.1)/\(AppUpdates.feedName)"
        }

        @MainActor func resolveBetaRelease() async throws -> String? {
            guard let url = URL(string: "https://api.github.com/repos/\(repository)/contents/\(AppUpdates.feedName)?ref=updates-beta") else { return nil }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return releaseURL(for: data)
        }
    }

    static func isConfigured(_ info: [String: Any]) -> Bool { Feeds(info) != nil }

    func setChannel(_ choice: UpdateChannel) -> Bool {
        #if PIMTAP_UPDATES
        // A pending Sparkle window belongs to the old feed. Do not relabel it
        // or silently install an update from a channel the user just left.
        guard let updater, !updater.sessionInProgress, !resolvingBetaFeed, pendingVersion == nil else { return false }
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
        updater?.automaticallyChecksForUpdates ?? false
        #else
        false
        #endif
    }

    func setAutomatic(_ enabled: Bool) -> Bool {
        #if PIMTAP_UPDATES
        updater?.automaticallyChecksForUpdates = enabled
        #endif
        return unavailable == nil && automatic == enabled
    }

    func check() {
        guard !resolvingBetaFeed, !showingAlert else { return }
        #if PIMTAP_UPDATES
        if let updater, updater.canCheckForUpdates {
            onCheckStarted?()
            updater.checkForUpdates()
            return
        }
        #endif
        showAlert(unavailable ?? L.text("appUpdates.updateInProgressTryAgain"))
    }

    private func showAlert(_ detail: String) {
        showingAlert = true
        Self.presentModal {
            defer { self.showingAlert = false }
            let alert = NSAlert()
            alert.messageText = L.text("appUpdates.pimtapSoftwareUpdate")
            alert.informativeText = detail
            alert.runModal()
        }
    }

    // Running NSAlert directly inside a main-queue callback blocks other main
    // queue work (including screenshot selection and export) until dismissal.
    fileprivate static func presentModal(_ action: @escaping @MainActor @Sendable () -> Void) {
        RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { action() } }
    }
}

#if PIMTAP_UPDATES
private final class UpdateDriver: SPUStandardUserDriver {
    weak var updates: AppUpdates?

    override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        if updates?.canRetryFeed(error) == true {
            // Sparkle must end this check before it can start a second one.
            acknowledgement()
            return
        }
        AppUpdates.presentModal { super.showUpdaterError(error, acknowledgement: acknowledgement) }
    }

    override func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        AppUpdates.presentModal { super.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement) }
    }
}

extension AppUpdates: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { releaseFeed ?? feeds?[channel] }

    func canRetryFeed(_ error: Error) -> Bool {
        let error = error as NSError
        return channel == .beta && releaseFeed == nil && !loadedAppcast &&
            error.domain == SUSparkleErrorDomain && error.code == SUError.downloadError.rawValue
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        loadedAppcast = true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: Error?) {
        let retry = error.map(canRetryFeed) == true
        loadedAppcast = false
        releaseFeed = nil
        guard retry, let feeds, !resolvingBetaFeed, check != .updateInformation else { return }
        resolvingBetaFeed = true
        Task {
            let alternate = try? await feeds.resolveBetaRelease()
            resolvingBetaFeed = false
            guard !updater.sessionInProgress, channel == .beta, !showingAlert else { return }
            guard let alternate else {
                if check == .updates { showAlert(L.text("appUpdates.feedUnavailable")) }
                return
            }
            if check == .updates {
                guard updater.canCheckForUpdates else { return }
                onCheckStarted?()
                releaseFeed = alternate
                updater.checkForUpdates()
            } else if automatic {
                releaseFeed = alternate
                updater.checkForUpdatesInBackground()
            }
        }
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        channel == .beta ? [UpdateChannel.beta.rawValue] : []
    }
}

extension AppUpdates: @preconcurrency SPUStandardUserDriverDelegate {
    func standardUserDriverWillShowModalAlert() { showingAlert = true }
    func standardUserDriverDidShowModalAlert() { showingAlert = false }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    // Background checks should not interrupt typing in another application.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        loadedAppcast = true
        if !handleShowingUpdate { pendingVersion = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingVersion = nil
        onCheckFinished?()
    }
}
#endif
