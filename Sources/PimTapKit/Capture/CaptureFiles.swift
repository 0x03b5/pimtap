import AppKit
import ImageIO
import UniformTypeIdentifiers

enum CaptureFiles {
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("截图", isDirectory: true)
    }

    static func pickerDirectory(_ custom: URL?) -> URL {
        let folder = custom ?? defaultDirectory
        if (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { return folder }
        return defaultDirectory.deletingLastPathComponent()
    }

    static func filename(gif: Bool, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return "PimTap " + formatter.string(from: date) + (gif ? ".gif" : ".png")
    }

    // Never follow a replacement symlink at the destination or overwrite an existing file.
    static func save(_ data: Data, named name: String, in directory: URL?) throws -> URL {
        let folder = directory ?? defaultDirectory
        guard folder.isFileURL else { throw CocoaError(.fileWriteInvalidFileName) }
        if directory == nil {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        }
        let original = folder.appendingPathComponent(name)
        for i in 1...100 {
            let url = i == 1 ? original : folder.appendingPathComponent(original.deletingPathExtension().lastPathComponent + " (\(i))").appendingPathExtension(original.pathExtension)
            do { try data.write(to: url, options: .withoutOverwriting); return url }
            catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    static func encode(_ images: [CGImage], fps: Int? = nil) throws -> Data {
        guard !images.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let bytes = NSMutableData()
        let type = fps == nil ? UTType.png : .gif
        guard let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, images.count, nil) else { throw CocoaError(.fileWriteUnknown) }
        if let fps {
            guard (1...100).contains(fps) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        }
        for (index, image) in images.enumerated() {
            try Task.checkCancellation()
            var frameOptions: CFDictionary?
            if let fps {
                // GIF stores hundredths of a second. Round boundaries instead of
                // rounding every frame to the same delay, which accumulates drift.
                let start = (index * 100 + fps / 2) / fps
                let end = ((index + 1) * 100 + fps / 2) / fps
                let delay = Double(end - start) / 100
                frameOptions = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
            }
            CGImageDestinationAddImage(destination, image, frameOptions)
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return bytes as Data
    }
}

extension Settings {
    func captureShortcut() {
        let key = keys.active(.capture)?.display ?? L.text(defaults.captureKey == nil ? "featureSettings.unassigned" : "featureSettings.inactive")
        form.label(L.text("capture.binding", key), width: 335)
        form.button(L.text("featureSettings.setShortcut"), icon: "keyboard", x: 350, width: 146) { [weak self] in
            self?.show(.capture)
        }.identifier = .init("capture.shortcut")
    }

    func captureSettings() {
        form.title(L.text("capture.saveFolder"))
        form.paragraph(L.text("capture.location", (defaults.captureDirectory ?? CaptureFiles.defaultDirectory).path))
        form.button(L.text("capture.choose"), icon: "folder", width: 192, advance: 0) { [weak self] in
            self?.chooseLocation { [weak self] url in self?.updateCaptureDirectory(url) }
        }
        form.button(L.text("capture.reset"), icon: "arrow.uturn.backward", x: 200, width: 190) { [weak self] in
            self?.updateCaptureDirectory(nil)
        }.isEnabled = defaults.captureDirectory != nil
        form.toggle(L.text("capture.autoSnap"), detail: L.text("capture.autoSnapDetail"),
                    value: defaults.autoSnapEnabled, id: "capture.autoSnap") { [weak self] enabled in
            self?.store.update { $0.captureAutoSnap = enabled } ?? false
        }
        form.rule()
        form.title(L.text("capture.usage"))
        form.paragraph(L.text("capture.guide"))
    }

    private func updateCaptureDirectory(_ url: URL?) {
        guard store.update({ $0.captureDirectory = url }) else { return }
        render(keepScroll: true)
        message(L.text("settings.savedAndApplied"))
    }
}
