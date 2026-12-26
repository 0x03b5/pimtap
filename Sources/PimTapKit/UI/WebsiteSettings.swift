import AppKit

extension WebsiteShortcut {
    @MainActor func highlightedAddress(_ address: WebAddress, centered: Bool = true) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = centered ? .center : .left
        style.lineBreakMode = .byCharWrapping
        let result = NSMutableAttributedString(string: address.original, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: Style.toolLabel, .paragraphStyle: style
        ])
        let marker = (template as NSString).range(of: Self.token)
        if marker.location != NSNotFound {
            let length = result.length - (template as NSString).length + marker.length
            if length > 0 && marker.location + length <= result.length {
                result.addAttributes([.foregroundColor: Style.blue, .backgroundColor: Style.tint,
                                      .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)],
                                     range: NSRange(location: marker.location, length: length))
            }
        }
        return result
    }
}

@MainActor
final class WebsiteEditor: NSObject, NSTextFieldDelegate {
    let original: WebsiteShortcut?
    let name = NSTextField(), alias = NSTextField(), home = NSTextField(), template = NSTextField()
    let preview = Style.paragraph()
    private let caption = Style.label(size: 12, color: Style.muted)
    private var insertion: NSRange?
    private let id: UUID
    private weak var form: SettingsForm?
    var title: String { L.text(original == nil ? "website.add" : "website.edit") }

    init(_ original: WebsiteShortcut?) {
        self.original = original
        id = original?.id ?? UUID()
        super.init()
        name.stringValue = original?.name ?? ""
        alias.stringValue = original?.alias ?? ""
        home.stringValue = original?.home ?? ""
        template.stringValue = original?.template ?? ""
        name.placeholderString = WebsiteShortcut.github.name
        alias.placeholderString = WebsiteShortcut.github.alias
        home.placeholderString = WebsiteShortcut.github.home
        template.placeholderString = WebsiteShortcut.github.template
    }

    var draft: WebsiteShortcut {
        func value(_ field: NSTextField) -> String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        return WebsiteShortcut(id: id, name: value(name), alias: value(alias), home: value(home), template: value(template))
    }

    func field(_ key: WebsiteShortcut.Field) -> NSTextField {
        switch key { case .name: name; case .alias: alias; case .home: home; case .template: template }
    }

    func install(in form: SettingsForm) {
        self.form = form
        func add(_ field: NSTextField, _ key: String, x: CGFloat = 0, width: CGFloat = 496) {
            let title = L.text(key)
            form.add(Style.label(title, size: 13, weight: .semibold), x: x, width: width, height: 21, advance: 0)
            field.delegate = self
            field.setAccessibilityLabel(title)
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.bezelStyle = .roundedBezel
            field.controlSize = .large
            field.font = .systemFont(ofSize: 13)
            form.y += 25
            form.add(field, x: x, width: width, height: 32, advance: 0)
            form.y -= 25
        }
        add(name, "website.name", width: 332)
        add(alias, "aliasEditor.alias", x: 344, width: 152)
        form.y += 74
        add(home, "website.url")
        form.y += 74
        add(template, "website.template")
        form.y -= 6
        form.button(L.text("website.insert"), icon: "plus.circle", x: 317, width: 179, advance: 0) { [weak self] in self?.insertToken() }
        form.y += 72
        form.paragraph(L.text("website.templateHint"))
        form.rule()
        form.add(caption, height: 20, advance: 26)
        form.add(preview, height: 32, advance: 0)
        updatePreview()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard ((obj.object as? NSTextField)?.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        updatePreview()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if obj.object as? NSTextField === template { insertion = (obj.userInfo?["NSFieldEditor"] as? NSTextView)?.selectedRange() }
    }

    func insertToken() {
        let value = template.stringValue as NSString
        let existing = value.range(of: WebsiteShortcut.token)
        let end = NSRange(location: value.length, length: 0)
        let range = template.currentEditor()?.selectedRange ?? insertion ?? end
        template.window?.makeFirstResponder(template)
        guard let editor = template.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        if existing.location != NSNotFound { editor.setSelectedRange(existing) }
        else { editor.insertText(WebsiteShortcut.token, replacementRange: NSMaxRange(range) <= value.length ? range : end) }
    }

    private func updatePreview() {
        guard let form else { return }
        let site = draft
        caption.stringValue = L.text(site.template.isEmpty ? "website.homePreview" : "website.sample")
        if site.template.isEmpty { preview.stringValue = site.homepage?.original ?? "" }
        else if let sample = site.sample { preview.attributedStringValue = site.highlightedAddress(sample, centered: false) }
        else { preview.stringValue = L.text("website.invalidTemplate") }
        let height = ceil(preview.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: form.width, height: 100000)).height ?? 20) + 6
        preview.place(0, form.y, form.width, height)
        form.setFrameSize(NSSize(width: form.width, height: max(form.y + height + 8, form.enclosingScrollView?.contentSize.height ?? 0)))
    }
}

