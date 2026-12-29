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

@Test func appSearchToleratesMissingSyllableFinalG() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let folder = try fixture.folder("Video.app")
    let disk = try #require(DiskObject.read(folder.url, appID: "test.video", name: "Video"))
    let video = Item(disk, alternatives: ["腾寻视频"], keywords: ["stream"])
    for term in ["腾寻", "tengxun", "tx"] {
        #expect(Query(term).match(video)?.rank == 2)
    }
    #expect(Query("video").match(video)?.rank == 1)
    for term in ["tenx", "tenxu", "tenxun", "ＴＥＮＸＵＮ", "tenxunshipin", "tenxun 视频", "tenxun stream", "stream tenxun"] {
        #expect(Query(term).match(video)?.rank == SearchIndex.fuzzyPinyinRank)
    }
    #expect(Query("tenxun 会议").match(video) == nil)
    #expect(Query("tenxun").match(video, aliases: ["tenxun": video.id])?.rank == 0)
    let file = Item(try #require(DiskObject.read(fixture.file("腾寻视频.txt"))))
    #expect(Query("tenxun").match(file) == nil)
}

@Test func fuzzyPinyinRespectsSyllableBoundariesAndSortsAfterDirectHits() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    func app(_ title: String) throws -> Item {
        let folder = try fixture.folder(title + ".app")
        return Item(try #require(DiskObject.read(folder.url, appID: "test." + title, name: title)))
    }
    let fuzzy = try app("星光"), direct = try app("新光")
    let query = Query("xinguang")
    let hits = try [fuzzy, direct].map { try #require(query.match($0)) }
    #expect(query.ordered(hits, counts: [fuzzy.id: 100]).first?.id == direct.id)
    #expect(Query("xinuang").match(direct) == nil)
    #expect(Query("shanhai").match(try app("上海")) != nil)
    #expect(Query("donfang").match(try app("东方"))?.rank == SearchIndex.fuzzyPinyinRank)
    #expect(Query("tenxun").match(try app("腾寻会议 TengXun Meeting"))?.rank == SearchIndex.fuzzyPinyinRank)
    #expect(Query("xinchen").match(try app("行程"))?.rank == SearchIndex.fuzzyPinyinRank)
    #expect(Query("meetinzhong").match(try app("Meeting 中心")) == nil)
}

@Test func mixedSearchPromotesFuzzyAppNamesAheadOfFiles() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let video = try ProjectFixture.app("腾讯视频", bundle: "test.video", selector: nil, files: fixture)
    let meeting = try ProjectFixture.app("腾讯会议", bundle: "test.meeting", selector: nil, files: fixture)
    let file = Item(try #require(DiskObject.read(fixture.file("tenxun-en-dark.png"))))
    let counts = [file.id: 50, video.id: 3]
    for scope in [Scope.root, .category(.all)] {
        let query = Query("tenxun", scope: scope)
        let hits = try [file, meeting, video].map { try #require(query.match($0)) }
        #expect(query.ordered(hits, counts: counts).map(\.id) == [video.id, meeting.id, file.id])
        let alias = try #require(query.match(file, aliases: ["tenxun": file.id]))
        #expect(query.ordered([hits[1], alias]).first?.id == file.id)
        #expect(Query("tenxun", mode: .files).ordered(hits).first?.id == file.id)
    }

    let withKeyword = Item(video.object, title: video.title, subtitle: "", keywords: ["dark"])
    for term in ["tenxun dark", "dark tenxun"] {
        let query = Query(term)
        let hits = try [withKeyword, file].map { try #require(query.match($0)) }
        #expect(query.ordered(hits).first?.id == file.id)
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

@Test func pimTapAppLeadsMixedResultsForBothSpellings() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let info = try fixture.file("PimTap.app/Contents/Info.plist")
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "org.pimtap.app"],
                                       format: .xml, options: 0).write(to: info)
    let app = try #require(AppCatalog.load(roots: [fixture.root], includeFinder: false).first)
    let folder = Item(try fixture.folder("pimtap"))
    let address = try #require(WebAddress("https://example.org"))
    let tab = Tab(browser: .chrome, session: UUID(), profile: "fixture", window: 1, number: 1, address: address)
    for term in ["pimtap", "pimtab"] {
        let web = Item(.tab(tab), title: term, subtitle: "Chrome")
        for scope in [Scope.root, .category(.all)] {
            let query = Query(term, scope: scope, mode: .mixed)
            #expect(query.match(app)?.rank == 1)
            let hits = [web, folder, app].compactMap { query.match($0) }
            #expect(query.ordered(hits, counts: [web.id: 10, folder.id: 20]).first?.id == app.id)
        }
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
