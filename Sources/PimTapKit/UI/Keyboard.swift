import AppKit

extension PimTapController {
    func controlTextDidChange(_ notification: Notification) {
        guard hasSession, !suspended, !executing else { return }
        if field.isComposing { wasComposing = true; return }
        commitText()
    }

    func commitText() {
        guard !field.isComposing else { return }
        let value = field.editor?.string ?? field.stringValue
        if replacing { editing = false }
        replacing = false
        wasComposing = false
        view.showDetails = false
        if value != session.text || WebAddress.looksLikeAddress(value) {
            view.notice("")
            session.type(value)
        }
    }

    func beginEditing() {
        editing = true
        session.results.chooseAction(0)
        render()
    }

    func endEditing() {
        editing = false
        replacing = false
        if field.selection.length > 0 {
            field.editor?.setSelectedRange(NSRange(location: NSMaxRange(field.selection), length: 0))
        }
    }

    // A focused button owns Return until navigation moves back to a row or action.
    private func resumeResultNavigation() {
        if panel.firstResponder is NSButton { panel.focus() }
        endEditing()
    }

    func flagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard hasSession, !suspended, !field.isComposing else { return }
        let modifiers = flags.intersection([.command, .control, .option, .shift])
        let command = modifiers == .command
        if command && !commandHeld && !view.showDetails && !session.calculating && session.scope.website == nil {
            session.results.freeze()
            view.list.numberVisible()
        } else if !command { view.list.removeNumbers() }
        commandHeld = command
        if optionHeld != (modifiers == .option) {
            optionHeld = modifiers == .option
            view.showActions(actions, selected: session.results.action, option: optionHeld)
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        guard hasSession, !suspended, openDialog == nil else { return false }
        let code = event.keyCode
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if executing { return true }
        if field.isComposing {
            wasComposing = true
            Task { @MainActor [weak self] in
                guard let self, hasSession, wasComposing, !field.isComposing else { return }
                commitText()
            }
            return false
        }
        let inText = field.editor != nil && panel.firstResponder === field.editor
        if !inText, let button = panel.firstResponder as? NSButton {
            if mods.isEmpty && (code == 36 || code == 76 || code == 49) {
                if !event.isARepeat { button.performClick(nil) }
                return true
            }
            if code == 53 && mods.isEmpty { resumeResultNavigation(); return true }
            if code == 48 && mods != .control { return false }
            if mods.isEmpty && (123...126).contains(code) { resumeResultNavigation() }
        }
        if event.isARepeat && ![123, 124, 125, 126, 51, 117].contains(code) &&
            (!mods.isEmpty || [36, 76, 48, 53].contains(code)) { return true }
        if mods.isEmpty && session.calculating && (event.characters == "=" || event.characters == "＝") {
            if !event.isARepeat { run(.reuseAnswer) }
            return true
        }
        let key = Shortcut.names[UInt32(code)] ?? ""
        if let digit = Int(key), (1...9).contains(digit) {
            if mods == .command {
                guard !view.showDetails, !session.calculating, session.scope.website == nil else { return true }
                if !commandHeld { flagsChanged(.command) }
                guard let id = view.list.numberedIDs[safe: digit - 1], session.results.rows.contains(where: { $0.id == id }) else { return true }
                let onlySelect = selected == nil || session.results.numberSelectsOnly
                resumeResultNavigation()
                session.results.select(id, user: true)
                render()
                if !onlySelect { runDefault() }
                return true
            }
            if mods == .option {
                if actions.indices.contains(digit - 1) {
                    resumeResultNavigation()
                    session.results.chooseAction(digit - 1)
                    render()
                }
                return true
            }
        }
        if mods == .command {
            switch code {
            case 0: beginEditing(); field.editor?.selectAll(nil); replacing = true
            case 8:
                if field.selection.length > 0 { copySelection() }
                else if session.calculating { run(.copyAnswer) }
                else if session.inTerminal { run(.copyCommand) }
                else if session.address != nil && selected == nil { copyAddress() }
                else if let selected { run(selected.object.webAddress == nil ? .copyPath : .copyURL) }
            case 9:
                if let text = pasteboard.string(forType: .string) {
                    replacing = field.selection.length == (field.stringValue as NSString).length
                    if text.rangeOfCharacter(from: .newlines) != nil, let editor = field.editor {
                        let next = (editor.string as NSString).replacingCharacters(in: field.selection, with: text)
                        if preferences.terminalInput(next, in: session.scope) != nil {
                            replacing = false
                            session.results.select(nil)
                            render()
                            view.notice(L.text("keyboard.pasteOneSingleLineCommand"))
                            return true
                        }
                    }
                    let safe = text.components(separatedBy: .newlines).joined(separator: " ")
                    field.editor?.insertText(safe, replacementRange: field.selection)
                }
            case 7:
                if field.selection.length > 0 { copySelection(cut: true) }
            case 6:
                if session.expressionBeforeFill != nil { navigate { session.undoCalculation() } }
                else { field.editor?.undoManager?.undo() }
            case 2: pinSelected()
            case 16: run(.inspect)
            case 31:
                if session.scope.projectEditor != nil { chooseProjectFolder() }
                else if selected?.kind == .project { run(.chooseEditor) }
                else if selected?.kind == .folder { run(.editFolder) }
                else { run(selected?.kind == .file ? .openWith : .chooseBrowser) }
            case 43: showSettings(contextSettings)
            case 44: showGuide()
            case 15: refreshFromKeyboard()
            case 36, 76:
                if selected?.kind == .folder && (session.scope.isSingleLevel || session.query.isPath) { run(.open) }
                else { run(.reveal) }
            case 123, 124:
                beginEditing()
                if code == 123 { field.editor?.moveToBeginningOfLine(nil) } else { field.editor?.moveToEndOfLine(nil) }
            case 125, 126:
                if editing { return false }
                if session.isQuick { movePin(code == 125 ? 1 : -1) }
                else if code == 126 && (session.scope.isSingleLevel || session.pathFolder != nil) { navigate { session.up() } }
                else if code == 125 { session.results.jumpToNew(); render() }
            case 13: dismiss(restore: true)
            default: return false
            }
            return true
        }
        if mods == [.command, .shift] && code == 31 && selected?.kind == .project { run(.chooseEditor); return true }
        if mods == .option && (code == 36 || code == 76) {
            searchWeb()
            return true
        }
        if mods == [.command, .shift] && code == 6 { field.editor?.undoManager?.redo(); return true }
        if mods == .control && (code == 36 || code == 76) && session.scope.folder != nil {
            navigate { session.toggleDepth() }
            return true
        }
        if code == 48 && (mods.isEmpty || mods == .shift || mods == .control) {
            if preferences.keyboardNavigation && mods != .control { return false }
            if mods == .shift { goBack() } else { enterSelection() }
            return true
        }
        if !mods.isEmpty {
            if [123, 124].contains(code) { beginEditing() }
            if [36, 76, 53].contains(code) { return true }
            return false
        }
        switch code {
        case 53:
            if view.showDetails { view.showDetails = false; render() }
            else if editing { endEditing() }
            else if !session.history.isEmpty { goBack() }
            else { dismiss(restore: true) }
        case 36, 76:
            if editing { endEditing(); runDefault() }
            else if let action = actions[safe: session.results.action] { run(action) }
        case 125, 126:
            if editing { endEditing(); return true }
            if !session.visible { session.quick(true, last: code == 126) }
            else { session.results.move(code == 125 ? 1 : -1); render() }
        case 123, 124:
            if editing || session.scope.website != nil { return false }
            if session.scope.isSingleLevel || session.query.isPath {
                if code == 124, selected?.kind == .folder { run(.level) }
                else if code == 123 && session.text.isEmpty { navigate { session.up() } }
                else { beginEditing(); return false }
            } else if !actions.isEmpty {
                let total = actions.count
                session.results.chooseAction((session.results.action + total + (code == 124 ? 1 : -1)) % total)
                render()
            } else { return false }
        case 49 where session.isQuick && session.mode != .mixed:
            session.changeMode(session.mode == .apps ? .files : .apps)
        default:
            if field.selection.length > 0 && field.selection.length == (field.stringValue as NSString).length { replacing = true }
            return false
        }
        return true
    }

    func copySelection(cut: Bool = false) {
        guard let editor = field.editor, field.selection.length > 0 else { return }
        let text = (editor.string as NSString).substring(with: field.selection)
        if ClipBoard.copy(text, to: pasteboard) && cut { editor.delete(nil) }
    }
}
