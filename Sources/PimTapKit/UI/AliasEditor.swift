import AppKit

/// The result action and the settings list share one editor. Saving checks
/// both the current target and the alias seen when the dialog was opened.
@MainActor
struct AliasEditor {
    let dialog = Dialog(L.text("actions.setAlias"), size: NSSize(width: 468, height: 255), confirm: L.text("clipDialogs.save"))
    let input = NSTextField()

    init(_ item: Item, store: PreferenceStore, isCurrent: @escaping () -> Bool) {
        let original = store.value.bindings.first { $0.target.id == item.id }?.alias
        dialog.defaultOK = true
        _ = dialog.note(item.title, y: 17, height: 25, size: 17, title: true)
        _ = dialog.note(item.object.local?.url.path ?? item.object.webAddress?.original ?? "", y: 49, height: 48)
        input.font = .systemFont(ofSize: 18)
        input.bezelStyle = .roundedBezel
        input.placeholderString = L.text("aliasEditor.enterAnAliasOrLeave")
        input.setAccessibilityLabel(L.text("aliasEditor.alias"))
        input.stringValue = original ?? ""
        input.place(20, 104, 428, 34)
        dialog.surface.addSubview(input)
        let message = dialog.note(L.text("aliasEditor.exactMatchesFirstLeaveBlank"), y: 150, height: 42)
        dialog.validate = { [input] in
            let alias = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            message.textColor = .systemRed
            guard isCurrent(), store.value.bindings.first(where: { $0.target.id == item.id })?.alias == original else {
                message.stringValue = L.text("aliasEditor.targetOrAliasChangedCancel")
                return false
            }
            if let error = Self.problem(alias, for: item, in: store.value) {
                message.stringValue = error
                return false
            }
            guard store.update({ $0.editBinding(for: item) { $0.alias = alias.isEmpty ? nil : alias } }) else {
                message.stringValue = L.text("aliasEditor.canTSaveCheckLocal")
                return false
            }
            return true
        }
    }

    static func problem(_ alias: String, for item: Item, in preferences: Preferences) -> String? {
        let normalized = Text.normalized(alias)
        guard alias.count <= 64, alias.utf8.count <= 256, !Query(normalized).isPath,
              !WebAddress.looksLikeAddress(normalized), !normalized.hasPrefix(","), !normalized.hasPrefix("'"),
              !alias.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }) else {
            return L.text("aliasEditor.useUpTo64Characters")
        }
        if let id = preferences.claimedAliases[normalized], id != item.id { return L.text("aliasEditor.thisAliasIsInUse") }
        return nil
    }
}

extension Settings {
    func presentSettingsDialog(_ dialog: Dialog, responder: NSResponder? = nil, changesPreferences: Bool = true,
                               onAccept: @escaping () -> Void) {
        guard helpDialog == nil, !changesPreferences || !store.readOnly, panel.isVisible, preferencePicker == nil else { return }
        panel.addChildWindow(dialog, ordered: .above)
        helpDialog = dialog
        dialog.completion = { [weak self] applied in
            guard let self else { return }
            helpDialog = nil
            panel.makeKeyAndOrderFront(nil)
            if changesPreferences { render(keepScroll: true) }
            if applied { onAccept() }
        }
        dialog.setFrameOrigin(NSPoint(x: panel.frame.midX - dialog.frame.width / 2, y: panel.frame.midY - dialog.frame.height / 2))
        dialog.makeKeyAndOrderFront(nil)
        dialog.makeFirstResponder(responder ?? dialog.cancel)
    }

    func editBindingAlias(_ item: Item) {
        let editor = AliasEditor(item, store: store) { [weak self] in
            guard let self, let current = resolve?(SavedTarget(item)), current.object == item.object else { return false }
            if let disk = item.object.local {
                return disk.kind == .app ? disk.refreshed() != nil : defaults.filePolicy.verifiedFile(disk) != nil
            }
            return item.kind == .bookmark
        }
        presentSettingsDialog(editor.dialog, responder: editor.input) { [weak self] in self?.message(L.text("aliasEditor.aliasUpdatedShortcutUnchanged")) }
        editor.input.selectText(nil)
    }

    func confirmRemoval(_ binding: Binding) {
        let dialog = removalDialog(binding)
        presentSettingsDialog(dialog) { [weak self] in
            self?.didChangeShortcuts?()
            self?.message(L.text("aliasEditor.bindingRemoved"))
        }
    }

    func removalDialog(_ binding: Binding) -> Dialog {
        let dialog = Dialog(L.text("aliasEditor.removeBinding"), size: NSSize(width: 470, height: 257), confirm: L.text("aliasEditor.removeBinding"))
        dialog.routeReview()
        let target = binding.target
        let name = resolve?(target)?.title ?? target.title
        let summary = [binding.alias, binding.shortcut?.display].compactMap { $0 }.joined(separator: "  ·  ")
        _ = dialog.note(L.text("aliasEditor.removeTheBindingFor", name), y: 14, height: 47, size: 17, title: true)
        _ = dialog.note(summary, y: 68, height: 55)
        let warning = dialog.note(L.text("aliasEditor.removesBothAliasAndShortcut"), y: 136, height: 48)
        dialog.validate = { [weak self] in
            guard let self else { return false }
            warning.textColor = .systemRed
            guard defaults.bindings.contains(binding) else {
                warning.stringValue = L.text("aliasEditor.bindingChangedCancelAndSelect")
                return false
            }
            if let error = keys.replace(.item(target.id), with: nil, commit: {
                store.update { $0.bindings.removeAll { $0 == binding } }
            }) {
                warning.stringValue = error
                return false
            }
            return true
        }
        return dialog
    }
}
