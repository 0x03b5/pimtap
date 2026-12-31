import AppKit

extension ClipController {
    func present(_ sheet: Dialog, focus responder: NSResponder? = nil, accepted: @escaping () -> Void = {}) {
        guard dialog == nil, panel.attachedSheet == nil else { return }
        dialog = sheet
        sheet.onResignKey = { [weak self, weak sheet] in
            guard let self, let sheet, dialog === sheet, sheet.completion != nil else { return }
            invalidatePasteTarget()
        }
        panel.addChildWindow(sheet, ordered: .above)
        let rect = NSRect(x: panel.frame.midX - sheet.frame.width/2, y: panel.frame.midY - sheet.frame.height/2,
                          width: sheet.frame.width, height: sheet.frame.height)
        sheet.setFrameOrigin(sheet.constrainFrameRect(rect, to: panel.screen).origin)
        sheet.completion = { [weak self] ok in
            guard let self else { return }
            dialog = nil
            presentedHistory = nil
            panel.makeKeyAndOrderFront(nil)
            focus()
            if ok { accepted() }
        }
        sheet.makeKeyAndOrderFront(nil)
        sheet.makeFirstResponder(responder ?? sheet.cancel)
    }

    private func confirm(_ title: String, _ detail: String, _ action: String, run: @escaping () -> Void) {
        let sheet = Dialog(title, size: NSSize(width: 426, height: 146), confirm: action)
        _ = sheet.note(detail, y: 21, height: 65, size: 14)
        sheet.routeReview()
        present(sheet, accepted: run)
    }

    func delete() {
        guard let current else { return }
        confirm(current.isSnippet ? L.text("clipDialogs.deleteSnippet") : L.text("clipDialogs.deleteHistoryItem"), L.text("clipDialogs.deleteTheSelectedItemThis"), L.text("clipDialogs.delete")) { [weak self] in
            guard let self else { return }
            if library.delete(current) { reload(selectFirst: false) } else { notice(library.problem) }
        }
    }

