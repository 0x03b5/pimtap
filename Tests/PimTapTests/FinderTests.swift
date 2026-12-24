import AppKit
import Foundation
import Testing
@testable import FinderSupport
@testable import PimTapKit

@Test func finderTargetsAndExactPaths() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let folder = try fixture.folder("报价 ' %20 & $(pwd) 🐇").url
    let file = try fixture.file(folder.lastPathComponent + "/a b.md")
    let selected = try #require(FinderSelection(source: .items, urls: [file]))
    #expect(selected.directory?.url.path == folder.path)
    #expect(selected.paths == file.path)
    #expect(selected.singleFile && selected.canCreate && selected.unchanged)
    let background = try #require(FinderSelection(source: .container, urls: [folder]))
    #expect(background.paths == nil && background.directory?.url.path == folder.path)
    let one = try #require(FinderSelection(source: .items, urls: [folder]))
    #expect(one.paths == folder.path && one.directory?.url.path == folder.path)
    let many = try #require(FinderSelection(source: .items, urls: [file, folder]))
    #expect(many.paths == file.path + "\n" + folder.path)
    #expect(many.directory == nil && !many.canCreate && many.unchanged)
    #expect(FinderSelection(source: .container, urls: [file]) == nil)
    #expect(FinderSelection(source: .container, urls: [file, folder]) == nil)
    #expect(FinderSelection(source: .items, urls: []) == nil)
    #expect(FinderSelection(source: .items, urls: [URL(string: "https://example.invalid/")!]) == nil)
    #expect(FinderSelection(source: .items, urls: [file, folder.appendingPathComponent("missing")]) == nil)
    let volume = try #require(FinderSelection(source: .container, urls: [URL(fileURLWithPath: "/", isDirectory: true)]))
    #expect(volume.directory?.url.path == "/")
}

@Test func finderFilesAreBlankSafeAndReadyToEdit() throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try f.folder("工作区").url
    let item = try f.file("工作区/README.md")
    let selection = try #require(FinderSelection(source: .items, urls: [item]))
    #expect(FinderFileType.allCases.map(\.rawValue) == ["txt", "md", "docx", "xlsx", "pptx", "sh"])
    for type in FinderFileType.allCases {
        let creator = FinderFiles(selection: selection, type: type)
        let name = try creator.suggestedName()
        let url = try creator.create()
        #expect(url.deletingLastPathComponent().path == folder.path)
        #expect(url.lastPathComponent == name && url.pathExtension == type.rawValue)
        let data = try Data(contentsOf: url)
        switch type {
        case .txt, .md: #expect(data.isEmpty)
        case .sh: #expect(String(decoding: data, as: UTF8.self) == "#!/bin/sh\n")
        default: #expect(data.count > 1000 && data.starts(with: [0x50, 0x4b, 3, 4]))
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(try creator.suggestedName() == type.name(2))
        let next = try creator.create()
        #expect(next.lastPathComponent == type.name(2))
        #expect(try Data(contentsOf: next) == data)
    }
    #expect(try String(contentsOf: item, encoding: .utf8) == "fixture")
}

