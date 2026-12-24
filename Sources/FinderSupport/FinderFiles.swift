import Darwin
import Foundation
import PimTapLocalization

enum FinderFileType: String, CaseIterable, Codable, Sendable {
    case txt, md, docx, xlsx, pptx, sh

    var title: String {
        switch self {
        case .txt: L.text("finder.text")
        case .md: L.text("finder.markdown")
        case .docx: L.text("finder.word")
        case .xlsx: L.text("finder.excel")
        case .pptx: L.text("finder.powerPoint")
        case .sh: L.text("finder.shell")
        }
    }

    func name(_ number: Int) -> String {
        let base = number == 1 ? L.text("finder.untitled") : L.text("finder.numbered", number)
        return base + "." + rawValue
    }

    func contents() throws -> Data {
        switch self {
        case .txt, .md: return Data()
        case .sh: return Data("#!/bin/sh\n".utf8)
        case .docx, .xlsx, .pptx:
            let bundle = ["appex", "xpc"].contains(Bundle.main.bundleURL.pathExtension) ? Bundle.main : Bundle.module
            guard let template = bundle.url(forResource: "Blank", withExtension: rawValue, subdirectory: "Templates"),
                  let data = try? Data(contentsOf: template), data.starts(with: [0x50, 0x4b, 3, 4]) else {
                throw FinderFailure.template
            }
            return data
        }
    }
}

enum FinderFailure: String, Error, Codable, Equatable {
    case changed, permission, readOnly, occupied, diskFull, write, template, clipboard, application, opening, service
    init(_ code: Int32) {
        switch code {
        case EACCES, EPERM: self = .permission
        case EROFS: self = .readOnly
        case EEXIST, EISDIR: self = .occupied
        case ENOSPC, EDQUOT: self = .diskFull
        case ENOENT, ESTALE, ELOOP, ENOTDIR: self = .changed
        default: self = .write
        }
    }
    var message: String {
        switch self {
        case .changed: L.text("finder.changed")
        case .permission: L.text("finder.permission")
        case .readOnly: L.text("finder.readOnly")
        case .occupied: L.text("finder.occupied")
        case .diskFull: L.text("finder.diskFull")
        case .write: L.text("finder.writeFailed")
        case .template: L.text("finder.missingTemplate")
        case .clipboard: L.text("finder.copyFailed")
        case .application: L.text("finder.appChanged")
        case .opening: L.text("finder.openFailed")
        case .service: L.text("finder.serviceFailed")
        }
    }
}

struct FinderFiles: Sendable {
    let selection: FinderSelection
    let type: FinderFileType

    /// A sandboxed extension can inspect metadata even where it cannot create a
    /// file. The suggested name does not reserve it. O_EXCL is authoritative.
    func suggestedName() throws -> String {
        guard let directory = selection.directory, selection.unchanged else { throw FinderFailure.changed }
        for index in 1...10_000 {
            let name = type.name(index)
            var info = stat()
            if lstat(directory.url.appendingPathComponent(name).path, &info) != 0 {
                // The sandbox can deny even a metadata query. Let the system
                // panel authorize this one name and check again when opening.
                if errno == ENOENT || errno == EACCES || errno == EPERM { return name }
                throw FinderFailure(errno)
            }
        }
        throw FinderFailure.occupied
    }

    /// Pin the original directory. Publish a fully written sibling exclusively,
    /// retrying *only* name collisions, never overwriting a file or symlink.
    func create() throws -> URL {
        guard let directory = selection.directory, selection.unchanged else { throw FinderFailure.changed }
        let bytes = try type.contents()
        let folder = open(directory.url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard folder >= 0 else { throw FinderFailure(errno) }
        defer { close(folder) }
        guard identity(of: folder) == directory.identity else { throw FinderFailure.changed }
        let temporary = ".pimtap-\(UUID().uuidString).tmp"
        let output = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw FinderFailure(errno) }
        let created = try write(bytes, to: output, in: folder, name: temporary)
        var published = false
        defer { if !published { discard(temporary, in: folder, matching: created) } }
        for index in 1...10_000 {
            let name = type.name(index)
            var info = stat()
            if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { continue }
            guard selection.unchanged else { throw FinderFailure.changed }
            if renameatx_np(folder, temporary, folder, name, UInt32(RENAME_EXCL)) == 0 {
                published = true
                return directory.url.appendingPathComponent(name, isDirectory: false)
            }
            if errno != EEXIST && errno != EISDIR { throw FinderFailure(errno) }
        }
        throw FinderFailure.occupied
    }

    /// NSSavePanel grants the exact chosen file, not permission to create a
    /// staging sibling. Keep the same parent, type and no-overwrite guarantee.
    func save(to url: URL) throws -> URL {
        guard let directory = selection.directory, url.isFileURL, (url.host ?? "").isEmpty,
              url.query == nil, url.fragment == nil, !url.hasDirectoryPath,
              url.deletingLastPathComponent().path == directory.url.path,
              url.pathExtension.lowercased() == type.rawValue, !url.path.utf8.contains(0),
              selection.unchanged else { throw FinderFailure.changed }
        let bytes = try type.contents()
        let output = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw FinderFailure(errno) }
        let created = try write(bytes, to: output, in: AT_FDCWD, name: url.path)
        guard selection.unchanged else {
            discard(url.path, in: AT_FDCWD, matching: created)
            throw FinderFailure.changed
        }
        return url
    }

    private func identity(of fd: Int32) -> FinderNode.Identity? {
        var info = stat()
        return fstat(fd, &info) == 0 ? FinderNode.Identity(info) : nil
    }

    private func discard(_ name: String, in folder: Int32, matching created: FinderNode.Identity) {
        var info = stat()
        if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, FinderNode.Identity(info) == created {
            unlinkat(folder, name, 0)
        }
    }

    private func write(_ data: Data, to fd: Int32, in folder: Int32, name: String) throws -> FinderNode.Identity {
        guard let created = identity(of: fd) else { close(fd); throw FinderFailure.write }
        var error: FinderFailure?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count, let base = buffer.baseAddress {
                let count = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { error = count < 0 ? FinderFailure(errno) : .write; return }
                offset += count
            }
        }
        if close(fd) != 0 && error == nil { error = FinderFailure(errno) }
        if let error { discard(name, in: folder, matching: created); throw error }
        return created
    }
}
