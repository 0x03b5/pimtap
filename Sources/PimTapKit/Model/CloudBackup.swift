import CryptoKit
import Darwin
import Foundation

// Stored only in settings.json. Retention is based on the local receipts for
// this folder, never a glob of files that might belong to a different Mac.
struct CloudBackup: Codable, Equatable, Sendable {
    struct Snapshot: Codable, Equatable, Sendable {
        let id: UUID
        let created: Date
        let identity: FileIdentity
        let digest: Data
        let skipped: Int

        static func name(_ id: UUID, _ created: Date) -> String {
            let stamp = created.ISO8601Format().replacingOccurrences(of: ":", with: "-")
            return "PimTap-\(stamp)-\(id.uuidString).json"
        }
        var name: String { Self.name(id, created) }
    }

    enum Problem: String, Error {
        case folder = "请在 iCloud 云盘中选择已下载的专用文件夹。"
        case unavailable = "备份目录已变化或不可用，请检查 iCloud 云盘并重新选择。"

        var displayName: String {
            switch self {
            case .folder: L.text("cloudBackup.chooseADedicatedDownloadedFolder")
            case .unavailable: L.text("cloudBackup.backupFolderChangedOrUnavailable")
            }
        }
    }
    static let limit = 10
    let directory: URL
    let identity: FileIdentity
    // Existing installations only consented to backing up general preferences.
    var includeLocations: Bool?
    var includeExclusions: Bool?
    private(set) var history: [Snapshot] = []

    // A starting location for the system picker only. Never create this path
    // or use it to decide whether a selected folder belongs to iCloud.
    static var driveHint: URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func isCloudFolder(_ url: URL) -> Bool {
        FileManager.default.isUbiquitousItem(at: url)
    }

    private static func folder(_ url: URL, excluding settings: URL, check: (URL) -> Bool) -> FileIdentity? {
        guard url.isFileURL, !url.isInside(settings, ignoringCase: true),
              url.resolvingSymlinksInPath().localPath == url.localPath,
              let disk = DiskObject.read(url), disk.kind == .folder, !disk.isPlaceholder, check(url) else { return nil }
        return disk.identity
    }

    init(directory: URL, excluding settings: URL, check: (URL) -> Bool = isCloudFolder) throws {
        guard let identity = Self.folder(directory, excluding: settings, check: check) else { throw Problem.folder }
        self.directory = directory
        includeLocations = true
        includeExclusions = true
        self.identity = identity
    }

    func save(_ plan: SharedPreferences.Export, excluding settings: URL, force: Bool,
              check: (URL) -> Bool = isCloudFolder) throws -> Self {
        guard Self.folder(directory, excluding: settings, check: check) == identity else { throw Problem.unavailable }
        let bytes = try plan.file(including: IndexSet(plan.rows.indices)).encoded()
        let digest = Data(SHA256.hash(data: bytes))
        if !force, let last = history.first, last.digest == digest,
           let disk = DiskObject.read(directory.appendingPathComponent(last.name)), disk.identity == last.identity,
           disk.isPlaceholder || Self.matches(disk, digest: digest) { return self }

        let id = UUID(), created = Date()
        let file = directory.appendingPathComponent(Snapshot.name(id, created), isDirectory: false)
        try Task.checkCancellation()
        try PreferenceStore.writePrivate(bytes, to: file, replace: false)
        guard let disk = DiskObject.read(file), disk.kind == .file else { throw SharedPreferences.Problem.save }
        var result = self
        result.history.insert(Snapshot(id: id, created: created, identity: disk.identity, digest: digest, skipped: plan.skipped), at: 0)
        // A renamed, modified, evicted or replaced version is left to the user.
        for old in result.history.dropFirst(Self.limit) {
            let url = directory.appendingPathComponent(old.name, isDirectory: false)
            guard !Task.isCancelled, let previous = DiskObject.read(url), previous.identity == old.identity,
                  Self.matches(previous, digest: old.digest), previous.refreshed() == previous else { continue }
            unlink(url.path)
        }
        result.history = Array(result.history.prefix(Self.limit))
        return result
    }

    private static func matches(_ disk: DiskObject, digest: Data) -> Bool {
        guard disk.kind == .file, !disk.isPlaceholder, let bytes = try? SharedPreferences.readBytes(disk.url) else { return false }
        return Data(SHA256.hash(data: bytes)) == digest
    }
}

// Serialize disk I/O outside AppKit. A settings change during a write queues
// another pass against the newly saved receipt instead of racing that write.
private actor BackupWriter {
    func write(_ prefs: Preferences, apps: [Item], directory: URL, force: Bool,
               check: @Sendable (URL) -> Bool) throws -> CloudBackup {
        guard let backup = prefs.cloudBackup else { throw CloudBackup.Problem.unavailable }
        let plan = SharedPreferences.Export(prefs, applications: apps, includeConfiguration: true,
                                            includeLocations: backup.includeLocations == true, includeExclusions: backup.includeExclusions == true)
        return try backup.save(plan, excluding: directory, force: force, check: check)
    }
}

@MainActor
final class BackupController {
    private let store: PreferenceStore
    private let writer = BackupWriter()
    private let check: @Sendable (URL) -> Bool
    private var pending: Task<Void, Never>?
    private var writing = false
    private var queued = false
    private var manual = false
    private var savingReceipt = false
    var applicationIndex: () -> [Item]? = { nil }
    var onStatus: (() -> Void)?
    private(set) var status: String? { didSet { onStatus?() } }

    init(store: PreferenceStore, check: @escaping @Sendable (URL) -> Bool = CloudBackup.isCloudFolder) {
        self.store = store
        self.check = check
        store.didChange = { [weak self] in self?.schedule() }
    }

    func schedule(now: Bool = false) {
        guard !savingReceipt else { return }
        guard !store.readOnly, store.value.cloudBackup != nil else {
            pending?.cancel()
            queued = false
            manual = false
            status = nil
            return
        }
        manual = manual || now
        if writing { queued = true; return }
        pending?.cancel()
        pending = Task { [weak self] in
            if !now { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled, let self else { return }
            await run()
        }
    }

    private func run() async {
        guard let destination = store.value.cloudBackup else { return }
        guard let apps = applicationIndex() else {
            status = L.text("cloudBackup.backupWillStartWhenApp")
            return
        }
        writing = true
        let force = manual
        manual = false
        status = L.text("cloudBackup.writingBackup")
        defer {
            writing = false
            if queued { queued = false; schedule(now: manual) }
        }
        do {
            let result = try await writer.write(store.value, apps: apps, directory: store.directory, force: force, check: check)
            guard !Task.isCancelled, destination == store.value.cloudBackup else { return }
            if result != destination {
                savingReceipt = true
                let saved = store.update { $0.cloudBackup = result }
                savingReceipt = false
                guard saved else { status = L.text("cloudBackup.fileSavedButTheBackup"); return }
            }
            status = nil
        } catch {
            guard !Task.isCancelled, destination == store.value.cloudBackup else { return }
            store.diagnostics.record(.backupFailed, code: (error as NSError).code)
            status = (error as? CloudBackup.Problem)?.displayName ?? (error as? SharedPreferences.Problem)?.displayName ?? L.text("cloudBackup.backupFailedCheckIcloudDrive")
        }
    }
}
