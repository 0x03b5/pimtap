import AppKit
import PimTapLocalization
import UniformTypeIdentifiers

/// Finder serializes the menu. Only a tag and a selector on the principal
/// object cross that boundary. Never put a path or a command in a menu title.
@MainActor
package final class FinderMenu {
    enum Operation: Equatable { case copy, new(FinderFileType), open(FinderApplication) }
    private let catalog = FinderAppCatalog()
    private var selection: FinderSelection?
    private var nextTag = 0
    private var actions = [Int: Operation]()
    private var presentingPanel = false

    package init() { catalog.refreshIfNeeded() }

    package func make(container: Bool, target: URL?, selected: [URL]?, owner: AnyObject, selector: Selector) -> NSMenu? {
        catalog.refreshIfNeeded()
        return build(container: container, target: target, selected: selected, applications: catalog.applications,
                     owner: owner, selector: selector)
    }

    func build(container: Bool, target: URL?, selected: [URL]?, applications: [FinderApplication],
               owner: AnyObject, selector: Selector,
               appIcon: @MainActor (URL) -> NSImage = { NSWorkspace.shared.icon(forFile: $0.path) }) -> NSMenu? {
        actions.removeAll()
        let urls = container ? target.map { [$0] } : selected
        selection = nil
        guard !presentingPanel, let selection = FinderSelection(source: container ? .container : .items, urls: urls ?? [])
        else { return nil }

        func group(_ name: String, icon: String, in parent: NSMenu) -> NSMenu {
            let child = NSMenu(title: name)
            child.autoenablesItems = false
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            item.submenu = child
            parent.addItem(item)
            return child
        }
        @discardableResult
        func add(_ title: String, _ action: Operation, to menu: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            nextTag += 1
            item.tag = nextTag
            item.target = owner
            actions[nextTag] = action
            menu.addItem(item)
            return item
        }

        let root = NSMenu()
        root.autoenablesItems = false
        let brand = Bundle.main.bundleIdentifier == "org.pimtap.app.dev.finder" ? "PimTap Dev" : "PimTap"
        let menu = group(brand, icon: "hare", in: root)
        if !container {
            let copy = add(L.text("finder.copyPath"), .copy, to: menu)
            copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        }
        if selection.canCreate {
            let title = selection.singleFile ? L.text("finder.newBeside") : L.text("finder.new")
            let files = group(title, icon: "doc.badge.plus", in: menu)
            for type in FinderFileType.allCases { add(type.title, .new(type), to: files) }
        }
        let available = applications.filter { $0.target(in: selection) != nil && $0.isInstalled }
        if !available.isEmpty {
            let apps = group(L.text("finder.openIn"), icon: "arrow.up.forward.app", in: menu)
            for terminal in [false, true] {
                let rows = available.filter { ($0.role == .terminal) == terminal }
                guard !rows.isEmpty else { continue }
                if apps.numberOfItems > 0 { apps.addItem(.separator()) }
                let title: String
                if terminal { title = selection.singleFile ? L.text("finder.terminalParent") : L.text("finder.terminalHere") }
                else if selection.items.first?.kind == .package { title = L.text("finder.openProject") }
                else { title = selection.singleFile ? L.text("finder.editFile") : L.text("finder.openFolder") }
                apps.addItem(.sectionHeader(title: title))
                for app in rows {
                    let duplicate = rows.contains { $0.title == app.title && $0.app.url != app.app.url }
                    let label = duplicate ? L.text("finder.appSource", app.title, app.bundleID) : app.title
                    let item = add(label, .open(app), to: apps)
                    let icon = appIcon(app.app.url)
                    icon.size = NSSize(width: 16, height: 16)
                    item.image = icon
                }
            }
        }
        guard !actions.isEmpty else { return nil }
        self.selection = selection
        return root
    }

    /// A previous menu or a repeated callback can never act on a newer selection.
    func take(_ tag: Int, target: @autoclosure () -> URL?, selected: @autoclosure () -> [URL]?) throws -> (FinderSelection, Operation)? {
        guard let saved = selection, let action = actions[tag] else { return nil }
        selection = nil
        actions.removeAll()
        // Finder can clear its target before dispatching a background submenu
        // action. Open the original folder only if it still has the same identity.
        if saved.source == .container, case .open = action {
            guard saved.unchanged else { throw FinderFailure.changed }
        } else {
            let urls = saved.source == .container ? target().map { [$0] } : selected()
            guard FinderSelection(source: saved.source, urls: urls ?? []) == saved else { throw FinderFailure.changed }
        }
        return (saved, action)
    }

    package func perform(tag: Int, target: () -> URL?, selected: () -> [URL]?) {
        do {
            guard let (snapshot, action) = try take(tag, target: target(), selected: selected()) else { return }
            switch action {
            case .copy:
                guard let paths = snapshot.paths, Self.copy(paths, to: .general) else { throw FinderFailure.clipboard }
            case let .new(type):
                Task { await create(FinderFiles(selection: snapshot, type: type)) }
            case let .open(application):
                Task { await open(snapshot, with: application) }
            }
        } catch {
            // Let Finder finish its synchronous callback before showing a modal alert.
            Task { @MainActor in report(error) }
        }
    }

    static func copy(_ paths: String, to board: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString("1", forType: .init(ApplicationIdentity.pasteboardMarker)),
              item.setString(paths, forType: .string) else { return false }
        board.clearContents()
        return board.writeObjects([item])
    }

    private func create(_ files: FinderFiles) async {
        do {
            let created: URL
            switch await FinderLink.send(.create(files.selection, files.type)) {
            case .created(let url): created = url
            case .failure(.permission):
                let name = try await Task.detached(priority: .userInitiated) { try files.suggestedName() }.value
                guard !presentingPanel else { throw FinderFailure.permission }
                guard let url = try chooseDestination(files, name: name) else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                created = try await Task.detached(priority: .userInitiated) { try files.save(to: url) }.value
            case .failure(let failure): throw failure
            default: throw FinderFailure.service
            }
            NSWorkspace.shared.activateFileViewerSelecting([created])
        } catch { report(error) }
    }

    private func chooseDestination(_ files: FinderFiles, name: String) throws -> URL? {
        guard let directory = files.selection.directory else { throw FinderFailure.changed }
        presentingPanel = true
        defer { presentingPanel = false }
        let panel = NSSavePanel()
        panel.title = files.type.title
        panel.message = L.text("finder.confirmLocation")
        panel.prompt = L.text("finder.create")
        panel.directoryURL = directory.url
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = false
        panel.showsTagField = false
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = false
        if let type = UTType(filenameExtension: files.type.rawValue) { panel.allowedContentTypes = [type] }
        NSRunningApplication.current.activate(options: [])
        let result = panel.runModal()
        if result == .cancel { return nil }
        guard result == .OK, let url = panel.url else { throw FinderFailure.permission }
        return url
    }

    private func open(_ selection: FinderSelection, with app: FinderApplication) async {
        switch await FinderLink.send(.open(selection, app)) {
        case .opened: return
        case .failure(let failure): report(failure)
        default: report(FinderFailure.service)
        }
    }

    private func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = L.text("finder.title")
        alert.informativeText = (error as? FinderFailure ?? .write).message
        alert.addButton(withTitle: L.text("finder.dismiss"))
        NSRunningApplication.current.activate(options: [])
        alert.runModal()
    }
}
