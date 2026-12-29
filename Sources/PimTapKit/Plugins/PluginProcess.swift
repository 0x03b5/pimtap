import AppKit
import Security

// Marketplace approval binds the bytes. Check the actual sandbox profile before spawning them.
extension PluginRelease {
    func verifyCode(at url: URL) throws {
        var code: SecStaticCode?
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let fields = info as? [String: Any], fields[kSecCodeInfoIdentifier as String] as? String == command.id,
              let profile = fields[kSecCodeInfoEntitlementsDict as String] as? [String: Bool] else { throw PluginError.damaged }
        var allowed = ["com.apple.security.app-sandbox": true]
        if command.network { allowed["com.apple.security.network.client"] = true }
        guard profile == allowed else { throw PluginError.damaged }
    }
}

/// The pipe carries focus and explicit paste signals, never pasteboard content or credentials.
@MainActor
final class PluginProcess {
    private let process = Process()
    private let input = Pipe()
    private(set) var running = false
    var onExit: ((Bool) -> Void)?

    let command: PluginCommand
    init(executable: URL, command: PluginCommand) {
        self.command = command
        process.executableURL = executable
        process.arguments = ["-AppleLanguages", "(\(L.language))"]
        process.environment = ["PATH": "/usr/bin:/bin", "PIMTAP_LANGUAGE": L.language]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.terminationHandler = { [weak self] process in
            let success = process.terminationReason == .exit && process.terminationStatus == 0
            Task { @MainActor in
                self?.running = false
                self?.onExit?(success)
            }
        }
    }

    func start() throws {
        try process.run()
        running = true
    }
    func focus() { try? input.fileHandleForWriting.write(contentsOf: Data([1])) }
    func pasteFromHistory(_ clip: Clip) -> Bool {
        guard running, command.id == "org.pimtap.chat", command.version >= 3,
              ClipBoard.write(clip, to: .general, rich: false) else { return false }
        // Bind this explicit action to the item just written. Never send its bytes over the pipe.
        let count = UInt64(NSPasteboard.general.changeCount).littleEndian
        let signal = withUnsafeBytes(of: count) { Data([2]) + Data($0) }
        return (try? input.fileHandleForWriting.write(contentsOf: signal)) != nil
    }
    func disconnect() { try? input.fileHandleForWriting.close() }
    func stop() {
        onExit = nil
        disconnect()
        if process.isRunning { process.terminate() }
    }
}

extension PimTapController {
    func openPlugin(_ command: PluginCommand) {
        let registry = store.plugins
        guard hasSession, !suspended, openDialog == nil, pluginProcess == nil, !executing, !field.isComposing,
              registry.active.contains(command), let release = registry.installed[command.id] else { return }
        do {
            let url = try registry.executable(for: release)
            try release.verifyCode(at: url)
            let plugin = PluginProcess(executable: url, command: command)
            plugin.onExit = { [weak self, weak plugin] success in
                guard let self, let plugin, pluginProcess === plugin else { return }
                pluginProcess = nil
                resume()
                if !success {
                    store.diagnostics.record(.pluginUnexpectedExit)
                    view.notice(L.text("pluginProcess.pluginQuitUnexpectedlyCheckIts"))
                }
            }
            try plugin.start()
            pluginProcess = plugin
            suspendPanel()
        } catch {
            store.diagnostics.record(.pluginLaunchFailed, code: (error as NSError).code)
            view.notice(L.text("pluginProcess.canTStartPluginRemove"))
        }
    }
}
