import CoreGraphics
import Foundation
import ImageIO
import SQLite3
import Testing
import UniformTypeIdentifiers
@testable import PimTapKit

private func iconPage(_ url: String, browser: Browser = .chrome) throws -> Favicons.Page {
    let address = try #require(WebAddress(url))
    return Favicons.Page(Tab(browser: browser, session: UUID(), profile: "test", window: 1, number: 2, address: address))
}

private func png(_ width: Int) throws -> String {
    let data = NSMutableData()
    let context = try #require(CGContext(data: nil, width: width, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(destination))
    return (data as Data).map { String(format: "%02x", $0) }.joined()
}

private func iconDB(_ url: URL, mode: String = "DELETE", rows: String, during: (() throws -> Void)? = nil) throws {
    var database: OpaquePointer?
    defer { sqlite3_close(database) }
    try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
    let sql = """
        PRAGMA journal_mode=\(mode);
        CREATE TABLE icon_mapping(id INTEGER PRIMARY KEY, page_url LONGVARCHAR NOT NULL, icon_id INTEGER, page_url_type INTEGER DEFAULT 0);
        CREATE TABLE favicon_bitmaps(id INTEGER PRIMARY KEY, icon_id INTEGER NOT NULL, last_updated INTEGER DEFAULT 0,
            image_data BLOB, width INTEGER DEFAULT 0, height INTEGER DEFAULT 0, last_requested INTEGER DEFAULT 0);
        CREATE INDEX icon_mapping_page_url_idx ON icon_mapping(page_url);
        CREATE INDEX favicon_bitmaps_icon_id ON favicon_bitmaps(icon_id);
        \(rows)
        """
    try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    try during?()
}

@Test func faviconsPreferExactPageAndRespectBrowserAndOrigin() throws {
    let f = try Fixture()
    defer { f.remove() }
    let reader = Favicons(support: f.root)
    let local = try f.file("Google/Chrome/Default/Favicons", text: "")
    let second = try f.file("Google/Chrome/Profile 3/Favicons", text: "")
    let page = try iconPage("https://gitlab.example.org/work?review=1#comment")
    let root = try iconPage("https://gitlab.example.org/another")
    let other = try iconPage("https://gitlab.example.org:8443/work")
    let edge = try iconPage("https://gitlab.example.org/", browser: .edge)
    let guest = try iconPage("https://guest.example.org/")
    let injected = try iconPage("https://gitlab.example.org.evil.org/")
    try iconDB(local, rows: """
        INSERT INTO icon_mapping(page_url,icon_id) VALUES ('https://gitlab.example.org/',1);
        INSERT INTO favicon_bitmaps(icon_id,width,image_data) VALUES (1,16,X'\(try png(16))');
        """)
    try iconDB(f.file("Google/Chrome/Guest Profile/Favicons", text: ""), rows: """
        INSERT INTO icon_mapping(page_url,icon_id) VALUES ('https://guest.example.org/',1);
        INSERT INTO favicon_bitmaps(icon_id,width,image_data) VALUES (1,16,X'\(try png(16))');
        """)
    try iconDB(second, rows: """
        INSERT INTO icon_mapping(page_url,icon_id) VALUES ('https://gitlab.example.org/work?review=1',3);
        INSERT INTO favicon_bitmaps(icon_id,width,image_data) VALUES
            (3,16,X'\(try png(16))'), (3,32,X'\(try png(32))'), (3,48,X'000000'), (3,1025,X'\(try png(1025))');
        """)
    let original = try Data(contentsOf: second)
    let icons = reader.images(for: [page, root, other, edge, guest, injected])
    #expect(icons.count == 2)
    #expect(icons[page]?.width == 32 && icons[root]?.width == 16)
    #expect(try Data(contentsOf: second) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: second.deletingLastPathComponent().path) == ["Favicons"])
}

@Test func faviconLookupHandlesLiveDatabasesAndRejectsLinks() throws {
    let f = try Fixture()
    defer { f.remove() }
    let reader = Favicons(support: f.root)
    let page = try iconPage("https://example.org/path?x=1", browser: .edge)
    let rows = """
        INSERT INTO icon_mapping(page_url,icon_id) VALUES ('https://example.org/path',1);
        INSERT INTO favicon_bitmaps(icon_id,width,image_data) VALUES (1,24,X'\(try png(24))');
        """
    let file = try f.file("Microsoft Edge/Default/Favicons", text: "")
    for mode in ["PERSIST", "WAL"] {
        try iconDB(file, mode: mode, rows: rows) {
            #expect(reader.images(for: [page])[page]?.width == 24)
        }
        try FileManager.default.moveItem(at: file, to: f.root.appendingPathComponent(mode))
        if mode == "PERSIST" { try FileManager.default.removeItem(atPath: file.path + "-journal") }
    }
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: f.root.appendingPathComponent("WAL"))
    #expect(reader.images(for: [page]).isEmpty)
}