@Test func finderNeverFollowsLinksOrWritesInsidePackages() throws {
    let f = try Fixture()
    defer { f.remove() }
    let target = try f.folder("real").url
    let alias = f.root.appendingPathComponent("link", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
    let link = try #require(FinderSelection(source: .items, urls: [alias]))
    #expect(link.paths == alias.path && link.directory == nil)
    #expect(FinderSelection(source: .container, urls: [alias]) == nil)
    try f.file("real/notes.md")
    #expect(FinderSelection(source: .items, urls: [alias.appendingPathComponent("notes.md")])?.canCreate == false)
    let package = try f.folder("Tool.app").url
    let inside = try f.file("Tool.app/Contents/item.txt")
    for url in [package, inside] {
        let selection = try #require(FinderSelection(source: .items, urls: [url]))
        #expect(selection.paths == url.path && !selection.canCreate)
        #expect(throws: FinderFailure.changed) { try FinderFiles(selection: selection, type: .txt).create() }
    }
}

@Test func finderFailsClosedAfterItemOrDirectoryReplacement() throws {
    let f = try Fixture()
    defer { f.remove() }
    let selected = try f.file("folder/chosen.txt")
    let parent = selected.deletingLastPathComponent()
    let original = try #require(FinderSelection(source: .items, urls: [selected]))
    let before = try #require(FinderSelection(source: .container, urls: [parent]))
    try FileManager.default.moveItem(at: selected, to: f.root.appendingPathComponent("elsewhere.txt"))
    try f.file("folder/chosen.txt", text: "replacement")
    #expect(!original.unchanged)
    #expect(throws: FinderFailure.changed) { try FinderFiles(selection: original, type: .md).create() }
    try FileManager.default.moveItem(at: parent, to: f.root.appendingPathComponent("moved", isDirectory: true))
    _ = try f.folder("folder")
    #expect(throws: FinderFailure.changed) { try FinderFiles(selection: before, type: .md).create() }
    #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
}

@Test func finderSavePanelCannotRedirectOrOverwrite() throws {
    let f = try Fixture()
    defer { f.remove() }
    let selection = try #require(FinderSelection(source: .container, urls: [f.root]))
    let creator = FinderFiles(selection: selection, type: .sh)
    let existing = try f.file("file.sh", text: "keep")
    let nested = try f.folder("other").url
    let alias = f.root.appendingPathComponent("alias.sh")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: existing)
    #expect(throws: FinderFailure.occupied) { try creator.save(to: existing) }
    #expect(throws: FinderFailure.occupied) { try creator.save(to: alias) }
    #expect(throws: FinderFailure.changed) { try creator.save(to: nested.appendingPathComponent("new.sh")) }
    #expect(throws: FinderFailure.changed) { try creator.save(to: f.root.appendingPathComponent("other.command")) }
    var withQuery = URLComponents(url: f.root.appendingPathComponent("new.sh"), resolvingAgainstBaseURL: false)!
    withQuery.query = "invalid"
    #expect(throws: FinderFailure.changed) { try creator.save(to: withQuery.url!) }
    #expect(try String(contentsOf: existing, encoding: .utf8) == "keep")
    let created = try creator.save(to: f.root.appendingPathComponent("新建 1.sh"))
    #expect(try Data(contentsOf: created) == Data("#!/bin/sh\n".utf8))
    #expect(!FileManager.default.isExecutableFile(atPath: created.path))
}

@Test func finderConcurrentCreationSkipsFoldersAndDanglingSymlinks() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let selection = try #require(FinderSelection(source: .container, urls: [f.root]))
    let creator = FinderFiles(selection: selection, type: .xlsx)
    let occupied = try f.file(creator.type.name(1), text: "untouched")
    _ = try f.folder(creator.type.name(2))
    let link = f.root.appendingPathComponent(creator.type.name(3))
    let outside = f.root.appendingPathComponent("must remain missing")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    #expect(try creator.suggestedName() == creator.type.name(4))
    let urls = try await withThrowingTaskGroup(of: URL.self) { group in
        for _ in 0..<12 { group.addTask { try creator.create() } }
        var urls = Set<URL>()
        for try await url in group { urls.insert(url) }
        return urls
    }
    #expect(urls.count == 12)
    #expect(Set(urls.map(\.lastPathComponent)) == Set((4...15).map { creator.type.name($0) }))
    for url in urls { #expect(try Data(contentsOf: url) == creator.type.contents()) }
    #expect(!FileManager.default.fileExists(atPath: outside.path))
    #expect(try String(contentsOf: occupied, encoding: .utf8) == "untouched")
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.root.path).count == 15)
}

