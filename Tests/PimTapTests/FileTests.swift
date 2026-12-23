import Foundation
import Testing
@testable import PimTapKit

struct Fixture {
    let root: URL
    let policy: FilePolicy
    init() throws {
        root = URL(fileURLWithPath: "/private/tmp/PimTap-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        policy = FilePolicy(roots: [root])
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    @discardableResult func file(_ name: String, text: String = "fixture") throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: false)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    func folder(_ name: String) throws -> DiskObject {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try #require(DiskObject.read(url))
    }
}

@Test func fileIdentityAndExclusions() throws {
    let f = try Fixture()
    defer { f.remove() }
    var policy = f.policy
    let report = try f.file("project/报告.pdf")
    let appFile = try f.file("project/Test.app/Contents/document.txt")
    let hidden = try f.file("project/.hidden")
    let document = try f.file("project/示例.pages")
    let excluded = try f.file("project/node_modules/package/index.ts")
    let alias = f.root.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: report.deletingLastPathComponent())
    #expect(policy.resolve(alias) == nil)
    #expect(policy.resolve(alias.appendingPathComponent("报告.pdf")) == nil)
    #expect(policy.resolve(appFile) == nil)
    #expect(policy.resolve(hidden) == nil)
    #expect(policy.resolve(hidden, showHidden: true)?.kind == .file)
    #expect(policy.resolve(excluded) == nil)
    #expect(policy.resolve(document)?.kind == .file)
    let original = try #require(policy.resolve(report))
    #expect(original.refreshed()?.id == original.id)
    try FileManager.default.moveItem(at: report, to: f.root.appendingPathComponent("moved.pdf"))
    try f.file("project/报告.pdf", text: "replacement")
    #expect(original.refreshed() == nil)
    #expect(policy.resolve(report)?.id != original.id)
    policy.excludedSuffixes = ["pdf"]
    #expect(policy.resolve(report) == nil)
    policy.excludes = [report.deletingLastPathComponent()]
    #expect(policy.resolve(document) == nil)
    #expect(!policy.allowed(URL(fileURLWithPath: f.root.path + "2/sibling")))
}

@Test func explicitPathsSingleLevelAndLimits() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let folder = try fixture.folder("A")
    try fixture.file("A/项目/二级报告.pdf")
    try fixture.file("A/春季报告.pdf")
    try fixture.file("A/报告.txt")
    try fixture.file("A/.隐藏")
    try fixture.file("A/pdf_报告说明.txt")
    let p = fixture.policy
    let path = LocalSearch.path(Query(folder.url.path + "/"), policy: p)
    #expect(path.hits.first?.item.kind == .folder)
    let scope = Scope.directory(folder, .current)
    let blank = LocalSearch.children(Query("", scope: scope), policy: p, limit: 20)
    #expect(blank.hits.count == 4)
    #expect(blank.hits.first?.item.title == "项目")
    #expect(blank.hits.allSatisfy { $0.item.subtitle == L.text("items.thisFolder") })
    for query in ["pdf baogao", "pdf 报告", "pdf", "pdf 春季"] {
        let batch = LocalSearch.children(Query(query, scope: scope), policy: p, limit: 20)
        #expect(batch.hits.map(\.item.title) == ["春季报告.pdf"])
    }
    let dirs = LocalSearch.children(Query(",", scope: scope), policy: p, limit: 20)
    #expect(dirs.hits.map(\.item.title) == ["项目"])
    let hidden = LocalSearch.children(Query(".隐", scope: scope), policy: p, limit: 20)
    #expect(hidden.hits.map(\.item.title) == [".隐藏"])
    let partial = LocalSearch.children(Query("", scope: scope), policy: p, limit: 1)
    #expect(partial.state == .partial)
    try FileManager.default.moveItem(at: folder.url, to: fixture.root.appendingPathComponent("other"))
    _ = try fixture.folder("A")
    #expect(LocalSearch.children(Query("", scope: scope), policy: p, limit: 20).state == .changed)
}

