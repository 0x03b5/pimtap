import AppKit
import PimTapLocalization
import UniformTypeIdentifiers

struct FinderApplication: Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable { case editor, xcode, terminal }
    let bundleID: String
    let role: Role
    let name: String
    let app: FinderNode

    static let identifiers = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
                              "dev.zed.Zed", "dev.zed.Zed-Preview", "dev.zed.Zed-Nightly", "com.sublimetext.4",
                              "com.sublimetext.3", "com.apple.dt.Xcode"] + ApplicationIdentity.jetBrains.keys.sorted()
        + [ApplicationIdentity.terminal, ApplicationIdentity.ghostty, ApplicationIdentity.iTerm]

    static func role(for bundleID: String) -> Role? {
        let id = bundleID.lowercased()
        if id == "com.apple.dt.xcode" { return .xcode }
        if [ApplicationIdentity.terminal.lowercased(), ApplicationIdentity.ghostty, ApplicationIdentity.iTerm].contains(id) {
            return .terminal
        }
        if ApplicationIdentity.code[id] != nil || ApplicationIdentity.zed[id] != nil || ApplicationIdentity.jetBrains[id] != nil
            || id == "com.sublimetext.4" || id == "com.sublimetext.3" { return .editor }
        return nil
    }

    /// Only consult Launch Services for products we can deliver a file or folder to.
    /// Its first suitable installed copy wins. Do not enumerate user directories.
    static func installed(matching bundleIDs: [String] = identifiers) -> [Self] {
        bundleIDs.compactMap { requested in
            let urls = requested == ApplicationIdentity.terminal ? [ApplicationIdentity.systemTerminal]
                : NSWorkspace.shared.urlsForApplications(withBundleIdentifier: requested)
            for url in urls {
                guard url.pathExtension.lowercased() == "app", !url.pathComponents.contains(".Trash"),
                      !url.pathComponents.contains("AppTranslocation"),
                      let app = FinderNode(url, classify: false), app.kind == .directory, !app.placeholder,
                      let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      id.lowercased() == requested.lowercased(), let role = role(for: id),
                      let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path),
                      ApplicationIdentity.trusted(url, bundleID: id, checkingResources: false) else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                return Self(bundleID: id, role: role, name: name, app: app)
            }
            return nil
        }
    }

    var title: String {
        switch bundleID.lowercased() {
        case "com.apple.terminal": L.text("terminalApp.terminal")
        case "com.microsoft.vscode": "Visual Studio Code"
        case "com.microsoft.vscodeinsiders": "Visual Studio Code - Insiders"
        default: name
        }
    }
    var isInstalled: Bool { FinderNode(app.url, classify: false) == app }

    func target(in selection: FinderSelection) -> URL? {
        guard selection.items.count == 1, let item = selection.items.first else { return nil }
        if role == .terminal { return selection.directory?.url }
        guard !item.placeholder else { return nil }
        if item.kind == .directory { return selection.directory?.url }
        let ext = item.url.pathExtension.lowercased()
        if role == .xcode, item.kind == .package, ["xcodeproj", "xcworkspace", "playground"].contains(ext) {
            return item.url
        }
        guard item.kind == .file, selection.directory != nil else { return nil }
        let type = UTType(filenameExtension: ext)
        let text = type?.conforms(to: .text) == true || type?.conforms(to: .sourceCode) == true
            || type?.conforms(to: .json) == true || type?.conforms(to: .xml) == true
        let code = ["md", "sh", "zsh", "bash", "rs", "go", "kt", "toml", "yaml", "yml", "ts", "tsx", "jsx", "sql", "vue", "ini", "conf", "log"]
        let special = ["makefile", "dockerfile", "gemfile", "rakefile", ".gitignore", ".env", ".editorconfig", ".zshrc", ".bashrc"]
        guard text || code.contains(ext) || special.contains(item.url.lastPathComponent.lowercased()) else { return nil }
        return item.url
    }
}

@MainActor
final class FinderAppCatalog {
    private var refreshed: ContinuousClock.Instant?
    private var loading = false
    // Finder can ask for a menu before the service finishes its first scan.
    // The system terminal has a fixed, protected path and needs no LS query.
    private(set) var applications = FinderApplication.installed(matching: [ApplicationIdentity.terminal])

    /// Finder can keep the same extension process alive across app installs.
    /// Prime it on extension startup, then refresh on demand off the menu path.
    func refreshIfNeeded() {
        guard !loading, refreshed.map({ $0.duration(to: .now) >= .seconds(10) }) ?? true else { return }
        loading = true
        Task {
            if case let .applications(matches) = await FinderLink.send(.catalog) {
                applications = matches
            } else {
                applications = []
            }
            refreshed = .now
            loading = false
        }
    }
}