@Test func finderAppsUseOnlySupportedIdentitiesAndTypedTargets() throws {
    let f = try Fixture()
    defer { f.remove() }
    let app = try #require(FinderNode(f.root))
    let script = try f.file("hello ' ; echo test.sh")
    let image = try f.file("image.png")
    let program = try f.folder("Demo.app").url
    let terminal = FinderApplication(bundleID: ApplicationIdentity.terminal, role: .terminal, name: "Terminal", app: app)
    let editor = FinderApplication(bundleID: "dev.zed.Zed", role: .editor, name: "Zed", app: app)
    let file = try #require(FinderSelection(source: .items, urls: [script]))
    let binary = try #require(FinderSelection(source: .items, urls: [image]))
    let many = try #require(FinderSelection(source: .items, urls: [image, script]))
    let dir = try #require(FinderSelection(source: .container, urls: [f.root]))
    let package = try #require(FinderSelection(source: .items, urls: [program]))
    #expect(terminal.target(in: file)?.path == f.root.path)
    #expect(editor.target(in: file)?.path == script.path)
    #expect(editor.target(in: binary) == nil)
    for tool in [terminal, editor] {
        #expect(tool.target(in: many) == nil && tool.target(in: package) == nil)
        #expect(tool.target(in: dir)?.path == f.root.path)
    }
    for id in ["com.tencent.xinWeChat", "com.tencent.qq", "com.jetbrains.toolbox", "com.apple.Safari", "com.jetbrains.fake"] {
        #expect(FinderApplication.role(for: id) == nil)
    }
    for id in ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4", "com.jetbrains.intellij", "com.jetbrains.pycharm"] {
        #expect(FinderApplication.role(for: id) == .editor)
    }
    #expect(FinderApplication.role(for: "com.apple.dt.Xcode") == .xcode)
    #expect(FinderApplication.role(for: "com.googlecode.iterm2") == .terminal)
    #expect(FinderApplication.identifiers.allSatisfy { FinderApplication.role(for: $0) != nil })
    #expect(!ApplicationIdentity.trusted(ApplicationIdentity.systemTerminal, bundleID: "com.tencent.qq"))
}

@Test func finderServiceAcceptsEachTimelyRequestOnlyOnce() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let folder = try #require(FinderSelection(source: .container, urls: [f.root]))
    let worker = FinderWorker()
    let request = FinderRequest(command: .create(folder, .md))
    let data = try PropertyListEncoder().encode(request)
    func perform(_ data: Data) async throws -> FinderReply {
        let result = await worker.process(data)
        return try PropertyListDecoder().decode(FinderReply.self, from: #require(result))
    }
    let created = try await perform(data)
    #expect(created == .created(f.root.appendingPathComponent(FinderFileType.md.name(1))))
    #expect(try await perform(data) == .failure(.changed))
    for offset in [-30.0, 60.0] {
        var late = FinderRequest(command: request.command)
        late.time += offset
        #expect(await worker.run(late) == .failure(.changed))
    }
    #expect(await worker.process(Data([0, 1, 2])) == nil)
    #expect(await worker.process(Data(repeating: 0, count: 65_537)) == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.root.path) == [FinderFileType.md.name(1)])
}

@Test func finderServiceRejectsInvalidAppsAndStaleTargets() async throws {
    let f = try Fixture()
    defer { f.remove() }
    let file = try f.file("run.sh")
    let folder = try f.folder("project").url
    let single = try #require(FinderSelection(source: .items, urls: [file]))
    let multiple = try #require(FinderSelection(source: .items, urls: [folder, file]))
    let app = try #require(FinderNode(try f.folder("Fake.app").url, classify: false))
    let worker = FinderWorker()
    for (id, role) in [("com.tencent.xinWeChat", FinderApplication.Role.editor),
                       ("com.apple.Terminal", .editor), ("dev.zed.Zed", .editor)] {
        let forged = FinderApplication(bundleID: id, role: role, name: "Fake", app: app)
        #expect(await worker.run(.init(command: .open(single, forged))) == .failure(.application))
        #expect(await worker.run(.init(command: .open(multiple, forged))) == .failure(.changed))
    }
    #expect(await worker.run(.init(command: .create(multiple, .md))) == .failure(.changed))
    let terminal = FinderApplication(bundleID: ApplicationIdentity.terminal, role: .terminal, name: "Terminal", app: app)
    try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("moved.sh"))
    try f.file("run.sh", text: "replacement")
    #expect(await worker.run(.init(command: .open(single, terminal))) == .failure(.changed))
    #expect(await worker.run(.init(command: .create(single, .txt))) == .failure(.changed))
    #expect(FinderLink.requirement(at: app.url, identifier: ApplicationIdentity.terminal) == nil)
    #expect(FinderLink.callerRequirement(for: .main) == nil)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent(FinderFileType.txt.name(1)).path))
}
