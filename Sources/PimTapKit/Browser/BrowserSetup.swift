import AppKit

struct BrowserSetup {
    enum SetupError: Error { case unavailable, unrelated }
    let support: URL
    let executable: URL
    let resources: URL

    init(support: URL, executable: URL, resources: URL) {
        self.support = support
        self.executable = executable
        self.resources = resources
    }

    static var bundled: BrowserSetup? {
        // The legacy native messaging manifest belongs to the installed app.
        guard !AppLocations.current.development, let executable = Bundle.main.executableURL,
              let resources = Bundle.main.resourceURL else { return nil }
        return .init(support: AppLocations.current.support, executable: executable, resources: resources)
    }

    var extensionFolder: URL { AppLocations(support: support).bridge }

    func manifest(_ browser: Browser) throws -> URL {
        guard browser != .safari else { throw SetupError.unavailable }
        let path = browser == .chrome ? "Google/Chrome" : "Microsoft Edge"
        return support.appendingPathComponent(path + "/NativeMessagingHosts/" + NativeMessaging.name + ".json")
    }

    private func configuration(at url: URL) -> [String: Any]? {
        guard url.resolvingSymlinksInPath().localPath == url.localPath,
              let file = DiskObject.read(url), file.kind == .file, !file.isPlaceholder, file.size <= 65536,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func owns(_ url: URL) -> Bool {
        guard let value = configuration(at: url) else { return false }
        return value["name"] as? String == NativeMessaging.name && value["allowed_origins"] as? [String] == [NativeMessaging.origin]
    }

    private func checkFolder(_ folder: URL) throws {
        // Check existing ancestors before creating any missing subfolders.
        var current = folder
        while current.isInside(support) {
            var info = stat()
            if lstat(current.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR,
                      current.resolvingSymlinksInPath().localPath == current.localPath else { throw SetupError.unavailable }
                return
            }
            guard errno == ENOENT && current.path != "/" else { throw SetupError.unavailable }
            current.deleteLastPathComponent()
        }
    }

    private func checkExtension(_ origin: URL, files: [String]) throws {
        try checkFolder(extensionFolder)
        let manager = FileManager.default
        guard manager.fileExists(atPath: extensionFolder.path) else { return }
        let entries = try manager.contentsOfDirectory(atPath: extensionFolder.path).filter { $0 != ".DS_Store" }
        guard !entries.isEmpty else { return }
        // Only update an unpacked extension bearing our bundled public key.
        guard let key = configuration(at: origin.appendingPathComponent("manifest.json"))?["key"] as? String,
              !key.isEmpty, configuration(at: extensionFolder.appendingPathComponent("manifest.json"))?["key"] as? String == key
        else { throw SetupError.unrelated }
        for file in files where entries.contains(file) {
            guard let disk = DiskObject.read(extensionFolder.appendingPathComponent(file)),
                  disk.kind == .file, !disk.isPlaceholder else { throw SetupError.unrelated }
        }
    }

    func installed(_ browser: Browser) -> Bool {
        guard let location = try? manifest(browser) else { return false }
        return owns(location)
    }

    func remove(_ browser: Browser) throws {
        let url = try manifest(browser)
        guard owns(url) else { throw SetupError.unrelated }
        try FileManager.default.removeItem(at: url)
    }

    // Used by the isolated legacy integration fixture. PimTap ships no extension.
    func install(_ browser: Browser) throws {
        let manager = FileManager.default
        let url = try manifest(browser)
        let hosts = url.deletingLastPathComponent()
        try checkFolder(hosts)
        var info = stat()
        if lstat(url.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, owns(url) else { throw SetupError.unrelated }
        } else if errno != ENOENT { throw SetupError.unavailable }
        let origin = resources.appendingPathComponent("BrowserExtension", isDirectory: true)
        let files = ["manifest.json", "tabs.js", "worker.js", "options.html", "options.js"]
        try checkExtension(origin, files: files)
        let contents = try files.map { try Data(contentsOf: origin.appendingPathComponent($0)) }
        try manager.createDirectory(at: extensionFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard extensionFolder.resolvingSymlinksInPath().localPath == extensionFolder.localPath else { throw SetupError.unavailable }
        for (name, data) in zip(files, contents) {
            try data.write(to: extensionFolder.appendingPathComponent(name), options: .atomic)
        }
        let config: [String: Any] = ["name": NativeMessaging.name, "description": L.text("browserSetup.pimtapBridgeForLocalTabs"),
                                     "path": executable.path, "type": "stdio", "allowed_origins": [NativeMessaging.origin]]
        try manager.createDirectory(at: hosts, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
    }
}
