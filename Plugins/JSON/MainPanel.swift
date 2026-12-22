import AppKit

final class MainPanel: PluginPanel {
    init() {
        super.init(height: 490)
        title = L.text("plugin.json.title")
        label(L.text("mainPanel.jsonText"), y: 17)
        let text = editor(L.text("mainPanel.jsonText"), y: 49, height: 377)
        text.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        initialFirstResponder = text
        let status = self.status
        status.stringValue = L.text("mainPanel.localOnlyUpTo512")
        status.place(20, 448, 246, 23)
        func format(_ pretty: Bool) {
            do {
                let result = try JSONFormat.format(text.string, pretty: pretty)
                let range = NSRange(location: 0, length: (text.string as NSString).length)
                text.insertText(result, replacementRange: range)
                text.scrollRangeToVisible(NSRange(location: 0, length: 0))
                status.stringValue = pretty ? L.text("mainPanel.formatted") : L.text("mainPanel.minified")
            } catch JSONFormat.Problem.tooLarge { status.stringValue = L.text("mainPanel.tooLargeShortenAndRetry") }
            catch { status.stringValue = L.text("mainPanel.invalidJsonOriginalKept") }
        }
        button(L.text("pimTapDelegate.copy"), x: 278, width: 80) { [weak self] in self?.copy(text.string) }
        button(L.text("mainPanel.minify"), x: 366, width: 80) { format(false) }
        button(L.text("mainPanel.format"), x: 454, width: 130, primary: true) { format(true) }
        submit = { format(true) }
    }
}
