import Foundation

/// Un prompt de la bibliothèque : l'idée brute et, si elle est passée par Brief, sa version optimisée.
struct PromptRecord: Identifiable, Hashable, Sendable {
    enum Source: String, Sendable { case brief, imported = "import" }

    let id: Int64
    var createdAt: Date
    var raw: String
    var optimized: String
    var criteria: String
    var questions: String
    var project: String
    var source: Source
    var favorite: Bool
    var tags: [String]
    var model: String

    /// Ce qui se copie : la version optimisée si elle existe, sinon l'idée telle qu'elle a été tapée.
    var text: String { optimized.isEmpty ? raw : optimized }
}

enum LibraryFilter: CaseIterable, Sendable {
    case all, favorites, brief, imported

    var label: String {
        switch self {
        case .all: String(localized: "Tout")
        case .favorites: String(localized: "Favoris")
        case .brief: "Brief"
        case .imported: String(localized: "Importés")
        }
    }

    fileprivate var sql: String {
        switch self {
        case .all: "1"
        case .favorites: "p.favorite = 1"
        case .brief: "p.source = 'brief'"
        case .imported: "p.source = 'import'"
        }
    }
}

enum BriefShared {
    static let appGroup = AppIdentity.appGroup("BriefAppGroup")
    static let urlScheme = "brief"

    /// `brief.sqlite` dans le conteneur App Group, ou dans `$BRIEF_DATA_DIR` s'il est défini.
    static func databaseURL() throws -> URL {
        let override = AppIdentity.overrideDirectory("BRIEF_DATA_DIR")
        guard let dir = override ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            throw StoreError.appGroupUnavailable(appGroup)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "brief.sqlite")
    }

    static func copyURL(id: Int64) -> URL { URL(string: "\(urlScheme)://copy?id=\(id)")! }
    static let openURL = URL(string: "\(urlScheme)://open")!
}

/// Bibliothèque SQLite + FTS5. Une instance par domaine d'isolation (app : MainActor ; widget : le provider).
final class PromptStore {
    private let db: SQLiteConnection

