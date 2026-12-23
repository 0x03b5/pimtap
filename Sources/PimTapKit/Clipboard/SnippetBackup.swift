import AppKit
import UniformTypeIdentifiers

extension ClipController {
    // A user-selected file (including iCloud Drive) is the only way snippet
    // content leaves this store. Never include it in automatic settings backup.
    func transfer(export: Bool) {
        let picker: NSSavePanel
        if export {
            let save = NSSavePanel()
            save.nameFieldStringValue = "PimTap-Snippets.plist"
            save.message = L.text("snippetBackup.backUpAllGroupsAnd")
            picker = save
        } else {
            let open = NSOpenPanel()
            open.message = L.text("snippetBackup.mergeGroupsAndSnippetsExisting")
            open.canChooseDirectories = false
            open.allowsMultipleSelection = false
            picker = open
        }
        picker.allowedContentTypes = [.propertyList]
        // The system picker can remain open while the user switches apps.
        view.isHidden = true
        picker.beginSheetModal(for: panel) { [weak self] result in
            guard let self else { return }
            view.isHidden = false
            guard panel.isVisible else { return }
            focus()
            guard result == .OK, let url = picker.url, !url.resolvingSymlinksInPath().isInside(store.directory, ignoringCase: true) else { return }
            do {
                if export {
                    try PreferenceStore.writePrivate(PropertyListEncoder().encode(library.saved), to: url)
                    notice(L.text("snippetBackup.backedUpSnippets", library.saved.items.count))
                } else {
                    let data = try ClipLibrary.decode(Snippets.self, from: url)
                    guard data.valid, data.items.allSatisfy({ $0.png.map { ClipBoard.image($0, pixels: 16) != nil } ?? true }) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let before = library.saved.items.count
                    guard library.edit({ $0.merge(data) }) else { notice(library.problem); return }
                    clearQuery()
                    changeScope(.all)
                    notice(L.text("snippetBackup.importedSnippets", library.saved.items.count - before))
                }
            } catch { notice(export ? L.text("snippetBackup.backupFailedCheckFilePermissions") : L.text("snippetBackup.canTReadThisFile")) }
        }
    }
}

extension Snippets {
    mutating func merge(_ other: Snippets) {
        var mapping = [UUID: UUID]()
        for group in other.groups {
            if let local = groups.first(where: { $0.id == group.id || Text.normalized($0.name) == Text.normalized(group.name) }) {
                mapping[group.id] = local.id
            } else { groups.append(group) }
        }
        let known = Set(items.map(\.id))
        for var item in other.items where !known.contains(item.id) {
            if let id = item.group, let local = mapping[id] { item.group = local }
            items.append(item)
        }
        items.sort { $0.date > $1.date }
    }
}
