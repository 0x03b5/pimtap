import AppKit

/// Launch Services disallows a second instance. The helper waits for the original
/// process (including its Carbon hot key registrations) to exit before reopening.
enum AppRestart {
    static func helper(bundle: URL, pid: pid_t) -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Arguments are positional. The path is never evaluated as shell source.
        task.arguments = ["-c", """
            n=0
            while kill -0 "$1" 2>/dev/null; do
                n=$((n+1))
                [ "$n" -le 300 ] || exit 1
                /bin/sleep 0.1
            done
            exec /usr/bin/open -g "$2" --args --background
            """, "pimtap-reopen", String(pid), bundle.path]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        return task
    }

    @MainActor static func run() {
        let bundle = Bundle.main.bundleURL
        do {
            guard bundle.pathExtension == "app", !InstallLocation.isTranslocated(bundle),
                  let url = Bundle.main.executableURL, FileManager.default.isExecutableFile(atPath: url.path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            try helper(bundle: bundle, pid: getpid()).run()
            NSApp.terminate(nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = L.text("pimTapDelegate.restartFailed")
            alert.informativeText = L.text("pimTapDelegate.restartHint", AppLocations.current.name)
            alert.runModal()
        }
    }
}