    init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try migrate()
    }

    convenience init(url: URL) throws { try self.init(path: url.path) }

    // MARK: Schéma

    private func migrate() throws {
        try exec("PRAGMA journal_mode=WAL")
        try exec("""
            CREATE TABLE IF NOT EXISTS prompts(
              id INTEGER PRIMARY KEY,
              created_at REAL NOT NULL,
              raw TEXT NOT NULL,
              optimized TEXT NOT NULL DEFAULT '',
              criteria TEXT NOT NULL DEFAULT '',
              questions TEXT NOT NULL DEFAULT '',
              project TEXT NOT NULL DEFAULT '',
              source TEXT NOT NULL,
              favorite INTEGER NOT NULL DEFAULT 0,
              tags TEXT NOT NULL DEFAULT '',
              model TEXT NOT NULL DEFAULT '',
              ext_id TEXT UNIQUE
            );
            CREATE INDEX IF NOT EXISTS prompts_created ON prompts(created_at DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS prompts_fts USING fts5(
              raw, optimized, tags, project,
              content='prompts', content_rowid='id', tokenize='unicode61 remove_diacritics 2'
            );
            CREATE TRIGGER IF NOT EXISTS prompts_ai AFTER INSERT ON prompts BEGIN
              INSERT INTO prompts_fts(rowid, raw, optimized, tags, project)
              VALUES (new.id, new.raw, new.optimized, new.tags, new.project);
            END;
            CREATE TRIGGER IF NOT EXISTS prompts_ad AFTER DELETE ON prompts BEGIN
              INSERT INTO prompts_fts(prompts_fts, rowid, raw, optimized, tags, project)
              VALUES ('delete', old.id, old.raw, old.optimized, old.tags, old.project);
            END;
            CREATE TRIGGER IF NOT EXISTS prompts_au AFTER UPDATE ON prompts BEGIN
              INSERT INTO prompts_fts(prompts_fts, rowid, raw, optimized, tags, project)
              VALUES ('delete', old.id, old.raw, old.optimized, old.tags, old.project);
              INSERT INTO prompts_fts(rowid, raw, optimized, tags, project)
              VALUES (new.id, new.raw, new.optimized, new.tags, new.project);
            END;
            """)
    }

    // MARK: Écriture

    @discardableResult
    func insert(raw: String, project: String = "", tags: [String] = [], model: String = "", date: Date = .now) throws -> Int64 {
        try run(
            "INSERT INTO prompts(created_at, raw, project, source, tags, model) VALUES (?, ?, ?, 'brief', ?, ?)",
            [.double(date.timeIntervalSince1970), .text(raw), .text(project), .text(tags.joined(separator: " ")), .text(model)]
        )
        return db.lastInsertID
    }

    func saveResult(id: Int64, optimized: String, criteria: String, questions: String, model: String) throws {
        try run(
            "UPDATE prompts SET optimized = ?, criteria = ?, questions = ?, model = ? WHERE id = ?",
            [.text(optimized), .text(criteria), .text(questions), .text(model), .int(id)]
        )
    }

    func setFavorite(id: Int64, _ favorite: Bool) throws {
        try run("UPDATE prompts SET favorite = ? WHERE id = ?", [.int(favorite ? 1 : 0), .int(id)])
    }

    func delete(id: Int64) throws {
        try run("DELETE FROM prompts WHERE id = ?", [.int(id)])
    }

    /// Insère les prompts absents (par `extID`) et renvoie le nombre réellement ajouté.
    func importPrompts(_ prompts: [ImportedPrompt]) throws -> Int {
        try db.transaction {
            var added = 0
            for p in prompts {
                try run(
                    "INSERT OR IGNORE INTO prompts(created_at, raw, project, source, tags, ext_id) VALUES (?, ?, ?, 'import', ?, ?)",
                    [.double(p.date.timeIntervalSince1970), .text(p.text), .text(p.project),
                     .text(Tags.extract(from: p.text).joined(separator: " ")), .text(p.extID)]
                )
                added += db.changes
            }
            return added
        }
    }

    // MARK: Lecture

    func record(id: Int64) throws -> PromptRecord? {
        try query("SELECT \(Self.columns) FROM prompts p WHERE p.id = ?", [.int(id)]).first
    }

    func list(filter: LibraryFilter = .all, limit: Int = 200) throws -> [PromptRecord] {
        try query(
            "SELECT \(Self.columns) FROM prompts p WHERE \(filter.sql) ORDER BY p.created_at DESC LIMIT ?",
            [.int(Int64(limit))]
        )
    }

    /// Recherche plein texte (préfixe sur chaque mot, accents ignorés). Requête vide → `list`.
    func search(_ text: String, filter: LibraryFilter = .all, limit: Int = 200) throws -> [PromptRecord] {
        guard let match = Self.ftsQuery(text) else { return try list(filter: filter, limit: limit) }
        return try query(
            """
            SELECT \(Self.columns) FROM prompts_fts f JOIN prompts p ON p.id = f.rowid
            WHERE prompts_fts MATCH ? AND \(filter.sql) ORDER BY bm25(prompts_fts), p.created_at DESC LIMIT ?
            """,
            [.text(match), .int(Int64(limit))]
        )
    }

    func count(filter: LibraryFilter = .all) throws -> Int {
        var n = 0
        try db.each("SELECT COUNT(*) FROM prompts p WHERE \(filter.sql)") { n = Int($0.int(0)) }
        return n
    }

    static func ftsQuery(_ text: String) -> String? {
        let words = text
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_")).inverted)
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        return words.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    // MARK: Lecture bas niveau

    private static let columns =
        "p.id, p.created_at, p.raw, p.optimized, p.criteria, p.questions, p.project, p.source, p.favorite, p.tags, p.model"

    private typealias Value = SQLiteConnection.Value

    private func exec(_ sql: String) throws { try db.exec(sql) }
    private func run(_ sql: String, _ values: [Value]) throws { try db.run(sql, values) }

    private func query(_ sql: String, _ values: [Value]) throws -> [PromptRecord] {
        var out: [PromptRecord] = []
        try db.each(sql, values) { r in
            let str = r.text
            guard let source = PromptRecord.Source(rawValue: str(7)) else {
                throw StoreError.sqlite(String(localized: "source inconnue : \(str(7))"))
            }
            out.append(PromptRecord(
                id: r.int(0),
                createdAt: Date(timeIntervalSince1970: r.double(1)),
                raw: str(2), optimized: str(3), criteria: str(4), questions: str(5), project: str(6),
                source: source,
                favorite: r.int(8) == 1,
                tags: str(9).split(separator: " ").map(String.init),
                model: str(10)
            ))
        }
        return out
    }
}

enum Tags {
    /// `#mot` dans le texte → tag `mot` (minuscules, sans doublon, ordre conservé).
    static func extract(from text: String) -> [String] {
        var seen: [String] = []
        for match in text.matches(of: /(?:^|\s)#([\p{L}\p{N}_-]{2,32})/) {
            let tag = String(match.1).lowercased()
            if !seen.contains(tag) { seen.append(tag) }
        }
        return seen
    }
}
