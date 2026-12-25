import Darwin
import Foundation

struct FileIdentity: Codable, Hashable, Sendable {
    let volume: String
    let node: UInt64
    let created: Int64
    let nanos: Int

    init?(url: URL, info: stat, parentVolume: String? = nil) {
        guard info.st_ino != 0 else { return nil }
        if let parentVolume { volume = parentVolume }
        else {
            guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeIsLocalKey]),
                  values.volumeIsLocal == true, let uuid = values.volumeUUIDString else { return nil }
            volume = uuid
        }
        node = info.st_ino
        created = Int64(info.st_birthtimespec.tv_sec)
        nanos = info.st_birthtimespec.tv_nsec
    }
}

struct DiskObject: Codable, Hashable, Sendable {
    let url: URL
    let identity: FileIdentity
    let kind: Kind
    let title: String
    let bundleID: String?
    let modified: Date
    let size: Int64
    let isPlaceholder: Bool
    let isExecutable: Bool

    var id: String {
        if let bundleID { return "app/\(bundleID)/\(url.path)" }
        return "\(kind.rawValue)/\(identity.volume)/\(identity.node)/\(identity.created).\(identity.nanos)/\(url.localPath)"
    }

    var isCurrentApplication: Bool {
        kind == .app && bundleID == Bundle.main.bundleIdentifier && url.localPath == Bundle.main.bundleURL.localPath
    }

    var isHidden: Bool { url.pathComponents.contains { $0.hasPrefix(".") } }
    var canRemember: Bool { !isHidden && !isPlaceholder }
    var isSafeToOpen: Bool {
        guard !isPlaceholder else { return false }
        guard kind == .file else { return true }
        let risky = ["app", "command", "terminal", "workflow", "scpt", "scptd", "applescript", "action", "webloc", "inetloc",
                     "pkg", "mpkg", "dmg", "mobileconfig", "sh", "bash", "zsh", "tool", "url", "jar", "shortcut"]
        return !isExecutable && !risky.contains(url.pathExtension.lowercased())
    }

    static func read(_ url: URL, appID: String? = nil, name: String? = nil,
                     parent: (device: dev_t, volume: String)? = nil) -> DiskObject? {
        guard url.isFileURL, !url.path.utf8.contains(0) else { return nil }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        if let parent, info.st_dev != parent.device { return nil }
        guard type == S_IFDIR || type == S_IFREG, let identity = FileIdentity(url: url, info: info, parentVolume: parent?.volume) else { return nil }
        if appID != nil && (type != S_IFDIR || url.pathExtension.lowercased() != "app") { return nil }
        let kind: Kind = appID != nil ? .app : type == S_IFDIR ? .folder : .file
        return DiskObject(
            url: url, identity: identity, kind: kind, title: name ?? (url.path == "/" ? "/" : url.lastPathComponent),
            bundleID: appID,
            modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9),
            size: info.st_size, isPlaceholder: (info.st_flags & UInt32(SF_DATALESS)) != 0,
            isExecutable: type == S_IFREG && (info.st_mode & 0o111 != 0)
        )
    }

    func refreshed() -> DiskObject? {
        guard let current = Self.read(url, appID: bundleID, name: title), current.kind == kind, current.identity == identity else { return nil }
        if let bundleID, AppCatalog.info(at: url)?["CFBundleIdentifier"] as? String != bundleID { return nil }
        return current
    }
}

extension URL {
    var localPath: String {
        for alias in ["/tmp", "/var", "/etc"] where path == alias || path.hasPrefix(alias + "/") {
            return "/private" + path
        }
        return path
    }

    func isInside(_ root: URL, ignoringCase: Bool = false) -> Bool {
        let base = ignoringCase ? root.localPath.lowercased() : root.localPath
        let current = ignoringCase ? localPath.lowercased() : localPath
        return current == base || current.hasPrefix(base == "/" ? "/" : base + "/")
    }
}

struct FilePolicy: Sendable, Equatable {
    enum Access { case selected, home, path }
    let roots: [URL]
    var excludes: [URL] = []
    var excludedSuffixes: Set<String> = []
    var excludedFolders: Set<String> = ["node_modules", "DerivedData", "__pycache__"]
    var boundRoots: [DiskObject] = []
    var access: Access = .selected

    var forPathBrowsing: FilePolicy {
        var policy = self
        policy.access = .path
        return policy
    }

    // A replacement directory (or a new disk mounted at the same path) does not
    // inherit a previous choice, including when a broader search root overlaps it.
    func verified() -> FilePolicy {
        let invalid = boundRoots.filter { $0.refreshed() == nil || $0.url.resolvingSymlinksInPath().localPath != $0.url.localPath }.map(\.url)
        let remaining = roots.filter { url in !invalid.contains(where: { url.isInside($0) }) }
        return FilePolicy(roots: remaining, excludes: excludes + invalid, excludedSuffixes: excludedSuffixes,
                          excludedFolders: excludedFolders, access: access)
    }

    // Home search includes standard user folders. Library still requires a selected
    // root or a path typed by the user. macOS permissions apply in every mode.
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let protected = ["Desktop", "Documents", "Downloads", "Library", "Pictures", "Movies", "Music"].map {
        home.appendingPathComponent($0, isDirectory: true)
    }
    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "xcodeproj", "xcworkspace", "photoslibrary", "photolibrary", "plugin", "kext",
        "appex", "pkg", "rtfd", "pages", "numbers", "key", "playground", "prefpane", "saver", "workflow",
    ]

    func allowed(_ url: URL, showHidden: Bool = false, folder: Bool = false) -> Bool {
        guard url.isFileURL, !url.pathComponents.contains(".."), !url.path.utf8.contains(0),
              access == .path || roots.contains(where: { url.isInside($0) }),
              !excludes.contains(where: { url.isInside($0, ignoringCase: true) }) else { return false }
        if access != .path && Self.protected.contains(where: { protectedRoot in
            (access == .selected || protectedRoot.lastPathComponent == "Library") &&
            url.isInside(protectedRoot, ignoringCase: true) && !roots.contains { $0.isInside(protectedRoot) && url.isInside($0) }
        }) { return false }
        let components = url.pathComponents
        if !showHidden && components.contains(where: { $0.hasPrefix(".") }) { return false }
        if !folder && excludedSuffixes.contains(url.pathExtension.lowercased()) { return false }
        if components.dropLast(folder ? 0 : 1).contains(where: { excludedFolders.contains($0) }) { return false }
        if components.dropLast(folder ? 0 : 1).contains(where: { Self.packageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }) { return false }
        return true
    }

    func verifiedFile(_ disk: DiskObject) -> DiskObject? {
        guard let current = resolve(disk.url, showHidden: disk.isHidden), current.identity == disk.identity,
              current.kind == disk.kind, current.isPlaceholder == disk.isPlaceholder,
              current.isSafeToOpen == disk.isSafeToOpen else { return nil }
        return current
    }

    func resolve(_ url: URL, within folder: DiskObject? = nil, showHidden: Bool = false) -> DiskObject? {
        guard allowed(url, showHidden: showHidden),
              !boundRoots.contains(where: { url.isInside($0.url, ignoringCase: true) && $0.refreshed() == nil }),
              url.resolvingSymlinksInPath().localPath == url.localPath,
              let object = DiskObject.read(url), allowed(url, showHidden: showHidden, folder: object.kind == .folder) else { return nil }
        if let folder, !url.isInside(folder.url) || object.identity.volume != folder.identity.volume { return nil }
        if object.kind == .folder && (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != false { return nil }
        return object
    }
}
