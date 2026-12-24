import Darwin
import Foundation

struct AppLocations: Sendable {
    static let current = AppLocations(
        support: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
        development: Bundle.main.bundleIdentifier == "org.pimtap.app.dev" ||
            (Bundle.main.bundleIdentifier == nil && Bundle.main.executableURL?.lastPathComponent == "PimTap"))
    let support: URL
    let development: Bool

    init(support: URL, development: Bool = false) {
        self.support = support
        self.development = development
    }

    var name: String { development ? "PimTap Dev" : "PimTap" }
    var data: URL { support.appendingPathComponent(name, isDirectory: true) }
    var bridge: URL { data.appendingPathComponent("Bridge", isDirectory: true) }
    var socket: URL { data.appendingPathComponent("tabs.sock", isDirectory: false) }
    private static let preferenceFiles = ["settings.json", "ranking.key", "ranking.json"]

    private func hasExistingData() throws -> Bool {
        var info = stat()
        guard lstat(data.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadNoPermission)
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
              data.resolvingSymlinksInPath().localPath == data.localPath else { throw CocoaError(.fileReadNoPermission) }
        for name in Self.preferenceFiles {
            let path = data.appendingPathComponent(name).path
            if lstat(path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid() else { throw CocoaError(.fileReadNoPermission) }
            } else if errno != ENOENT { throw CocoaError(.fileReadNoPermission) }
        }
        return true
    }

    // Only the main app imports preferences. Never move the old directory or
    // copy its extension, sockets, browser manifests or unrelated files.
    func importPreviousSettings() throws {
        if try hasExistingData() { return }
        guard !development else { return }
        // The newest installation owns the entire snapshot. An empty directory
        // or a missing ranking file must never revive older settings or history.
        for name in ["Keyaroo", "MacLauncher"] {
            let previous = support.appendingPathComponent(name, isDirectory: true)
            var info = stat()
            if lstat(previous.path, &info) != 0 {
                if errno == ENOENT { continue }
                throw CocoaError(.fileReadNoPermission)
            }
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
                  previous.resolvingSymlinksInPath().localPath == previous.localPath else { return }
            try importSnapshot(from: previous)
            return
        }
    }

    // An absent file is optional. A file that exists but cannot be verified
    // must block the import so a subsequent launch can retry the full snapshot.
    private func snapshotFiles(in previous: URL) throws -> [DiskObject] {
        var info = stat()
        return try Self.preferenceFiles.compactMap { name -> DiskObject? in
            let url = previous.appendingPathComponent(name, isDirectory: false)
            if lstat(url.path, &info) != 0 {
                if errno == ENOENT { return nil }
                throw CocoaError(.fileReadNoPermission)
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
                  let file = DiskObject.read(url), file.kind == .file, !file.isPlaceholder else {
                throw CocoaError(.fileReadNoPermission)
            }
            return file
        }
    }

    private func importSnapshot(from previous: URL) throws {
        let manager = FileManager.default
        let files = try snapshotFiles(in: previous)
        guard !files.isEmpty else { return }
        let stage = support.appendingPathComponent(".pimtap-import-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: stage) }
        for file in files {
            let destination = stage.appendingPathComponent(file.url.lastPathComponent, isDirectory: false)
            try manager.copyItem(at: file.url, to: destination)
            guard DiskObject.read(destination)?.kind == .file else {
                throw CocoaError(.fileReadUnknown)
            }
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            if destination.lastPathComponent == "settings.json" {
                _ = try Preferences.read(from: destination)
            }
        }
        guard try snapshotFiles(in: previous) == files else { throw CocoaError(.fileReadUnknown) }
        // Publish all files together. Another process may already have started.
        if renamex_np(stage.path, data.path, UInt32(RENAME_EXCL)) != 0 {
            guard errno == EEXIST, try hasExistingData() else { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
