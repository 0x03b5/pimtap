import Foundation
import SQLite3

/// A single bounded read transaction against a local database. The callback
/// returns the decoded value only. No handle, statement or journal escapes this scope.
enum HistoryDatabase {
    static func read<T>(_ url: URL, allowRollbackJournal: Bool = false, body: (OpaquePointer) -> T?) -> T? {
        guard !Task.isCancelled, url.localPath == url.resolvingSymlinksInPath().localPath,
              let file = DiskObject.read(url), file.kind == .file, file.size > 0, !file.isPlaceholder else { return nil }
        // A closed database must stay closed: avoid creating -shm/-wal files. For
        // an active writer let SQLite take a read transaction including its WAL.
        guard let active = activeJournal(url, allowRollback: allowRollbackJournal) else { return nil }
        // macOS maps /var and /tmp to /private. Use the canonical spelling
        // already checked above so SQLite can still enforce NOFOLLOW.
        let uri = URL(fileURLWithPath: url.localPath, isDirectory: false).absoluteString + (active ? "?mode=ro" : "?mode=ro&immutable=1")
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_PRIVATECACHE
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(uri, &connection, flags, nil)
        defer { sqlite3_close(connection) }
        guard status == SQLITE_OK, let db = connection, sqlite3_db_readonly(db, "main") == 1 else { return nil }
        sqlite3_busy_timeout(db, 60)
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 2 * 1024 * 1024)
        sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
        sqlite3_progress_handler(db, 1000, { _ in Task.isCancelled ? 1 : 0 }, nil)
        let setup = "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA temp_store=MEMORY; BEGIN"
        guard sqlite3_exec(db, setup, nil, nil, nil) == SQLITE_OK, let rows = body(db),
              let current = file.refreshed(), activeJournal(url, allowRollback: allowRollbackJournal) == active,
              active || current == file else { return nil }
        return rows
    }

    // Nil means a journal is being recovered, a sidecar is missing, or one of
    // the files is not locally available. A later refresh can try again.
    private static func activeJournal(_ url: URL, allowRollback: Bool) -> Bool? {
        var present = 0
        var rollback = false
        for suffix in ["-journal", "-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: url.path + suffix, isDirectory: false)
            var info = stat()
            if lstat(sidecar.path, &info) != 0 {
                guard errno == ENOENT else { return nil }
                continue
            }
            guard let disk = DiskObject.read(sidecar), disk.kind == .file, !disk.isPlaceholder else { return nil }
            // Chromium may keep a persistent rollback journal. Let SQLite take
            // a read lock and refuse hot journals that would require recovery.
            if suffix == "-journal" {
                guard allowRollback else { return nil }
                rollback = true
                continue
            }
            present += 1
        }
        if rollback { return present == 0 ? true : nil }
        return present == 0 ? false : present == 2 ? true : nil
    }
}
