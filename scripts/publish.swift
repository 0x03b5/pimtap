import AppKit

// Publish only our own verified build. replaceItemAt keeps the loaded image
// intact for anyone using the previous version until they choose to relaunch.
let manager = FileManager.default
let parent = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true).appendingPathComponent("build", isDirectory: true)
let stage = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let source = stage.appendingPathComponent("PimTap.app", isDirectory: true)
func isPimTap(_ url: URL) -> Bool {
    guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
          let bundle = Bundle(url: url) else { return false }
    return bundle.bundleIdentifier == "org.pimtap.app" && bundle.executableURL?.lastPathComponent == "PimTap"
}
guard stage.lastPathComponent.hasPrefix(".package."), stage.deletingLastPathComponent().path == parent.path,
      (try? stage.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
      destination.path == parent.appendingPathComponent("PimTap.app").path,
      isPimTap(source) else { throw CocoaError(.fileWriteInvalidFileName) }
if manager.fileExists(atPath: destination.path) {
    guard isPimTap(destination) else { throw CocoaError(.fileWriteFileExists) }
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: "org.pimtap.app")
        .contains { !$0.isTerminated && $0.bundleURL?.path == destination.path }
    _ = try manager.replaceItemAt(destination, withItemAt: source, options: .usingNewMetadataOnly)
    if running { print("旧版 PimTap 仍在运行。请先从菜单栏退出 PimTap，再打开新包。双击已运行的应用只会唤起旧版。") }
} else {
    try manager.moveItem(at: source, to: destination)
}
try manager.removeItem(at: stage.appendingPathComponent("PimTap.iconset"))
guard rmdir(stage.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