@Test func applicationScanAndUnsafeDocuments() throws {
    let f = try Fixture()
    defer { f.remove() }
    let info: [String: Any] = ["CFBundleIdentifier": "org.example.fixture", "CFBundleName": "ExampleKit", "CFBundlePackageType": "APPL"]
    let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    for name in ["A", "B"] {
        let url = try f.file("\(name)/ExampleKit.app/Contents/Info.plist")
        try data.write(to: url)
    }
    let all = AppCatalog.load(roots: [f.root], includeFinder: false)
    #expect(all.count == 2)
    #expect(Set(all.map(\.id)).count == 2)
    let known = try #require(all.first)
    #expect(Query("pdf").match(known, aliases: ["pdf": known.id])?.rank == 0)
    try FileManager.default.removeItem(at: try #require(known.object.local?.url))
    #expect(known.object.local?.refreshed() == nil)
    #expect(AppCatalog.load(roots: [f.root], includeFinder: false).count == 1)
    let script = try f.file("test.command")
    #expect(f.policy.resolve(script)?.isSafeToOpen == false)
    let executable = try f.file("test.txt")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    #expect(f.policy.resolve(executable)?.isSafeToOpen == false)
    if FileManager.default.fileExists(atPath: "/Applications/Safari.app") {
        let safari = AppCatalog.application(at: URL(fileURLWithPath: "/Applications/Safari.app"))
        #expect(safari?.object.local?.refreshed()?.bundleID == Browser.safari.bundleID)
    }
}

@Test func wrappedAppIndexesLocalizedNamesAndRevalidatesTheOuterApp() throws {
    let f = try Fixture()
    defer { f.remove() }
    let outer = try f.folder("Reader.app").url
    let inner = "Reader.app/Wrapper/Books.app"
    let link = outer.appendingPathComponent("WrappedBundle")
    try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "Wrapper/Books.app")
    func write(_ file: String, _ values: [String: String]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: f.file(inner + "/" + file))
    }
    try write("Info.plist", ["CFBundleIdentifier": "org.example.books", "CFBundlePackageType": "APPL",
                             "CFBundleName": "Books", "CFBundleDisplayName": "星海阅读"])
    try write("zh-Hans.lproj/InfoPlist.strings", ["CFBundleDisplayName": "星海书"])
    try write("en.lproj/InfoPlist.strings", ["CFBundleDisplayName": "Star Library"])
    let apps = AppCatalog.load(roots: [f.root], includeFinder: false)
    try #require(apps.count == 1)
    let item = apps[0]
    #expect(item.title == (L.language == "en" ? "Star Library" : "星海书"))
    for word in ["星海书", "xhs", "xinghaishu", "Star Library", "Reader", "Books"] {
        #expect(Query(word).match(item) != nil)
    }
    let disk = try #require(item.object.local)
    #expect(disk.url.path == outer.path)
    #expect(disk.refreshed()?.bundleID == "org.example.books")
    try FileManager.default.removeItem(at: f.root.appendingPathComponent(inner + "/zh-Hans.lproj/InfoPlist.strings"))
    let fallback = try #require(AppCatalog.application(at: outer))
    #expect(fallback.title == (L.language == "en" ? "Star Library" : "星海阅读"))
    #expect(Query("xhyd").match(fallback) != nil)
    try write("Info.plist", ["CFBundleIdentifier": "org.example.replaced", "CFBundlePackageType": "APPL"])
    #expect(disk.refreshed() == nil)
}

@Test func wrappedAppRejectsRedirectedBundlesAndResources() throws {
    let f = try Fixture()
    defer { f.remove() }
    let manager = FileManager.default
    let outer = try f.folder("Reader.app").url
    let inner = try f.folder("Reader.app/Wrapper/Books.app").url
    let info = try f.file("Reader.app/Wrapper/Books.app/Info.plist",
                          text: "{ CFBundleIdentifier = org.example.books; CFBundlePackageType = APPL; }")
    let link = outer.appendingPathComponent("WrappedBundle")
    #expect(AppCatalog.application(at: outer) == nil)
    try manager.createSymbolicLink(atPath: link.path, withDestinationPath: inner.path)
    #expect(AppCatalog.application(at: outer) == nil)
    try manager.removeItem(at: link)
    try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "Wrapper/Books.app")
    let outside = try f.file("Other/InfoPlist.strings", text: "CFBundleDisplayName = ExternalName;")
    try manager.createSymbolicLink(at: inner.appendingPathComponent("en.lproj"), withDestinationURL: outside.deletingLastPathComponent())
    let item = try #require(AppCatalog.application(at: outer))
    #expect(Query("ExternalName").match(item) == nil)
    let moved = f.root.appendingPathComponent("Other/Info.plist")
    try manager.moveItem(at: info, to: moved)
    try manager.createSymbolicLink(at: info, withDestinationURL: moved)
    #expect(AppCatalog.application(at: outer) == nil)
    #expect(item.object.local?.refreshed() == nil)
    try manager.removeItem(at: inner)
    try manager.createSymbolicLink(at: inner, withDestinationURL: moved.deletingLastPathComponent())
    #expect(AppCatalog.application(at: outer) == nil)
}

