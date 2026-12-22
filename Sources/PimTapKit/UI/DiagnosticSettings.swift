import AppKit
import UniformTypeIdentifiers

extension Settings {
    func diagnosticControls() {
        form.add(Style.label(L.text("diagnosticSettings.diagnostics"), size: 15, weight: .semibold), width: 195, advance: 0)
        form.button(L.text("diagnosticSettings.exportLog"), icon: "doc.text", x: 207, width: 155, advance: 0) { [weak self] in
            self?.exportDiagnostics()
        }.soft = true
        form.button(L.text("diagnosticSettings.clearLog"), icon: "trash", x: 374, width: 122, destructive: true) { [weak self] in
            self?.confirmClearDiagnostics()
        }
        form.paragraph(L.text("diagnosticSettings.keepsUpToStartupQuit", DiagnosticLog.limit))
    }

    private func exportDiagnostics() {
        guard panel.isVisible, presentedDialog == nil else { return }
        let picker = NSSavePanel()
        picker.allowedContentTypes = [.plainText]
        let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
        picker.nameFieldStringValue = L.text("diagnosticSettings.filename", stamp)
        picker.prompt = L.text("diagnosticSettings.export")
        picker.message = L.text("diagnosticSettings.logsIncludeTimesVersionsArchitectures")
        let include = Check(L.text("diagnosticSettings.includePimtapCrashStacksLast", CrashStack.limit), value: false) { _ in }
        include.setAccessibilityHelp(L.text("diagnosticSettings.readsMacosReportsOnlyAfter"))
        include.sizeToFit()
        picker.accessoryView = include
        preferencePicker = picker
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self, preferencePicker === picker else { return }
            preferencePicker = nil
            guard response == .OK, let url = picker.url, panel.isVisible, helpDialog == nil else { return }
            let reports = include.state == .on ? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Logs/DiagnosticReports", isDirectory: true) : nil
            message(L.text("diagnosticSettings.exportingLog"))
            Task {
                do {
                    let count = try await store.diagnostics.export(to: url, excluding: store.directory, crashesFrom: reports)
                    guard panel.isVisible, page == .backup else { return }
                    if reports == nil { message(L.text("diagnosticSettings.logExportedReviewItBefore")) }
                    else if count == 0 { message(L.text("diagnosticSettings.logExportedWithoutCrashStacks")) }
                    else { message(L.text("diagnosticSettings.logExportedWithCrashStacks", count)) }
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch {
                    guard panel.isVisible, page == .backup else { return }
                    message(L.text("diagnosticSettings.exportFailedChooseAWritable"), error: true)
                }
            }
        }
    }

    private func confirmClearDiagnostics() {
        guard presentedDialog == nil else { return }
        let dialog = Dialog(L.text("diagnosticSettings.clearDiagnosticLog"), size: NSSize(width: 442, height: 164), confirm: L.text("diagnosticSettings.clearLogLabel"))
        _ = dialog.note(L.text("diagnosticSettings.clearDiagnosticsOnThisMac"), y: 18, height: 26, size: 17, title: true)
        _ = dialog.note(L.text("diagnosticSettings.permanentlyDeletesLocalPimtapEvents"), y: 52, height: 48)
        dialog.routeReview()
        presentSettingsDialog(dialog, changesPreferences: false) { [weak self] in
            guard let self else { return }
            Task {
                do {
                    try await store.diagnostics.clear()
                    if panel.isVisible && page == .backup { message(L.text("diagnosticSettings.localLogCleared")) }
                } catch {
                    if panel.isVisible && page == .backup { message(L.text("diagnosticSettings.canTClearLogCheck"), error: true) }
                }
            }
        }
    }
}
