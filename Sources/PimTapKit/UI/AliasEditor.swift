import AppKit

/// The result action and the settings list share one editor. Saving checks
/// both the current target and the alias seen when the dialog was opened.
@MainActor
struct AliasEditor {
    let dialog = Dialog("设置别名", size: NSSize(width: 468, height: 255), confirm: "保存")
    let input = NSTextField()

    init(_ item: Item, store: PreferenceStore, isCurrent: @escaping () -> Bool) {
        let original = store.value.bindings.first { $0.target.id == item.id }?.alias
        dialog.defaultOK = true
        _ = dialog.note(item.title, y: 17, height: 25, size: 17, title: true)
        _ = dialog.note(item.object.local?.url.path ?? item.object.webAddress?.original ?? "", y: 49, height: 48)
        input.font = .systemFont(ofSize: 18)
        input.bezelStyle = .roundedBezel
        input.placeholderString = "输入别名，留空可删除"
        input.setAccessibilityLabel("别名")
        input.stringValue = original ?? ""
        input.place(20, 104, 428, 34)
        dialog.surface.addSubview(input)
        let message = dialog.note("精确匹配优先。留空只移除别名，保留快捷键。", y: 150, height: 42)
        dialog.validate = { [input] in
            let alias = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = Text.normalized(alias)
            message.textColor = .systemRed
            guard isCurrent(), store.value.bindings.first(where: { $0.target.id == item.id })?.alias == original else {
                message.stringValue = "目标或别名已变化，请取消后重新选择。"
                return false
            }
            guard alias.count <= 64, alias.utf8.count <= 256, !Query(normalized).isPath,
                  !WebAddress.looksLikeAddress(normalized), !normalized.hasPrefix(","), !normalized.hasPrefix("'"),
                  !alias.unicodeScalars.contains(where: { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }) else {
                message.stringValue = "别名限 64 字，不能使用网址、路径、控制字符或过滤前缀。"
                return false
            }
            if let id = store.value.aliases[normalized], id != item.id {
                message.stringValue = "该别名已绑定其他对象，请换一个。"
                return false
            }
            guard store.update({ $0.editBinding(for: item) { $0.alias = alias.isEmpty ? nil : alias } }) else {
                message.stringValue = "未能保存，请检查本机设置。"
                return false
            }
            return true
        }
    }
}

extension Settings {
    func presentSettingsDialog(_ dialog: Dialog, responder: NSResponder? = nil, onAccept: @escaping () -> Void) {
        guard helpDialog == nil, !store.readOnly, panel.isVisible, preferencePicker == nil else { return }
        panel.addChildWindow(dialog, ordered: .above)
        helpDialog = dialog
        dialog.completion = { [weak self] applied in
            guard let self else { return }
            helpDialog = nil
            panel.makeKeyAndOrderFront(nil)
            render(keepScroll: true)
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
        presentSettingsDialog(editor.dialog, responder: editor.input) { [weak self] in self?.message("已更新别名，快捷键保持原样。") }
        editor.input.selectText(nil)
    }

    func confirmRemoval(_ binding: Binding) {
        let dialog = removalDialog(binding)
        presentSettingsDialog(dialog) { [weak self] in
            self?.didChangeShortcuts?()
            self?.message("已移除这条绑定。")
        }
    }

    func removalDialog(_ binding: Binding) -> Dialog {
        let dialog = Dialog("移除绑定", size: NSSize(width: 470, height: 257), confirm: "移除绑定")
        dialog.routeReview()
        let target = binding.target
        let name = resolve?(target)?.title ?? target.title
        let summary = [binding.alias, binding.shortcut?.display].compactMap { $0 }.joined(separator: "  ·  ")
        _ = dialog.note("移除「" + name + "」的绑定？", y: 14, height: 47, size: 17, title: true)
        _ = dialog.note(summary, y: 68, height: 55)
        let warning = dialog.note("别名和快捷键将一起移除，原对象保持不变。", y: 136, height: 48)
        dialog.validate = { [weak self] in
            guard let self else { return false }
            warning.textColor = .systemRed
            guard defaults.bindings.contains(binding) else {
                warning.stringValue = "该绑定已变化，请取消后重新选择。"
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