@MainActor @Test func spotlightNoDegenerateCompoundPredicates() {
    for input in ["wx", "md", "'hello", "md report", ",folder", "a b c"] {
        let predicate = FileSearch.predicate(for: Query(input))
        #expect(predicate != nil)
        if let compound = predicate as? NSCompoundPredicate { #expect(compound.subpredicates.count >= 2) }
    }
    #expect(FileSearch.predicate(for: Query("'")) == nil)
}

@Test func replacedAuthorizedRootIsNotInherited() throws {
    let f = try Fixture()
    defer { f.remove() }
    let root = try f.folder("Chosen")
    var prefs = Preferences()
    prefs.searchHome = false
    prefs.addRoot(root, to: \.fileRoots)
    #expect(prefs.knownFiles.first?.id == root.id)
    #expect(prefs.filePolicy.verified().roots.count == 1)
    try FileManager.default.moveItem(at: root.url, to: f.root.appendingPathComponent("Moved"))
    let alternate = try f.folder("Chosen")
    let newFile = try f.file("Chosen/Report.txt")
    #expect(prefs.filePolicy.verified().roots.isEmpty)
    #expect(prefs.filePolicy.resolve(newFile) == nil)
    prefs.addRoot(alternate, to: \.fileRoots)
    #expect(prefs.filePolicy.resolve(newFile) != nil)
}

@Test func directoryCacheFollowsContentsOptionsAndIdentity() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let original = try fixture.folder("Current")
    let first = try fixture.file("Current/第一份报告.txt")
    try fixture.file("Current/.隐藏.txt")
    let scope = Scope.directory(original, .current)
    func read(_ text: String, cache: DirectoryListing? = nil, policy: FilePolicy? = nil) -> FileBatch {
        LocalSearch.children(Query(text, scope: scope), policy: policy ?? fixture.policy, limit: 30, cached: cache)
    }
    let snapshot = try #require(read("").listing)
    let result = read("baogao", cache: snapshot)
    #expect(result.hits.count == 1)
    #expect(result.hits.first?.item === snapshot.items.first)
    #expect(read(".隐", cache: snapshot).hits.map(\.item.title) == [".隐藏.txt"])
    var blocked = fixture.policy
    blocked.excludedSuffixes = ["txt"]
    #expect(read("", cache: snapshot, policy: blocked).hits.isEmpty)
    try fixture.file("Current/第二份报告.txt")
    #expect(read("报告", cache: snapshot).hits.count == 2)
    let old = try #require(fixture.policy.resolve(first))
    try Data("different".utf8).write(to: first, options: .atomic)
    #expect(fixture.policy.verifiedFile(old) == nil)
    #expect(!read("报告", cache: snapshot).hits.contains(where: { $0.id == old.id }))
    try FileManager.default.moveItem(at: original.url, to: fixture.root.appendingPathComponent("Archive"))
    try fixture.file("Current/替换.txt")
    #expect(read("", cache: snapshot).state == .changed)
}

@Test func protectedRootsFilteringAndApplicationReplacement() throws {
    let home = FilePolicy.home
    let implicit = FilePolicy(roots: [home])
    for component in ["documents", "Documents", "DESKTOP", "downloads", "Library", "piCTures", "Music", "Movies"] {
        #expect(!implicit.allowed(home.appendingPathComponent(component + "/example.txt", isDirectory: false)))
    }
    let fixture = try Fixture()
    defer { fixture.remove() }
    let root = try fixture.folder("Apps")
    var prefs = Preferences()
    prefs.addRoot(root, to: \.appRoots)
    func scan() -> [Item] {
        let policy = FilePolicy(roots: prefs.appRoots, boundRoots: prefs.applicationPolicy.boundRoots).verified()
        return AppCatalog.load(policy: policy, includeFinder: false)
    }
    let info = "<plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>org.example.Fixture</string></dict></plist>"
    let path = "Apps/Example.app/Contents/Info.plist"
    try fixture.file(path, text: info)
    #expect(scan().count == 1)
    try FileManager.default.moveItem(at: root.url, to: fixture.root.appendingPathComponent("Old"))
    try fixture.file(path, text: info)
    #expect(!prefs.applicationPolicy.verified().allowed(root.url))
    #expect(scan().isEmpty)
}

@MainActor @Test func fullTextNeverDropsTerms() async {
    let input = Query("'" + (1...24).map { "word\($0)" }.joined(separator: " "))
    let allTerms = FileSearch.predicate(for: input) as? NSCompoundPredicate
    #expect(allTerms?.subpredicates.count == 24)
    let long = Query(input.raw + " another")
    let scanner = FileSearch()
    let batch = await withCheckedContinuation { callback in
        scanner.start(long, policy: FilePolicy(roots: [FilePolicy.home]), limit: 1) { callback.resume(returning: $0) }
    }
    #expect(batch.state == .longQuery && batch.hits.isEmpty)
}
