import AppKit

@MainActor
final class AppBindingEditor {
    let dialog = Dialog(L.text("appBindingEditor.appAliasesShortcuts"), size: NSSize(width: 468, height: 310), confirm: L.text("clipDialogs.save"))
    let input = NSTextField()
    let recorder = SettingsAction(L.text("appBindingEditor.recordShortcut"), icon: "keyboard")
    let clear = SettingsAction(L.text("appBindingEditor.clearShortcut"))
    private let message: NSTextField
    private(set) var recording = false
    private(set) var shortcut: Shortcut?
    private var shortcutEdited = false

    init(item: Item, settings: Settings) {
        let original = settings.defaults.bindings.first { $0.target.id == item.id }
        shortcut = original?.shortcut
        dialog.defaultOK = true
        let icon = NSImageView()
        icon.image = Icons.shared.image(for: item)
        icon.place(20, 16, 40, 40)
        let name = Style.label(item.title, size: 16, weight: .semibold, truncate: .byTruncatingTail)
        name.place(70, 15, 376, 22)
        let path = Style.label(item.object.local?.url.path ?? "", size: 12, color: .secondaryLabelColor, truncate: .byTruncatingMiddle)
        path.toolTip = path.stringValue
        path.place(70, 39, 376, 18)
        let aliasLabel = Style.label(L.text("aliasEditor.alias"), size: 13)
        aliasLabel.place(22, 88, 68, 21)
        input.stringValue = original?.alias ?? ""
        input.placeholderString = L.text("appBindingEditor.searchAliasOptional")
        input.bezelStyle = .roundedBezel
        input.usesSingleLineMode = true
        input.font = .systemFont(ofSize: 15)
        input.setAccessibilityLabel(L.text("appBindingEditor.appAlias"))
        input.place(134, 82, 312, 31)
        let keyLabel = Style.label(L.text("appBindingEditor.globalShortcut"), size: 13)
        keyLabel.place(22, 139, 107, 21)
        recorder.place(134, 132, 190, 33)
        recorder.soft = true
        recorder.useTint = true
        clear.place(332, 132, 114, 33)
        clear.soft = true
        dialog.surface.install(icon, name, path, aliasLabel, input, keyLabel, recorder, clear)
        message = dialog.note(L.text("appBindingEditor.setAnAliasAShortcut"), y: 184, height: 62)
        updateRecorder()
        recorder.handler = { [weak self] in
            guard let self else { return }
            dialog.makeFirstResponder(recorder)
            recording = true
            updateRecorder()
            show(L.text("appBindingEditor.pressAShortcutWithOr"))
        }
        clear.handler = { [weak self] in self?.select(nil) }
        dialog.onResignKey = { [weak self] in self?.cancelRecording() }
        dialog.handleKey = { [weak self] event in
            guard let self else { return false }
            let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            if recording, dialog.firstResponder !== recorder { cancelRecording() }
            if recording {
                if !event.isARepeat {
                    if plain && event.keyCode == 53 { cancelRecording() }
                    else { select(Shortcut(event: event)) }
                }
                return true
            }
            if plain, [36, 76].contains(event.keyCode), let button = dialog.firstResponder as? SettingsAction {
                if !event.isARepeat { button.performClick(nil) }
                return true
            }
            return false
        }
        dialog.validate = { [weak self, weak settings] in
            guard let self, let settings, !recording else { return false }
            let alias = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let error = settings.saveAppBinding(item, original: original, alias: alias, shortcut: shortcut, shortcutEdited: shortcutEdited) {
                show(error, error: true)
                return false
            }
            return true
        }
    }

    private func cancelRecording() {
        guard recording else { return }
        recording = false
        updateRecorder()
        show(L.text("appBindingEditor.recordingCanceledOriginalShortcutKept"))
    }

    private func show(_ text: String, error: Bool = false) {
        message.stringValue = text
        message.textColor = error ? .systemRed : .secondaryLabelColor
    }

    func select(_ key: Shortcut?) {
        if let problem = key?.problem { show(problem, error: true); return }
        shortcut = key
        shortcutEdited = true
        recording = false
        updateRecorder()
        dialog.makeFirstResponder(dialog.ok)
        show(L.text("appBindingEditor.savingChecksForConflictsAnd"))
    }

    private func updateRecorder() {
        recorder.title = recording ? L.text("appBindingEditor.pressShortcut") : shortcut?.display ?? L.text("appBindingEditor.recordShortcut")
        recorder.setAccessibilityLabel(L.text("appBindingEditor.recordGlobalShortcut", recorder.title))
        recorder.currentlySelected = recording
        clear.isEnabled = shortcut != nil
        dialog.ok.isEnabled = !recording
    }
}

extension Settings {
    fileprivate func saveAppBinding(_ item: Item, original: Binding?, alias: String, shortcut: Shortcut?, shortcutEdited: Bool) -> String? {
        guard let apps = applicationIndex() else { return L.text("appBindingEditor.updatingAppsTryAgainShortly") }
        guard let disk = item.object.local, disk.kind == .app, disk.canRemember,
              apps.contains(where: { $0.object == item.object }), disk.refreshed() != nil,
              defaults.bindings.first(where: { $0.target.id == item.id }) == original else {
            return L.text("appBindingEditor.appOrBindingChangedCancel")
        }
        guard !alias.isEmpty || shortcut != nil else {
            return original == nil ? L.text("appBindingEditor.setAnAliasOrShortcut") : L.text("appBindingEditor.keepOneOrChooseRemove")
        }
        if let problem = AliasEditor.problem(alias, for: item, in: defaults) { return problem }
        func commit() -> Bool {
            store.update { prefs in
                prefs.editBinding(for: item) {
                    $0.alias = alias.isEmpty ? nil : alias
                    $0.shortcut = shortcut
                }
            }
        }
        // Editing only the alias must work even when a previously saved shortcut is unavailable.
        if !shortcutEdited { return commit() ? nil : L.text("aliasEditor.canTSaveCheckLocal") }
        return keys.replace(.item(item.id), with: shortcut, commit: commit)
    }
}
