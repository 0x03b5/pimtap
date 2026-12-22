import Foundation
import SQLite3

/// VS Code and Cursor expose a shared recent list in each product's global store.
/// Read exactly this key, never workspace storage, profiles, UI state or backups.
enum CodeHistory {
    static let directories = [
        "com.microsoft.vscode": "Code",
        "com.microsoft.vscodeinsiders": "Code - Insiders",
        "com.todesktop.230313mzl4w4u92": "Cursor",
    ]

    static func editor(_ app: DiskObject) -> ProjectEditor? {
        guard let id = app.bundleID?.lowercased(), let directory = directories[id] else { return nil }
        let version = AppCatalog.info(at: app.url)?["CFBundleShortVersionString"] as? String ?? ""
        return ProjectEditor(provider: .code, app: app, selector: directory, name: app.title, version: version)
    }

    static func records(for editor: ProjectEditor, home: URL) -> [ProjectRecord]? {
        guard let id = editor.app.bundleID?.lowercased(), let directory = directories[id],
              editor.selector == directory else { return nil }
        let database = home.appendingPathComponent("Library/Application Support/\(directory)/User/globalStorage/state.vscdb", isDirectory: false)
        return HistoryDatabase.read(database) { db in
            let sql = """
                SELECT value FROM main.ItemTable
                WHERE key COLLATE BINARY = 'history.recentlyOpenedPathsList'
                LIMIT 2
                """
            var schema: OpaquePointer?
            defer { sqlite3_finalize(schema) }
            let check = "SELECT 1 FROM pragma_table_list WHERE schema='main' AND name='ItemTable' AND type='table'"
            guard sqlite3_prepare_v2(db, check, -1, &schema, nil) == SQLITE_OK,
                  sqlite3_step(schema) == SQLITE_ROW else { return nil }
            var query: OpaquePointer?
            defer { sqlite3_finalize(query) }
            guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { return [] }
            guard step == SQLITE_ROW, [SQLITE_BLOB, SQLITE_TEXT].contains(sqlite3_column_type(query, 0)),
                  let bytes = sqlite3_column_blob(query, 0) else { return nil }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
            guard sqlite3_step(query) == SQLITE_DONE else { return nil }
            return parse(data)
        }
    }

    static func parse(_ data: Data) -> [ProjectRecord]? {
        guard data.count <= 2 * 1024 * 1024, !Task.isCancelled,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["entries"] as? [Any] else { return nil }
        // The editor stores recency by position. Do not invent dates or display
        // remote labels, and never open the first root of a multi-root workspace.
        var records = [ProjectRecord]()
        for case let entry as [String: Any] in entries.prefix(500) {
            if Task.isCancelled { return nil }
            guard entry["workspace"] == nil, entry["fileUri"] == nil, entry["remoteAuthority"] == nil,
                  let uri = entry["folderUri"] as? String, uri.hasPrefix("file:///"), !uri.hasPrefix("file:////"),
                  uri.utf8.count < 12_288, !uri.lowercased().contains("%2f"),
                  let url = URL(string: uri, encodingInvalidCharacters: false), url.isFileURL,
                  url.query == nil, url.fragment == nil, url.host?.isEmpty != false,
                  let path = url.path(percentEncoded: true).removingPercentEncoding,
                  path.hasPrefix("/"), !path.hasPrefix("//") else { continue }
            records.append(ProjectRecord(path: path))
        }
        return records
    }
}
