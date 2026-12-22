import Foundation

/// Read only the two supported lists and scalar metadata. In particular, ignore
/// project groups, IDE installation paths, frame state and arbitrary nested maps.
private final class RecentProjectsParser: NSObject, XMLParserDelegate {
    private var fields: [String] = []
    private var manager = false
    private var listName = ""
    private var pending: ProjectRecord?
    private var recent: [ProjectRecord] = []
    private var details: [ProjectRecord] = []
    private let managers = ["RecentProjectsManager", "RecentProjectsManagerBase", "RecentSolutionsManager"]

    func read(_ data: Data) -> [ProjectRecord]? {
        guard let text = String(data: data, encoding: .utf8), !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY") else { return nil }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        guard parser.parse(), !Task.isCancelled else { return nil }
        // Older versions keep an ordered list separately. Metadata wins when
        // present, including for paths also in the legacy list.
        return details + recent
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard !Task.isCancelled, fields.count < 48, details.count + recent.count < 10_000 else {
            parser.abortParsing()
            return
        }
        fields.append(element)
        guard fields.first == "application" else { return }
        if fields.count == 2 && element == "component" {
            manager = managers.contains(attributes["name"] ?? "")
        }
        guard manager else { return }
        if fields.count == 3 && element == "option" { listName = attributes["name"] ?? "" }
        switch listName {
        case "additionalInfo":
            if fields.count == 5 && fields.suffix(2) == ["map", "entry"], let key = attributes["key"] {
                pending = ProjectRecord(path: key)
            }
            guard fields.count == 8 && fields.suffix(3) == ["value", "RecentProjectMetaInfo", "option"],
                  let key = attributes["name"], let value = attributes["value"] else { return }
            if ["customProjectName", "displayName", "projectName"].contains(key) {
                let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty && name.rangeOfCharacter(from: .controlCharacters) == nil && (pending?.name == nil || key == "customProjectName") {
                    pending?.name = String(name.prefix(240))
                }
            } else if ["activationTimestamp", "projectOpenTimestamp", "lastOpenedTimestamp"].contains(key),
                      let timestamp = Int64(value), timestamp > 0 {
                let seconds = TimeInterval(timestamp) / (timestamp > 100_000_000_000 ? 1000 : 1)
                let date = Date(timeIntervalSince1970: seconds)
                if date > (pending?.lastUsed ?? .distantPast) && date <= Date().addingTimeInterval(86400) {
                    pending?.lastUsed = date
                }
            }
        case "recentPaths", "recentProjects", "recentSolutions":
            if fields.count == 5 && fields.suffix(2) == ["list", "option"], let value = attributes["value"] {
                recent.append(ProjectRecord(path: value))
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if fields.count == 5 && element == "entry", let pending {
            details.append(pending)
            self.pending = nil
        }
        if fields.count == 3 { listName = "" }
        if fields.count == 2 { manager = false }
        if !fields.isEmpty { fields.removeLast() }
    }
}

enum JetBrainsHistory {
    static let toolbox = "com.jetbrains.toolbox"
    private static let products = [
        "com.jetbrains.intellij": "IntelliJIdea", "com.jetbrains.intellij.ce": "IdeaIC",
        "com.jetbrains.pycharm": "PyCharm", "com.jetbrains.pycharm.ce": "PyCharmCE",
        "com.jetbrains.webstorm": "WebStorm", "com.jetbrains.phpstorm": "PhpStorm",
        "com.jetbrains.goland": "GoLand", "com.jetbrains.clion": "CLion",
        "com.jetbrains.rider": "Rider", "com.jetbrains.rubymine": "RubyMine",
        "com.jetbrains.datagrip": "DataGrip", "com.jetbrains.dataspell": "DataSpell",
        "com.jetbrains.rustrover": "RustRover", "com.jetbrains.aqua": "Aqua",
        "com.jetbrains.appcode": "AppCode", "com.jetbrains.writerside": "Writerside",
    ]

    static func supports(_ id: String) -> Bool { id == toolbox || products[id] != nil }

    static func editor(_ app: DiskObject) -> ProjectEditor? {
        guard let id = app.bundleID?.lowercased(), let prefix = products[id] else { return nil }
        let product = app.url.appendingPathComponent("Contents/Resources/product-info.json")
        let info = JetBrainsHistory.data(at: product, limit: 4 * 1024 * 1024).flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
        let version = info?["version"] as? String ?? AppCatalog.info(at: app.url)?["CFBundleShortVersionString"] as? String ?? ""
        let major = version.split(separator: ".").prefix(2).joined(separator: ".")
        let selector = info?["dataDirectoryName"] as? String ?? prefix + major
        // The config name comes from the installed product, never from the history.
        guard selector.hasPrefix(prefix), selector.dropFirst(prefix.count).range(of: #"^20[0-9]{2}\.[0-9]{1,2}(\.[0-9]+)?$"#,
                                                                                 options: .regularExpression) != nil else { return nil }
        let name = info?["name"] as? String ?? app.title
        return ProjectEditor(provider: .jetBrains, app: app, selector: selector, name: name, version: version)
    }

    static func parse(_ data: Data) -> [ProjectRecord]? { RecentProjectsParser().read(data) }

    // Both the installed IDE's product metadata and recent files must be small,
    // local regular files. Avoid symlink traversal and reads of cloud placeholders.
    static func data(at url: URL, limit: Int) -> Data? {
        guard url.localPath == url.resolvingSymlinksInPath().localPath,
              let file = DiskObject.read(url), file.kind == .file, !file.isPlaceholder,
              file.size > 0, file.size <= limit else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count == file.size, file.refreshed() == file else { return nil }
        return data
    }

    static func records(for ide: ProjectEditor, home: URL) -> [ProjectRecord]? {
        let root = home.appendingPathComponent("Library/Application Support/JetBrains", isDirectory: true)
        let options = root.appendingPathComponent(ide.selector, isDirectory: true).appendingPathComponent("options", isDirectory: true)
        let names = ide.selector.hasPrefix("Rider") ? ["recentSolutions.xml", "recentProjects.xml"] : ["recentProjects.xml"]
        for name in names {
            guard let data = Self.data(at: options.appendingPathComponent(name), limit: 8 * 1024 * 1024) else { continue }
            if let records = Self.parse(data) { return records }
        }
        return nil
    }
}
