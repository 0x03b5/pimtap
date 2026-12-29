import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Compiled into both chat panels. Only the normalized pixels go to the model.
struct ChatImage: Identifiable, Sendable {
    let id = UUID()
    let preview: CGImage
    let png: Data
    var label: String { L.text("chat.imageSize", preview.width, preview.height) }
    static let maxBytes = 32 * 1024 * 1024

    init?(_ data: Data) {
        guard data.count <= Self.maxBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...32000).contains(width), (1...32000).contains(height), width * height <= 80_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else { return nil }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), bytes.length <= 8 * 1024 * 1024 else { return nil }
        preview = image
        png = bytes as Data
    }

    static func file(_ url: URL) -> Data? {
        guard url.isFileURL, let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= maxBytes else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    @MainActor static func paste(from board: NSPasteboard, enabled: Bool, receive: (Data?) -> Void) -> Bool {
        let types: [NSPasteboard.PasteboardType] = [.png, .init(UTType.jpeg.identifier), .tiff, .init(UTType.heic.identifier), .init(UTType.webP.identifier), .init(UTType.gif.identifier)]
        guard let type = board.availableType(from: types) else { return false }
        if !enabled && board.availableType(from: [.string]) != nil { return false }
        receive(enabled ? board.data(forType: type) : nil)
        return true
    }
}
