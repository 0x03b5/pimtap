import AppKit
import Sparkle

_ = NSApplication.shared
let suite = "org.pimtap.update-check." + UUID().uuidString
let preferences = UserDefaults(suiteName: suite)!
defer { preferences.removePersistentDomain(forName: suite) }
let updates = AppUpdates(defaults: preferences)
updates.start()
precondition(updates.unavailable == nil && !updates.automatic)
precondition(updates.responds(to: NSSelectorFromString("standardUserDriverShouldHandleShowingScheduledUpdate:andInImmediateFocus:")))
precondition(updates.responds(to: NSSelectorFromString("standardUserDriverWillHandleShowingUpdate:forUpdate:state:")))
precondition(updates.responds(to: NSSelectorFromString("feedURLStringForUpdater:")))
precondition(updates.responds(to: NSSelectorFromString("allowedChannelsForUpdater:")))
precondition(updates.responds(to: NSSelectorFromString("updater:didFinishLoadingAppcast:")))
precondition(updates.responds(to: NSSelectorFromString("updater:didFinishUpdateCycleForUpdateCheck:error:")))
precondition(updates.responds(to: NSSelectorFromString("standardUserDriverWillShowModalAlert")))
precondition(updates.responds(to: NSSelectorFromString("standardUserDriverDidShowModalAlert")))
let updater = updates.updater!
let stableFeed = Bundle.main.infoDictionary!["SUFeedURL"] as! String
let betaFeed = stableFeed.replacingOccurrences(of: "github.com/", with: "raw.githubusercontent.com/")
    .replacingOccurrences(of: "/releases/latest/download/", with: "/updates-beta/")
let isBeta = Bundle.main.infoDictionary?["PimTapPrerelease"] != nil
precondition(updates.channel == (isBeta ? .beta : .stable))
if isBeta { precondition(preferences.string(forKey: "PimTapUpdateChannel") == "beta") }
precondition(updater.feedURL?.absoluteString == (isBeta ? betaFeed : stableFeed))
for channel in [UpdateChannel.stable, .beta, .stable] {
    precondition(updates.setChannel(channel))
    let download = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue))
    precondition(updates.canRetryFeed(download) == (channel == .beta))
    let signature = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.signatureError.rawValue))
    precondition(!updates.canRetryFeed(signature))
    precondition(!updates.canRetryFeed(URLError(.cancelled)))
    precondition(updates.allowedChannels(for: updater) == (channel == .beta ? ["beta"] : []))
    precondition(updater.feedURL?.absoluteString == (channel == .beta ? betaFeed : stableFeed))
    precondition(AppUpdates(defaults: preferences).channel == channel)
    precondition(!updater.sessionInProgress && !updates.automatic)
}
print("PASS · Sparkle reads the correct live feed, allowed channels and saved selection")
precondition(updates.setAutomatic(true) && updates.automatic)
precondition(updates.setAutomatic(false) && !updates.automatic)
print("PASS · updater starts offline with manual checks and an opt-in schedule")
