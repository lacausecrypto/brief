import Foundation
import SQLite3

enum StoreError: LocalizedError {
    case appGroupUnavailable(String)
    case sqlite(String)

    var errorDescription: String? {
        switch self {
        case .appGroupUnavailable(let g): String(localized: "Conteneur App Group indisponible : \(g)")
        case .sqlite(let m): "SQLite : \(m)"
        }
    }
}

/// Connexion SQLite mince, partagée par la bibliothèque de prompts et la base d'usage.
final class SQLiteConnection {
    enum Value { case int(Int64), double(Double), text(String), null }

    private var db: OpaquePointer?

    init(path: String, readOnly: Bool = false) throws {
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? String(localized: "ouverture impossible")
            sqlite3_close(db)
            throw StoreError.sqlite(msg)
        }
        sqlite3_busy_timeout(db, 5000)
    }

    deinit { sqlite3_close(db) }

    var changes: Int { Int(sqlite3_changes(db)) }
    var lastInsertID: Int64 { sqlite3_last_insert_rowid(db) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw error() }
    }

    func each(_ sql: String, _ values: [Value] = [], _ row: (Row) throws -> Void) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try row(Row(stmt: stmt))
            case SQLITE_DONE: return
            default: throw error()
            }
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let out = try body()
            try exec("COMMIT")
            return out
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// Requête préparée réutilisable : le scan d'usage en exécute des dizaines de milliers.
    final class Statement {
        fileprivate let stmt: OpaquePointer
        private let conn: SQLiteConnection
        fileprivate init(_ stmt: OpaquePointer, _ conn: SQLiteConnection) { self.stmt = stmt; self.conn = conn }
        deinit { sqlite3_finalize(stmt) }

        func run(_ values: [Value]) throws {
            sqlite3_reset(stmt)
            conn.bind(stmt, values)
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw conn.error() }
        }
    }

    func statement(_ sql: String) throws -> Statement {
        Statement(try prepare(sql, []), self)
    }

    struct Row {
        fileprivate let stmt: OpaquePointer
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }
    }

    fileprivate func error() -> StoreError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
        bind(stmt, values)
        return stmt
    }

    fileprivate func bind(_ stmt: OpaquePointer, _ values: [Value]) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in values.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case .int(let x): sqlite3_bind_int64(stmt, idx, x)
            case .double(let x): sqlite3_bind_double(stmt, idx, x)
            case .text(let x): sqlite3_bind_text(stmt, idx, x, -1, transient)
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
    }
}
