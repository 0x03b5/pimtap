import AppKit

extension Settings {
    func applicationBindings() {
        let apps = defaults.bindings.filter { $0.target.disk?.kind == .app }
        let heading = Style.label(L.text("settings.boundApps", apps.count), size: 14, weight: .semibold)
        heading.place(0, form.y + 5, 350, 21)
        form.addSubview(heading)
        let add = form.button(L.text("appBindingPicker.addApp"), icon: "plus", x: 382, width: 114) { [weak self] in self?.addApplication() }
        add.soft = true
        add.isEnabled = !store.readOnly
        if apps.isEmpty {
            form.paragraph(L.text("appBindings.addAppsToSearchBy"))
            return
        }
        form.label(L.text("items.apps"), width: 165, detail: true)
        for (text, x, width) in [(L.text("aliasEditor.alias"), 170.0, 100.0), (L.text("appBindingEditor.globalShortcut"), 278.0, 138.0)] {
            let label = Style.label(text, size: 13, color: .secondaryLabelColor)
            label.alignment = .center
            label.place(x, form.y + 5, width, 21)
            form.addSubview(label)
        }
        form.y += 29
        for binding in apps {
            let item = resolve?(binding.target)
            let name = item?.title ?? binding.target.title
            let icon = NSImageView()
            icon.image = item.flatMap { Icons.shared.image(for: $0) } ?? Style.icon("questionmark.app", size: 20)
            icon.place(0, form.y + 3, 24, 24)
            form.addSubview(icon)
            let title = Style.label(name, size: 13, weight: .medium, truncate: .byTruncatingTail)
            title.toolTip = binding.target.disk?.url.path
            title.place(31, form.y + 6, 132, 21)
            form.addSubview(title)
            let status: String
            if item == nil { status = L.text("appBindings.missing") }
            else if binding.shortcut != keys.active(.item(binding.target.id)) { status = L.text("appBindings.inactive") }
            else { status = "" }
            let alias = form.button(binding.alias ?? L.text("appBindings.setAlias"), x: 170, width: 100, advance: 0) { [weak self] in
                if let item { self?.editApplication(item) }
            }
            alias.identifier = NSUserInterfaceItemIdentifier(binding.target.id)
            let key = form.button((binding.shortcut?.display ?? L.text("appBindings.setShortcut")) + status, x: 278, width: 138, advance: 0) { [weak self] in
                if let item { self?.editApplication(item, record: true) }
            }
            key.identifier = .init("binding.shortcut/" + binding.target.id)
            for (control, label) in [(alias, L.text("aliasEditor.alias")), (key, L.text("appBindingEditor.globalShortcut"))] {
                control.toolTip = name + " · " + label + " · " + control.title
                control.setAccessibilityLabel(control.toolTip)
                control.isEnabled = item != nil && !store.readOnly
            }
            let remove = form.button(L.text("appBindings.remove"), x: 424, width: 72) { [weak self] in self?.confirmRemoval(binding) }
            remove.isEnabled = !store.readOnly
            remove.setAccessibilityLabel(L.text("appBindings.removeBinding", name))
        }
    }

    private func addApplication() {
        guard let apps = applicationIndex() else { return message(L.text("appBindingEditor.updatingAppsTryAgainShortly")) }
        let picker = AppBindingPicker(apps: apps, bindings: defaults.bindings)
        presentSettingsDialog(picker.dialog, responder: picker.search) { [weak self] in
            if let item = picker.selected { self?.editApplication(item) }
        }
    }

    private func editApplication(_ item: Item, record: Bool = false) {
        guard presentedDialog == nil else { focus(); return }
        let editor = AppBindingEditor(item: item, settings: self)
        appEditor = editor
        presentSettingsDialog(editor.dialog, responder: editor.input) { [weak self, editor] in
            guard let self else { return }
            didChangeShortcuts?()
            if let row = form.subviews.first(where: { $0.identifier?.rawValue == item.id }) {
                row.scrollToVisible(row.bounds)
                panel.makeFirstResponder(row)
            }
            let active = keys.active(.item(item.id)) == editor.shortcut
            message(active ? L.text("appBindings.savedSettingsFor", item.title) : L.text("appBindings.aliasSavedShortcutStillInactive"), error: !active)
        }
        if record { editor.recorder.performClick(nil) } else { editor.input.selectText(nil) }
    }
}
