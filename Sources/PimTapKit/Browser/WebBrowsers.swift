import AppKit
import UniformTypeIdentifiers

/// Browser choices are independent of the profiles used for search. Launch
/// Services can also return link handlers with no general-purpose browser UI.
@MainActor
enum WebBrowsers {
    static func installed() -> [DiskObject] {
        let workspace = NSWorkspace.shared
        let http = URL(string: "http://example.org/")!
        let https = URL(string: "https://example.org/")!
        let system = workspace.urlForApplication(toOpen: https)
        let handlers = Set(workspace.urlsForApplications(toOpen: http))
            .intersection(workspace.urlsForApplications(toOpen: https))
            .intersection(workspace.urlsForApplications(toOpen: UTType.html))
        let ordered = handlers.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var seen = Set<String>()
        return ([system].compactMap { $0 } + ordered).compactMap { url in
            guard url.isFileURL, url.pathExtension.lowercased() == "app",
                  let app = AppCatalog.application(at: url)?.object.local, let id = app.bundleID,
                  !seen.contains(id), let executable = Bundle(url: app.url)?.executableURL,
                  FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
            // These apps register generic HTTP and HTML handlers for embedded
            // views. Respect an explicit macOS default even in that case.
            if url != system && ["com.t3tools.t3code", "com.quark.clouddrive.desktop"].contains(id) { return nil }
            seen.insert(id)
            return app
        }
    }

    /// Only an installed app with the supported bundle identifier can supply a search entry.
    /// Preserve the search order independently of the default browser used to open links.
    static func searchSources(in installed: [DiskObject]) -> [(browser: Browser, app: DiskObject)] {
        Browser.allCases.compactMap { browser in
            guard let app = installed.first(where: { $0.kind == .app && $0.bundleID == browser.bundleID }) else { return nil }
            return (browser, app)
        }
    }

    static func ordered(_ installed: [DiskObject], preferredID: String?) -> [DiskObject] {
        guard let preferredID, let index = installed.firstIndex(where: { $0.bundleID == preferredID }), index != 0 else { return installed }
        var result = installed
        result.insert(result.remove(at: index), at: 0)
        return result
    }
}