    func groupMenu(_ group: ClipGroup) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: group.name))
        menu.addItem(MenuItem(L.text("clipDialogs.editGroup"), icon: "pencil") { [weak self] in self?.editGroup(group) })
        if let fallback = groups.first(where: { $0.id != group.id }) {
            menu.addItem(.separator())
            menu.addItem(MenuItem(L.text("clipDialogs.deleteGroup"), icon: "trash") { [weak self] in
                self?.confirm(L.text("clipDialogs.deleteGroupLabel"), L.text("clipDialogs.deleteItsSnippetsWillMove", group.name, fallback.name), L.text("clipDialogs.moveDelete")) { [weak self] in
                    guard let self else { return }
                    if self.library.edit({ $0.removeGroup(group.id) }) { self.changeScope(.group(fallback.id)) }
                    else { self.notice(self.library.problem) }
                }
            })
        }
        return menu
    }

    func menu(_ event: NSEvent? = nil) {
        let menu = actionsMenu()
        if let event { NSMenu.popUpContextMenu(menu, with: event, for: view) }
        else { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.more.bounds.maxY), in: view.more) }
    }

    func explainAutoPaste() {
        confirm(L.text("clipDialogs.autoPaste"), L.text("clipDialogs.allowPimtapUnderAccessibilityIn", AppLocations.current.name, SelectionPermission.name), L.text("clipDialogs.openSettings")) { [weak self] in
            self?.close(resume: false)
            SelectionPermission.open()
        }
    }

    func actionsMenu() -> NSMenu {
        let menu = NSMenu()
        if let current {
            menu.addItem(.sectionHeader(title: current.isSnippet ? L.text("clipDialogs.selectedSnippet") : L.text("clipDialogs.selectedItem")))
            if snippetsEnabled {
                menu.addItem(MenuItem(current.isSnippet ? L.text("clipDialogs.editSnippet") : L.text("clipDialogs.saveAsSnippet"), icon: "pencil",
                                      hint: current.isSnippet ? "⌘E" : "⌘S") { [weak self] in self?.edit(current) })
            }
            menu.addItem(MenuItem(L.text("clipDialogs.preview"), icon: "eye", hint: "⌘Y") { [weak self] in self?.preview() })
            menu.addItem(MenuItem(L.text("clipController.copyOnly"), icon: "doc.on.doc", hint: view.input.selection.length == 0 ? "⌘C" : nil) { [weak self] in self?.perform(paste: false) })
            if current.rtf != nil {
                menu.addItem(MenuItem(L.text("clipDialogs.copyWithFormatting"), icon: "textformat") { [weak self] in self?.perform(paste: false, rich: true) })
            }
            let empty = (view.input.editor?.string ?? view.input.stringValue).isEmpty
            menu.addItem(MenuItem(L.text("clipDialogs.deleteMenu"), icon: "trash", hint: empty ? "⌘⌫" : nil) { [weak self] in self?.delete() })
        }
        if historyEnabled {
            menu.addItem(.sectionHeader(title: L.text("clipDialogs.clipboardHistory")))
            menu.addItem(MenuItem(L.text("clipDialogs.historySettings"), icon: "slider.horizontal.3") { [weak self] in self?.configure() })
            if options.recording {
                menu.addItem(MenuItem(L.text("clipDialogs.pauseRecording"), icon: "pause.circle") { [weak self] in
                    guard let self else { return }
                    if store.update({ $0.clips.recording = false }) { updateOptions() } else { notice(L.text("clipDialogs.canTPauseCheckSettings")) }
                })
            }
            if !library.history.isEmpty {
                menu.addItem(MenuItem(L.text("clipDialogs.clearHistory"), icon: "trash") { [weak self] in
                    self?.confirm(L.text("clipDialogs.clearClipboardHistory"), L.text("clipDialogs.deleteAllHistoryIncludingItems"), L.text("clipDialogs.clearHistoryLabel")) { [weak self] in
                        guard let self else { return }
                        if self.options.recording { self.monitor.reset() }
                        if self.library.clear() { self.reload(selectFirst: false) } else { self.notice(self.library.problem) }
                    }
                })
            }
        }
        if snippetsEnabled {
            menu.addItem(.sectionHeader(title: L.text("clipController.snippets")))
            if let currentGroup {
                let item = menu.addItem(withTitle: L.text("clipDialogs.manageCurrentGroup"), action: nil, keyEquivalent: "")
                item.image = Style.icon("folder", size: 13)
                item.submenu = groupMenu(currentGroup)
            }
            menu.addItem(MenuItem(L.text("clipDialogs.backUpSnippetsToFile"), icon: "square.and.arrow.up") { [weak self] in self?.transfer(export: true) })
            menu.addItem(MenuItem(L.text("clipDialogs.importSnippets"), icon: "square.and.arrow.down") { [weak self] in self?.transfer(export: false) })
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(MenuItem(L.text("clipDialogs.autoPasteAccessibility"), icon: "accessibility") { [weak self] in
            self?.explainAutoPaste()
        })
        return menu
    }

    func editGroup(_ group: ClipGroup?) {
        guard snippetsEnabled else { return }
        let sheet = Dialog(group == nil ? L.text("clipDialogs.newGroup") : L.text("clipDialogs.editGroupLabel"), size: NSSize(width: 402, height: 172), confirm: L.text("clipDialogs.save"))
        sheet.defaultOK = true
        let name = NSTextField(string: group?.name ?? "")
        name.placeholderString = L.text("clipDialogs.groupName")
        name.setAccessibilityLabel(L.text("clipDialogs.groupName"))
        let colors = NSPopUpButton()
        colors.setAccessibilityLabel(L.text("clipDialogs.groupColor"))
        colors.addItems(withTitles: [L.text("clipDialogs.green"), L.text("clipDialogs.purple"), L.text("clipDialogs.blue"), L.text("clipDialogs.pink"), L.text("clipDialogs.yellow"), L.text("clipDialogs.cyan"), L.text("clipDialogs.red")])
        for (item, tint) in zip(colors.itemArray, ClipGroup.colors) {
            item.image = Style.icon("circle.fill", size: 12)?.withSymbolConfiguration(.init(paletteColors: [tint]))
        }
        colors.selectItem(at: group?.color ?? groups.count % ClipGroup.colors.count)
        sheet.surface.install(name, colors)
        name.place(22, 22, 232, 26)
        colors.place(266, 20, 114, 30)
        let message = sheet.note(L.text("clipDialogs.upTo32CharactersDrag"), y: 66, height: 42)
        sheet.validate = { [weak self] in
            guard let self else { return false }
            let value = ClipGroup(id: group?.id ?? UUID(), name: name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), color: colors.indexOfSelectedItem)
            if value.name != group?.name && Snippets.reservedGroupName(value.name) {
                message.stringValue = L.text("clipDialogs.enterADifferentName")
                message.textColor = .systemRed
                return false
            }
            guard library.edit({ saved in
                if let i = saved.groups.firstIndex(where: { $0.id == value.id }) { saved.groups[i] = value }
                else { saved.groups.append(value) }
            }) else {
                message.stringValue = library.problem ?? L.text("clipDialogs.enterADifferentName")
                message.textColor = .systemRed
                return false
            }
            changeScope(.group(value.id))
            return true
        }
        present(sheet, focus: name)
    }

    private func body(_ sheet: Dialog, clip: Clip, rect: NSRect, editable: Bool) -> NSTextView? {
        if let png = clip.png {
            let image = NSImageView(frame: rect)
            image.imageScaling = .scaleProportionallyUpOrDown
            if let cg = ClipBoard.image(png, pixels: 1300) { image.image = NSImage(cgImage: cg, size: .zero) }
            sheet.surface.addSubview(image)
            return nil
        }
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = rect
        scroll.borderType = .bezelBorder
        sheet.surface.addSubview(scroll)
        guard let body = scroll.documentView as? NSTextView else { return nil }
        body.isRichText = false
        body.isEditable = editable
        body.allowsUndo = true
        body.isAutomaticQuoteSubstitutionEnabled = false
        body.isAutomaticDashSubstitutionEnabled = false
        body.isAutomaticSpellingCorrectionEnabled = false
        body.isAutomaticTextReplacementEnabled = false
        body.textContainerInset = NSSize(width: 7, height: 10)
        body.font = .systemFont(ofSize: 15)
        body.string = clip.text
        body.setAccessibilityLabel(L.text("clipDialogs.body"))
        return body
    }

    func edit(_ original: Clip?) {
        guard snippetsEnabled else { return }
        let title = original == nil ? L.text("clipDialogs.newSnippet") : original?.isSnippet == true ? L.text("clipDialogs.editSnippetLabel") : L.text("clipDialogs.saveAsSnippetLabel")
        let sheet = Dialog(title, size: NSSize(width: 526, height: 394), confirm: L.text("clipDialogs.saveLabel"))
        let name = NSTextField(string: original?.title ?? "")
        name.placeholderString = L.text("clipDialogs.titleOptional")
        name.setAccessibilityLabel(L.text("clipDialogs.snippetTitle"))
        let picker = NSPopUpButton()
        picker.addItems(withTitles: groups.map(\.name))
        picker.selectItem(at: groups.firstIndex { $0.id == (original?.group ?? currentGroup?.id) } ?? 0)
        picker.setAccessibilityLabel(L.text("clipDialogs.saveToGroup"))
        sheet.surface.install(name, picker)
        name.place(20, 20, 316, 26)
        picker.place(348, 18, 158, 30)
        let body = body(sheet, clip: original ?? Clip(), rect: NSRect(x: 20, y: 62, width: 486, height: 232), editable: true)
        let message = sheet.note(L.text("clipDialogs.storedLocallyUntilDeletedClearing"), y: 305, height: 36)
        sheet.handleKey = { [weak sheet] event in
            guard let sheet, [36, 76].contains(event.keyCode) else { return false }
            if event.modifierFlags.contains(.command) { sheet.end(true); return true }
            if let body, sheet.firstResponder === body { body.insertNewline(nil); return true }
            if sheet.firstResponder === name.currentEditor() { sheet.makeFirstResponder(body ?? sheet.ok); return true }
            return false
        }
        sheet.validate = { [weak self] in
            guard let self, let group = groups[safe: picker.indexOfSelectedItem] else { return false }
            var clip = original ?? Clip()
            clip.title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let body, !body.string.utf8.elementsEqual(clip.text.utf8) { clip.text = body.string; clip.rtf = nil }
            message.textColor = .systemRed
            guard clip.valid else { message.stringValue = L.text("clipDialogs.enterTextTitlesCanHave"); return false }
            guard let id = library.save(clip, group: group.id) else { message.stringValue = library.problem ?? L.text("clipDialogs.saveFailed"); return false }
            clearQuery()
            changeScope(.group(group.id))
            reload(keeping: id)
            return true
        }
        if let original, !original.isSnippet { presentedHistory = original.id }
        present(sheet, focus: name)
    }

    func preview() {
        guard let current else { return }
        let sheet = Dialog(current.title.isEmpty ? current.kind : current.title, size: NSSize(width: 568, height: 388))
        _ = body(sheet, clip: current, rect: NSRect(x: 14, y: 14, width: 540, height: 360), editable: false)
        sheet.handleKey = { [weak sheet] event in
            if event.keyCode == 49 || (event.keyCode == 16 && event.modifierFlags.contains(.command)) { sheet?.end(false); return true }
            return false
        }
        if !current.isSnippet { presentedHistory = current.id }
        present(sheet, focus: sheet.surface)
    }

    func configure() {
        guard historyEnabled else { return }
        let sheet = Dialog(L.text("clipDialogs.clipboardHistory"), size: NSSize(width: 520, height: 426), confirm: L.text("clipDialogs.save"))
        let record = Check(L.text("clipDialogs.recordNewCopiesInThe"), value: options.recording) { _ in }
        let days = [1, 3, 7, 14, 30], counts = [50, 100, 200, 500]
        let age = Picker(days.map { L.text("clipDialogs.keepDays", $0) }, selected: days.firstIndex(of: options.days) ?? 2) { _ in }
        let limit = Picker(counts.map { L.text("clipDialogs.upToItems", $0) }, selected: counts.firstIndex(of: options.count) ?? 2) { _ in }
        let excluded = NSTextField(string: options.excluded.joined(separator: ", "))
        excluded.placeholderString = L.text("clipDialogs.eGComAppleMobilesms")
        excluded.setAccessibilityLabel(L.text("clipDialogs.excludedAppIds"))
        age.setAccessibilityLabel(L.text("clipDialogs.retention"))
        limit.setAccessibilityLabel(L.text("clipDialogs.maximumItems"))
        let exclusionLabel = sheet.note(L.text("clipDialogs.alsoExcludeTheseAppsComma"), y: 262, height: 22)
        func showExclusions(_ enabled: Bool) {
            excluded.isEnabled = enabled
            exclusionLabel.textColor = enabled ? .secondaryLabelColor : .disabledControlTextColor
        }
        let unfiltered = Check(L.text("clipDialogs.unfiltered"), value: !options.filtersCopies) { showExclusions(!$0) }
        showExclusions(options.filtersCopies)
        let warning = L.text("clipDialogs.unfilteredWarning")
        unfiltered.setAccessibilityHelp(warning)
        sheet.surface.install(record, age, limit, unfiltered, excluded)
        record.place(22, 16, 476, 26)
        _ = sheet.note(L.text("clipDialogs.storesUpTo24Mb"), y: 48, height: 54)
        age.place(22, 108, 160, 30)
        limit.place(194, 108, 160, 30)
        let rule = Line()
        sheet.surface.addSubview(rule)
        rule.place(22, 151, 476, 1)
        unfiltered.place(22, 164, 476, 26)
        _ = sheet.note(warning, y: 196, height: 56)
        excluded.place(22, 288, 476, 26)
        let message = sheet.note(monitor.needsPermission ? L.text("clipDialogs.setPimtapToAlwaysAllow") : L.text("clipDialogs.reducingEitherLimitImmediatelyDeletes"), y: 326, height: 42)
        sheet.handleKey = { [weak sheet] event in
            guard let sheet else { return false }
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if event.keyCode == 48, mods.isEmpty || mods == .shift {
                var order: [NSControl] = [record, age, limit, unfiltered]
                if excluded.isEnabled { order.append(excluded) }
                order += [sheet.cancel, sheet.ok]
                let focus = excluded.currentEditor() === sheet.firstResponder ? excluded : sheet.firstResponder
                let index = order.firstIndex { $0 === focus } ?? 0
                let offset = mods == .shift ? -1 : 1
                sheet.makeFirstResponder(order[(index + offset + order.count) % order.count])
                return true
            }
            guard mods.isEmpty, [36, 76, 49].contains(event.keyCode),
                  let button = sheet.firstResponder as? NSButton, button is Check || button is Picker else { return false }
            if !event.isARepeat { button.performClick(nil) }
            return true
        }
        sheet.validate = { [weak self] in
            guard let self else { return false }
            let ok = store.update {
                $0.clips.recording = record.state == .on
                $0.clips.unfiltered = unfiltered.state == .on
                $0.clips.days = days[age.indexOfSelectedItem]
                $0.clips.count = counts[limit.indexOfSelectedItem]
                $0.clips.excluded = excluded.stringValue.split { $0 == "," || $0 == "，" || $0.isWhitespace }.map(String.init)
            }
            if !ok { message.stringValue = L.text("clipDialogs.canTSaveCheckSettings"); message.textColor = .systemRed }
            return ok
        }
        present(sheet, focus: record) { [weak self] in self?.updateOptions() }
    }

    private func updateOptions() {
        monitor.start()
        reload(keeping: current?.id, selectFirst: false)
        onChange?()
        notice(library.problem)
    }
}
