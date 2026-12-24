import AppKit

enum InstallLocation {
    static func needsReminder(bundle: URL, identifier: String?, background: Bool,
                              home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard !background, identifier == "org.pimtap.app", bundle.pathExtension == "app" else { return false }
        let app = bundle.standardizedFileURL.resolvingSymlinksInPath()
        let roots = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                     home.appendingPathComponent("Applications", isDirectory: true)]
        return !roots.contains { app.isInside($0.resolvingSymlinksInPath()) }
    }

    // A translocated bundle disappears on quit. Direct the user back to the original download.
    static func isTranslocated(_ url: URL) -> Bool {
        url.pathComponents.contains("AppTranslocation")
    }

    @MainActor static func reminder(translocated: Bool = false) -> Dialog {
        let action = translocated ? L.text("installLocation.openApplications") : L.text("installLocation.reveal")
        let detail = translocated ? L.text("installLocation.translocated") : L.text("installLocation.detail")
        let dialog = Dialog(L.text("installLocation.title"), size: NSSize(width: 486, height: 220),
                            confirm: action, floating: true)
        dialog.ok.prominenceFollowsFocus = true
        dialog.cancel.prominenceFollowsFocus = true
        dialog.cancel.title = L.text("installLocation.continue")
        dialog.layoutFloatingActions()
        dialog.addHeading(image: Style.icon("folder", size: 22), detail: detail, height: 92)
        dialog.routeReview()
        return dialog
    }
}
