import Foundation
import SQLite3

/// Zed stores local and remote workspaces together. Read the selected channel's
/// current database only. Never consult backups, other profiles or project files.
enum ZedHistory {
    static let channels = ["dev.zed.zed": "stable", "dev.zed.zed-preview": "preview", "dev.zed.zed-nightly": "nightly"]

    static func editor(_ app: DiskObject) -> ProjectEditor? {
        guard let id = app.bundleID?.lowercased(), let channel = channels[id] else { return nil }
        let version = AppCatalog.info(at: app.url)?["CFBundleShortVersionString"] as? String ?? ""
        return ProjectEditor(provider: .zed, app: app, selector: channel, name: app.title, version: version)
    }

    static func records(for editor: ProjectEditor, home: URL) -> [ProjectRecord]? {
        guard let id = editor.app.bundleID?.lowercased(), let channel = channels[id], channel == editor.selector else { return nil }
        let database = home.appendingPathComponent("Library/Application Support/Zed/db/0-\(channel)/db.sqlite", isDirectory: false)
        return HistoryDatabase.read(database, body: readWorkspaces)
    }

    private static func readWorkspaces(_ db: OpaquePointer) -> [ProjectRecord]? {
        // Only use known columns of a regular table. Older versions called
        // remote_connection_id ssh_connection_id. Unknown layouts fail closed.
        let schema = """
            SELECT name FROM pragma_table_info('workspaces') WHERE EXISTS (
                SELECT 1 FROM pragma_table_list WHERE schema='main' AND name='workspaces' AND type='table'
            )
            """
        var columns: OpaquePointer?
        guard sqlite3_prepare_v2(db, schema, -1, &columns, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(columns) }
        var names = Set<String>()
        while true {
            let step = sqlite3_step(columns)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, let name = sqlite3_column_text(columns, 0) else { return nil }
            names.insert(String(cString: name))
        }
        let remote = ["remote_connection_id", "ssh_connection_id"].filter { names.contains($0) }
        guard !remote.isEmpty, names.isSuperset(of: ["paths", "timestamp", "workspace_id"]) else { return nil }
        let local = remote.map { $0 + " IS NULL" }.joined(separator: " AND ")
        let style = names.contains("path_style") ? "AND (path_style IS NULL OR path_style = 'unix')" : ""
        // A newline denotes a multi-root workspace. Never silently open only its
        // first directory. Commas and spaces are valid parts of a single path.
        let sql = """
            SELECT paths, strftime('%s', timestamp) FROM main.workspaces
            WHERE \(local) \(style) AND typeof(paths) = 'text' AND substr(paths,1,1) = '/'
                AND length(CAST(paths AS BLOB)) < 4096 AND instr(paths, char(10)) = 0
            ORDER BY timestamp DESC, workspace_id DESC LIMIT 500
            """
        var rows: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &rows, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(rows) }
        var records = [ProjectRecord]()
        while !Task.isCancelled {
            let step = sqlite3_step(rows)
            if step == SQLITE_DONE { return records }
            guard step == SQLITE_ROW, let bytes = sqlite3_column_text(rows, 0) else { return nil }
            let count = Int(sqlite3_column_bytes(rows, 0))
            guard let path = String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8),
                  !path.utf8.contains(0) else { continue }
            let seconds = sqlite3_column_int64(rows, 1)
            let time = seconds > 0 && Double(seconds) <= Date().timeIntervalSince1970 + 86400 ? Date(timeIntervalSince1970: Double(seconds)) : nil
            records.append(ProjectRecord(path: path, lastUsed: time))
        }
        return nil
    }
}