extension Settings {
    func websiteDirectory() {
        if !store.readOnly { message(L.text("website.local")) }
        if let websiteEditor { websiteEditor.install(in: form); return }
        form.button(L.text("website.addButton"), x: 352, width: 144, advance: 0, emphasis: true) { [weak self] in
            self?.editWebsite(nil)
        }.isEnabled = !store.readOnly
        form.paragraph(L.text("website.instructions", defaults.keyboardNavigation ? "⌃Tab" : "Tab"), besideButtonOfWidth: 148)
        form.rule()
        if defaults.websites.isEmpty { form.paragraph(L.text("website.empty")) }
        let pluginTerms = store.plugins.registeredTerms
        let aliases = defaults.aliases
        for site in defaults.websites {
            let conflict = aliases[site.normalizedAlias] != nil || pluginTerms.contains(site.normalizedAlias)
            let icon = NSImageView(image: Icons.shared.website)
            icon.imageScaling = .scaleProportionallyUpOrDown
            form.add(icon, width: 43, height: 43, advance: 0)
            let title = Style.label(site.name, size: 14, weight: .semibold)
            title.toolTip = site.name
            form.add(title, x: 54, width: 197, height: 21, advance: 0)
            form.y += 22
            let text = conflict ? L.text("website.conflict") : L.text(site.hasSearch ? "website.both" : "website.only", site.homepage?.host ?? site.home)
            let detail = Style.label(text, size: 12, color: conflict ? .systemRed : Style.muted)
            detail.toolTip = site.home
            form.add(detail, x: 54, width: 197, height: 19, advance: 0)
            form.y -= 16
            let trial = form.button(site.alias, x: 256, width: 92, advance: 0) { [weak self] in self?.tryWebsite?(site) }
            trial.isEnabled = !conflict && site.homepage != nil
            trial.useTint = true
            trial.toolTip = L.text("website.try", site.alias)
            trial.setAccessibilityLabel(trial.toolTip)
            let edit = form.button(L.text("website.change"), x: 354, width: 66, advance: 0) { [weak self] in self?.editWebsite(site) }
            edit.setAccessibilityLabel(L.text("website.editNamed", site.name))
            let remove = form.button(L.text("website.remove"), x: 426, width: 70, advance: 39, destructive: true) { [weak self] in self?.removeWebsite(site) }
            remove.setAccessibilityLabel(L.text("website.deleteNamed", site.name))
            edit.isEnabled = !store.readOnly
            remove.isEnabled = !store.readOnly
            form.rule()
        }
    }

    func editWebsite(_ site: WebsiteShortcut?) {
        guard !store.readOnly else { return }
        let editor = WebsiteEditor(site)
        websiteEditor = editor
        render()
        panel.makeFirstResponder(editor.name)
    }

    func saveWebsite() {
        guard let editor = websiteEditor, (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        let site = editor.draft
        if let (key, error) = site.problem(in: defaults, pluginTerms: store.plugins.registeredTerms) {
            message(error, error: true)
            let field = editor.field(key)
            panel.makeFirstResponder(field)
            field.scrollToVisible(field.bounds)
            return
        }
        var sites = defaults.websites
        if let original = editor.original {
            guard let index = sites.firstIndex(of: original) else { message(L.text("website.changed"), error: true); return }
            sites[index] = site
        } else { sites.append(site) }
        guard store.update({ $0.websites = sites }) else { message(L.text("aliasEditor.canTSaveCheckLocal"), error: true); return }
        websiteEditor = nil
        if let tryWebsite { tryWebsite(site) } else { render() }
    }

    func removeWebsite(_ site: WebsiteShortcut) {
        let dialog = Dialog(L.text("website.remove"), size: NSSize(width: 470, height: 238), confirm: L.text("website.remove"))
        dialog.routeReview()
        _ = dialog.note(L.text("website.deleteNamed", site.name), y: 16, height: 49, size: 17, title: true)
        _ = dialog.note(site.home, y: 68, height: 46)
        let warning = dialog.note(L.text("website.consequence", site.alias), y: 119, height: 54)
        dialog.validate = { [weak self] in
            guard let self, defaults.websites.contains(site) else { warning.stringValue = L.text("website.changed"); return false }
            return store.update { $0.websites.removeAll { $0 == site } }
        }
        presentSettingsDialog(dialog) { [weak self] in self?.message(L.text("website.removed", site.name)) }
    }
}
