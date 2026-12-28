#if DEBUG
import AppKit
import Carbon.HIToolbox
@testable import PimTapKit

extension NativeChecks {
    func exerciseAppBindingRoutes(in directory: URL) throws {
        guard let finder = AppCatalog.application(at: AppCatalog.finder) else { throw SmokeFailure("missing system app") }
        let prefs = PreferenceStore(directory: directory.appendingPathComponent("BindingRoutes"))
        let keys = HotKeys()
        let settings = Settings(store: prefs, keys: keys)
        defer { settings.close(); keys.stop() }
        settings.applicationIndex = { [finder] }
        settings.resolve = { $0.id == finder.id ? finder : nil }
        settings.show(.bindings)
        func click(_ title: String, forApp name: String? = nil) throws {
            let buttons = settings.form.subviews.compactMap { $0 as? Button }
            guard let button = buttons.first(where: { button in
                guard button.title == title else { return false }
                guard let name else { return true }
                return button.accessibilityLabel()?.contains(name) == true
            }) else {
                throw SmokeFailure("missing control " + title)
            }
            button.performClick(nil)
        }
        try click(L.text("appBindingPicker.addApp"))
        guard let picker = settings.helpDialog, picker.title == L.text("appBindingPicker.addApp") else { throw SmokeFailure("missing picker") }
        picker.sendEvent(event(36))
        guard let editor = settings.appEditor, settings.helpDialog === editor.dialog else { throw SmokeFailure("missing editor") }
        editor.input.stringValue = "fd"
        editor.recorder.performClick(nil)
        editor.dialog.sendEvent(event(UInt16(kVK_ANSI_C), flags: .option))
        try check(editor.shortcut?.display == "⌥C" && prefs.value.bindings.isEmpty, "dialog records Option C without committing it")
        editor.clear.performClick(nil)
        editor.dialog.sendEvent(event(36))
        try check(settings.helpDialog == nil && prefs.value.aliases["fd"] == finder.id, "Return saves and returns to the application list")
        // A feature shortcut can have the same localized title as the app shortcut.
        try click(L.text("appBindings.setShortcut"), forApp: finder.title)
        guard let edit = settings.appEditor, edit.recording else { throw SmokeFailure("key cell did not start recording") }
        edit.dialog.sendEvent(event(53))
        edit.input.stringValue = "cancelled"
        edit.dialog.sendEvent(event(53))
        try check(settings.helpDialog == nil && prefs.value.aliases["fd"] == finder.id, "Esc cancels recording then discards the application draft")
        try click("fd")
        try check(settings.appEditor?.input.stringValue == "fd" && settings.appEditor?.recording == false, "alias cell opens the combined editor")
    }

