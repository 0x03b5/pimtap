import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers

/// Only query the URLs of displayed ordinary tabs. Never fetch a page or icon
/// over the network, and never enumerate the URLs in a browser's cache.
struct Favicons: Sendable {
    struct Page: Hashable, Sendable {
        let browser: Browser
        let url: URL

        init(_ tab: Tab) {
            browser = tab.browser
            url = tab.address.url
        }

        var candidates: [String] {
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
            parts.fragment = nil
            if parts.path.isEmpty { parts.path = "/" }
            var values = [String]()
            func add() {
                if let value = parts.string, !values.contains(value) { values.append(value) }
            }
            add()
            parts.query = nil
            add()
            parts.path = "/"
            add()
            return values
        }
    }

    let support: URL

    func images(for pages: Set<Page>) -> [Page: CGImage] {
        var matches = [Page: Match]()
        for (browser, group) in Dictionary(grouping: pages, by: \.browser) {
            guard !Task.isCancelled, let profiles = try? BookmarkSource.profileFolders(browser, support: support) else { continue }
            for profile in profiles {
                let remaining = group.filter { matches[$0]?.rank != 0 }
                guard !Task.isCancelled, !remaining.isEmpty else { break }
                let file = profile.appendingPathComponent("Favicons", isDirectory: false)
                let local = HistoryDatabase.read(file, allowRollbackJournal: true) { db in
                    Self.read(remaining, from: db)
                }
                if let local { matches.merge(local) { $0.rank <= $1.rank ? $0 : $1 } }
            }
        }
        return matches.mapValues(\.image)
    }

    private struct Match {
        let rank: Int
        let image: CGImage
    }

    private static func read(_ pages: [Page], from db: OpaquePointer) -> [Page: Match]? {
        let sql = """
            SELECT b.image_data FROM main.icon_mapping AS m
            JOIN main.favicon_bitmaps AS b ON b.icon_id = m.icon_id
            WHERE m.page_url = ?1 COLLATE BINARY AND length(b.image_data) BETWEEN 1 AND 524288
            ORDER BY b.width DESC, b.last_updated DESC LIMIT 4
            """
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else { return nil }
        var found = [Page: Match]()
        for page in pages {
            for (rank, url) in page.candidates.enumerated() {
                guard !Task.isCancelled, sqlite3_reset(query) == SQLITE_OK,
                      sqlite3_bind_text(query, 1, url, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { return nil }
                while sqlite3_step(query) == SQLITE_ROW {
                    guard sqlite3_column_type(query, 0) == SQLITE_BLOB, let raw = sqlite3_column_blob(query, 0) else { continue }
                    let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(query, 0)))
                    guard let image = decode(data) else { continue }
                    found[page] = Match(rank: rank, image: image)
                    break
                }
                if found[page] != nil { break }
            }
        }
        return found
    }

    // Chrome stores decoded favicon frames as PNG. Bound both compressed size
    // and pixel dimensions before asking ImageIO to decompress untrusted bytes.
    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...1024).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...1024).contains(height) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}
