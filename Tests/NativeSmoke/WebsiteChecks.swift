#if DEBUG
import AppKit
@testable import PimTapKit

extension NativeChecks {
    func websites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let store = PreferenceStore(directory: root)
        let settings = Settings(store: store, keys: HotKeys())
        let launcher = PimTapController(store: store)
        let session = launcher.session, panel = launcher.panel, view = launcher.view
        let prefix = "website-" + L.language + "-"
        defer {
            settings.close()
            launcher.dismiss(restore: true)
            try? FileManager.default.removeItem(at: root)
        }
        store.update { $0.searchHome = false }
        session.indexing = false
        var delivered = [URL]()
        launcher.openWebPage = { url, _ in delivered.append(url) }
        var sendingFixture = false
        panel.intercept = { [weak launcher] event in
            guard sendingFixture else { return true }
            return launcher?.handle(event) ?? true
        }
        settings.panel.intercept = { _ in true }
        panel.ignoresMouseEvents = true
        settings.panel.ignoresMouseEvents = true
        launcher.settings = { settings.show($0, object: $1) }
        settings.onClose = { _ in launcher.resume() }
        settings.tryWebsite = { site in settings.close(); launcher.tryWebsite(site) }
        defer { launcher.settings = nil; settings.onClose = nil; settings.tryWebsite = nil }
        func input(_ text: String) throws {
            guard let editor = launcher.field.editor else { throw SmokeFailure("No website field editor") }
            editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            try check(session.text == text, "Website input reaches session")
        }
        func press(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) {
            sendingFixture = true
            defer { sendingFixture = false }
            let chars = code == 48 ? (modifiers == .shift ? "\u{19}" : "\t") : code == 36 ? "\r" : ""
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code)!
            if code == 48 { NSApp.sendEvent(event) } else { panel.sendEvent(event) }
        }
        func snapshot(_ window: NSPanel, _ name: String) async throws {
            try await Task.sleep(for: .milliseconds(140))
            guard let content = window.contentView else { throw SmokeFailure("missing website view") }
            try capture(content, prefix + name)
            if CommandLine.arguments.contains("--website-images") {
                try captureOwnedWindow(window.windowNumber, to: output.appendingPathComponent(prefix + name + "-window.png").path)
            }
        }
        panel.appearance = NSAppearance(named: .aqua)
        settings.panel.appearance = panel.appearance
        launcher.show()
        try await eventually("Website search takes focus") { panel.isKeyWindow }
        print("Website checks on \(ProcessInfo.processInfo.operatingSystemVersionString), scale \(panel.backingScaleFactor)")
        try input("gh")
        try check(launcher.actions == [.openWebsite, .searchRepositories, .editWebsite], "Default website actions")
        try await snapshot(panel, "open")
        let originalSize = panel.frame.size
        panel.setContentSize(NSSize(width: 620, height: originalSize.height))
        view.layoutSubtreeIfNeeded()
        try check(!view.detail.isHidden && view.preview.isHidden, "Narrow layout exposes website details")
        view.detail.performClick(nil)
        view.layoutSubtreeIfNeeded()
        try check(!view.preview.isHidden && !view.preview.searchSite.isHidden, "Narrow detail retains Tab action")
        press(53)
        panel.setContentSize(originalSize)
        press(36)
        try await eventually("Return delivers homepage") { delivered.map(\.absoluteString) == [WebsiteShortcut.github.home] && !launcher.hasSession }
        launcher.show()
        try await eventually("Reopen at root") { panel.isKeyWindow }
        try input("gh")
        press(48)
        try check(session.scope.website == .github && session.text.isEmpty && launcher.field.editor != nil, "Tab enters website with focus")
        press(36)
        try check(delivered.count == 1 && launcher.actions.isEmpty && view.list.isHidden, "Empty query is inert")
        guard let queryEditor = launcher.field.editor else { throw SmokeFailure("No query editor") }
        queryEditor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: queryEditor.selectedRange())
        for code: UInt16 in [36, 48, 53] {
            try check(launcher.field.isComposing && !launcher.handle(event(code)) && session.text.isEmpty, "IME owns website key \(code)")
        }
        queryEditor.unmarkText()
        try input("C++ & 中文")
        let expected = "https://github.com/search?q=C%2B%2B%20%26%20%E4%B8%AD%E6%96%87&type=repositories"
        try check(view.preview.location.stringValue == expected && !view.preview.isHidden && view.detail.isHidden, "Encoded address in single column")
        try await snapshot(panel, "query")
        panel.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(450))
        try await snapshot(panel, "dark")
        try input(String(repeating: "宽度", count: 250))
        try check((view.preview.documentView?.frame.height ?? 0) > view.preview.contentSize.height, "Long URLs scroll without hiding actions")
        view.applyAppearance(solid: true, contrast: true, reduceMotion: true, scale: 1.4)
        view.layoutSubtreeIfNeeded()
        try check(view.list.isHidden && !view.preview.isHidden && launcher.actions.count == 1, "High contrast and larger text retain search")
        view.applyAppearance(solid: false, contrast: false, reduceMotion: false, scale: 1)
        press(48, .shift)
        try check(session.scope == .root && session.text == "gh" && launcher.actions.first == .openWebsite, "Back restores original action")
        store.update { $0.keyboardNavigation = true }
        launcher.refreshResults()
        press(48, .control)
        try check(session.scope.website == .github, "Control Tab enters with keyboard navigation")
        try input("C++ & 中文")
        press(36)
        try await eventually("Return delivers exactly the previewed address") { delivered.last?.absoluteString == expected && !launcher.hasSession }
        try check(delivered.count == 2, "Single delivery per submit")
        launcher.show()
        try input("gh")
        launcher.run(.editWebsite)
        guard let editor = settings.websiteEditor else { throw SmokeFailure("Missing website editor") }
        try check(editor.preview.stringValue == WebsiteShortcut.github.sample?.original, "Template sample")
        try await snapshot(settings.panel, "editor")
        editor.alias.stringValue = "calc"
        settings.saveWebsite()
        try check(editor.alias.currentEditor() != nil && store.value.websites == [.github], "Alias conflicts keep the draft")
        settings.show(.websites)
        try await snapshot(settings.panel, "directory")
        settings.removeWebsite(.github)
        guard let dialog = settings.helpDialog else { throw SmokeFailure("Missing confirmation") }
        try check(dialog.firstResponder === dialog.cancel, "Delete defaults to cancel")
        dialog.end(false)
        settings.editWebsite(nil)
        guard let custom = settings.websiteEditor else { throw SmokeFailure("Missing add form") }
        custom.name.stringValue = "Docs"
        custom.alias.stringValue = "docs"
        custom.home.stringValue = "https://docs.example.org/"
        custom.template.stringValue = "https://docs.example.org/?q="
        custom.insertToken()
        try check(custom.draft.hasSearch && custom.preview.stringValue.hasSuffix("Swift%20UI"), "Insert query placeholder and refresh preview")
        custom.template.stringValue = ""
        settings.saveWebsite()
        try check(store.value.websites.count == 2, "Add an open-only shortcut")
        try check(!settings.isOpen && session.text == "docs", "Save returns to launcher with alias")
        try check(launcher.actions == [.openWebsite, .editWebsite], "No search action without template")
        launcher.enterSelection()
        try check(session.scope == .root, "No website range without template")
        launcher.openWebPage = { _, _ in throw CocoaError(.fileNoSuchFile) }
        press(36)
        try await eventually("Browser failure preserves shortcut and shows recovery") {
            !launcher.executing && session.text == "docs" && view.toast.stringValue == L.text("website.openFailed")
        }
        launcher.openWebPage = { url, _ in delivered.append(url) }
        let review = WebsiteShortcut(id: UUID(), name: "Example", alias: "reviewsite", home: "https://重庆.example/", template: "")
        store.update { $0.websites.append(review) }
        try input(review.alias)
        press(36)
        guard let confirm = launcher.openDialog as? Dialog else { throw SmokeFailure("Missing website host review") }
        try check(confirm.firstResponder === confirm.cancel, "Changed host requires explicit approval")
        confirm.end(false)
        try input("gh")
        launcher.enterSelection()
        try input("private")
        store.update { $0.websites.removeFirst() }
        press(36)
        try await eventually("Stale shortcut blocked") { !launcher.executing }
        try check(delivered.count == 2, "No delivery after deletion")
        launcher.refreshResults()
        try check(launcher.actions.isEmpty && !session.issue.isEmpty, "Changed target clears action")
    }
}
#endif