    func exerciseAppBindings(in directory: URL) throws {
        guard let finder = AppCatalog.application(at: AppCatalog.finder),
              let calculator = AppCatalog.application(at: URL(fileURLWithPath: "/System/Applications/Calculator.app")),
              let folder = DiskObject.read(directory) else { throw SmokeFailure("missing app binding fixtures") }
        let prefs = PreferenceStore(directory: directory.appendingPathComponent("AppBindings"))
        let keys = HotKeys()
        defer { keys.stop() }
        let settings = Settings(store: prefs, keys: keys)
        let apps = [finder, calculator]
        settings.applicationIndex = { apps }
        settings.resolve = { target in apps.first { $0.id == target.id } }
        settings.page = .bindings
        settings.render()
        func buttons() -> [Button] { settings.form.subviews.compactMap { $0 as? Button } }
        guard let add = buttons().first(where: { $0.title == L.text("appBindingPicker.addApp") }) else { throw SmokeFailure("missing add application button") }
        try check(add.isEnabled && add.frame.maxY <= settings.scroll.contentSize.height, "add application visible without scrolling")
        settings.applicationIndex = { nil }
        add.performClick(nil)
        try check(settings.note.stringValue.contains(L.text("appBindingEditor.updatingAppsTryAgainShortly")) && prefs.value.bindings.isEmpty, "busy index cannot create an empty app binding")
        settings.applicationIndex = { apps }
        prefs.update { value in
            value.fileRoots = [directory]
            value.editBinding(for: Item(folder)) { $0.alias = "files" }
        }
        let picker = AppBindingPicker(apps: apps + [Item(folder)], bindings: prefs.value.bindings)
        try check(picker.table.numberOfRows == 2 && picker.selected != nil, "application picker only offers applications")
        try capture(picker.dialog.surface, "application-picker")
        func search(_ text: String) {
            picker.search.stringValue = text
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: picker.search))
        }
        search("no-such-app")
        try check(!picker.dialog.ok.isEnabled && picker.selected == nil, "empty search cannot accept the old selection")
        search("fangda")
        try check(picker.selected?.id == finder.id && picker.dialog.ok.isEnabled, "application picker accepts pinyin")
        search("")
        _ = picker.dialog.intercept?(event(125))
        try check(picker.table.selectedRow == 1, "down arrow moves the application selection")
        let editor = AppBindingEditor(item: finder, settings: settings)
        try check(editor.dialog.validate?() == false, "blank application binding rejected")
        editor.input.stringValue = "FILES"
        try check(editor.dialog.validate?() == false, "app aliases cannot shadow a folder alias")
        editor.input.stringValue = " fd "
        editor.recorder.performClick(nil)
        _ = editor.dialog.intercept?(event(UInt16(kVK_ANSI_T), flags: .option))
        try check(editor.shortcut?.display == "⌥T" && !editor.recording && keys.targets.isEmpty, "option letter preview is not registered")
        try capture(editor.dialog.surface, "application-editor")
        editor.recorder.performClick(nil)
        _ = editor.dialog.intercept?(event(53))
        try check(!editor.recording && editor.shortcut?.display == "⌥T", "Escape cancels re-recording without losing the candidate")
        editor.clear.performClick(nil)
        try check(editor.dialog.validate?() == true && prefs.value.aliases["fd"] == finder.id, "save an alias alone")
        let key = Shortcut(code: 40, modifiers: UInt32(controlKey | optionKey | shiftKey))
        let other = AppBindingEditor(item: calculator, settings: settings)
        other.select(key)
        try check(other.dialog.validate?() == true && keys.active(.item(calculator.id)) == key, "save a global key alone")
        settings.render()
        try capture(settings.surface, "application-bindings")
        let ids = Set(buttons().compactMap { $0.identifier?.rawValue })
        try check(ids.contains(finder.id) && ids.contains(calculator.id) && !ids.contains(folder.id) && buttons().contains { $0.title == "files" },
                  "application list includes alias-only and key-only apps and keeps file controls separate")
        let edit = AppBindingEditor(item: finder, settings: settings)
        try check(edit.input.stringValue == "fd", "selecting a bound app restores its alias")
        edit.input.stringValue = "renamed"
        edit.select(key)
        let previous = prefs.value.bindings
        try check(edit.dialog.validate?() == false && prefs.value.bindings == previous && keys.active(.item(calculator.id)) == key,
                  "shortcut conflict rolls back both fields")
        let replacement = Shortcut(code: 38, modifiers: UInt32(controlKey | optionKey | shiftKey))
        edit.select(replacement)
        try check(edit.dialog.validate?() == true && keys.active(.item(finder.id)) == replacement &&
                  PreferenceStore(directory: prefs.directory).value.bindings.filter { $0.target.id == finder.id } ==
                    [Binding(target: SavedTarget(finder), alias: "renamed", shortcut: replacement)], "save both fields without duplicate rows")
        let stale = AppBindingEditor(item: finder, settings: settings)
        let clear = AppBindingEditor(item: finder, settings: settings)
        clear.clear.performClick(nil)
        try check(clear.dialog.validate?() == true && keys.active(.item(finder.id)) == nil && prefs.value.aliases["renamed"] == finder.id,
                  "clearing one field preserves the other")
        try check(stale.dialog.validate?() == false && keys.active(.item(finder.id)) == nil, "stale edit cannot restore an old shortcut")
        prefs.update { $0.editBinding(for: finder) { $0.shortcut = key } }
        let inactive = AppBindingEditor(item: finder, settings: settings)
        inactive.input.stringValue = "fd"
        try check(inactive.dialog.validate?() == true && prefs.value.aliases["fd"] == finder.id &&
                  keys.active(.item(finder.id)) == nil && keys.active(.item(calculator.id)) == key,
                  "an inactive shortcut does not block alias changes or take another binding")
        settings.applicationIndex = { [finder] }
        let missing = AppBindingEditor(item: calculator, settings: settings)
        missing.input.stringValue = "gone"
        try check(missing.dialog.validate?() == false && prefs.value.aliases["gone"] == nil, "missing app blocked on save")
    }
}
#endif
