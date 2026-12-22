import Foundation
import Testing
@testable import PimTapKit

@Test func pinyinAndRanking() {
    let chat = SearchIndex(names: ["雾星"], extra: [])
    let work = SearchIndex(names: ["企业雾星"], extra: [])
    #expect(chat.rank(Query("ＷＸ")) == 2)
    #expect(chat.rank(Query("WUXING")) == 2)
    #expect(work.rank(Query("wx")) == 4)
    #expect(work.rank(Query("qiye wx")) == 4)
    #expect(work.rank(Query("企业 wx")) == 4)
    for (word, pronunciation) in [("重庆出行", "cqcx"), ("音乐", "yinyue"), ("银行", "yinhang"), ("音乐", "yy")] {
        #expect(SearchIndex(names: [word], extra: []).rank(Query(pronunciation)) == 2)
    }
}

@Test func nativeAppsHaveBothNames() throws {
    let apps = AppCatalog.load(roots: [URL(fileURLWithPath: "/System/Applications", isDirectory: true)])
    for (id, terms) in [("com.apple.calculator", ["计算器", "jsq", "calculator"]),
                        ("com.apple.finder", ["fd", "访达", "Finder"]),
                        ("com.apple.Music", ["yy", "yinyue", "music"]), ("com.apple.Notes", ["bwl", "notes"])] {
        let app = try #require(apps.first { $0.object.local?.bundleID == id })
        for term in terms { #expect(Query(term).match(app) != nil) }
        #expect(app.object.local?.refreshed() != nil)
    }
}

@Test func mixedSearchPromotesAppNamesButNotMetadata() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    func app(_ title: String, keywords: [String] = []) throws -> Item {
        let folder = try fixture.folder(title + ".app")
        let disk = try #require(DiskObject.read(folder.url, appID: "test." + title, name: title))
        return Item(disk, keywords: keywords)
    }
    let first = try app("云图"), frequent = try app("云台"), other = try app("工具", keywords: ["yt"])
    let file = Item(try #require(DiskObject.read(fixture.file("yt.txt"))))
    let query = Query("yt")
    let hits = [other, file, first, frequent].compactMap { query.match($0) }
    let counts = [file.id: 50, other.id: 20, frequent.id: 3]
    for scope in [Scope.root, .category(.all)] {
        let ordered = Query("yt", scope: scope).ordered(hits, counts: counts)
        #expect(ordered.map { $0.id } == [frequent.id, first.id, file.id, other.id])
    }
    #expect(Query("yt", mode: .files).ordered(hits).first?.id == file.id)
}

@Test func preferenceIsIndependentOfDeliveryOrder() throws {
    let app = try #require(AppCatalog.application(at: AppCatalog.finder))
    let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
    try Data().write(to: fileURL)
    defer { try? FileManager.default.removeItem(at: fileURL) }
    let file = Item(try #require(DiskObject.read(fileURL)))
    let mark = Bookmark(browser: .chrome, sourceID: UUID(), profile: "demo", key: "id", folder: "", address: try #require(WebAddress("https://example.org")))
    let bookmark = Item(.bookmark(mark), title: "wx link", subtitle: "")
    let hits = [app, file, bookmark].map { Hit($0, rank: 2) }
    let query = Query("wx", mode: .apps)
    for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
        let result = query.ordered(order.map { hits[$0] }, counts: [file.id: 2])
        #expect(result.map(\.id) == [file.id, app.id, bookmark.id])
    }
}
