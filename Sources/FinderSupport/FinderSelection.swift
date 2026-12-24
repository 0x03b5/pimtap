import Darwin
import Foundation

/// Use metadata only. In particular, do not follow an item link, open a cloud
/// placeholder, or turn the selection into the result of a later Finder query.
struct FinderNode: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case directory, file, package, link, other }
    let url: URL
    let kind: Kind
    let identity: Identity
    let placeholder: Bool

    struct Identity: Codable, Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let created: Int
        let nanos: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            created = info.st_birthtimespec.tv_sec
            nanos = info.st_birthtimespec.tv_nsec
        }
    }

    init?(_ url: URL, classify: Bool = true) {
        let path = url.path
        guard url.isFileURL, (url.host ?? "").isEmpty, url.query == nil, url.fragment == nil,
              path.hasPrefix("/"), !path.hasPrefix("//"), !path.utf8.contains(0),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_ino != 0 else { return nil }
        identity = Identity(info)
        placeholder = (info.st_flags & UInt32(SF_DATALESS)) != 0
        // A fresh URL also avoids cached resource values after a rename.
        self.url = URL(fileURLWithPath: path, isDirectory: info.st_mode & S_IFMT == S_IFDIR)
        switch info.st_mode & S_IFMT {
        case S_IFREG: kind = .file
        case S_IFLNK: kind = .link
        case S_IFDIR:
            if classify && !placeholder {
                let package = try? self.url.resourceValues(forKeys: [.isPackageKey]).isPackage
                kind = package == false ? .directory : .package
            } else { kind = .directory }
        default: kind = .other
        }
    }

    var isOrdinaryDirectory: Bool {
        guard kind == .directory, !placeholder else { return false }
        // A folder inside a package, or reached through a link, is not a
        // suitable working directory even when its last component is ordinary.
        var parent = url
        while parent.path != "/" {
            parent.deleteLastPathComponent()
            if parent.path == "/" { break }
            guard let item = FinderNode(parent), item.kind == .directory, !item.placeholder else { return false }
        }
        return true
    }
}

struct FinderSelection: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case items, container }
    let source: Source
    let items: [FinderNode]
    let directory: FinderNode?

    init?(source: Source, urls: [URL]) {
        guard !urls.isEmpty, source != .container || urls.count == 1 else { return nil }
        var nodes = [FinderNode]()
        for url in urls {
            guard let item = FinderNode(url, classify: urls.count == 1) else { return nil }
            nodes.append(item)
        }
        self.source = source
        items = nodes
        guard nodes.count == 1, let item = nodes.first else {
            directory = nil
            return
        }
        let candidate = item.kind == .file ? FinderNode(item.url.deletingLastPathComponent()) : item
        directory = candidate?.isOrdinaryDirectory == true ? candidate : nil
        if source == .container && (item.kind != .directory || directory == nil) { return nil }
    }

    var singleFile: Bool { items.count == 1 && items[0].kind == .file }
    var paths: String? {
        source == .items ? items.map { $0.url.path }.joined(separator: "\n") : nil
    }
    var canCreate: Bool {
        guard let directory else { return false }
        // access(W_OK) would incorrectly hide the Powerbox authorization path.
        return (try? directory.url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) != true
    }
    var unchanged: Bool { self == FinderSelection(source: source, urls: items.map(\.url)) }
}
