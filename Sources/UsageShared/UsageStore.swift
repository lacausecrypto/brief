import Foundation

/// Identité de l'app Usage Claude, partagée avec son widget.
enum UsageShared {
    static let appGroup = AppIdentity.appGroup("UsageAppGroup")
    static let urlScheme = "usageclaude"
    static let openURL = URL(string: "\(urlScheme)://open")!

    /// Conteneur App Group, ou `$USAGE_DATA_DIR` s'il est défini (données de démo).
    static func containerURL() throws -> URL {
        let override = AppIdentity.overrideDirectory("USAGE_DATA_DIR")
        guard let dir = override ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            throw StoreError.appGroupUnavailable(appGroup)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: Modèle du rapport

/// `rawValue` stocké dans les réglages partagés (`usage.period`) : ne jamais le changer, afficher `label`.
enum UsagePeriod: String, CaseIterable, Sendable {
    case day = "24 h", week = "7 j", month = "30 j", quarter = "90 j", half = "180 j"

    var label: String {
        switch self {
        case .day: String(localized: "24 h")
        case .week: String(localized: "7 j")
        case .month: String(localized: "30 j")
        case .quarter: String(localized: "90 j")
        case .half: String(localized: "180 j")
        }
    }

    var days: Int {
        switch self {
        case .day: 1
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .half: 180
        }
    }

    /// Pas des séries : 24 tranches d'1 h, 28 de 6 h, puis 30 tranches de 1, 3 ou 6 jours.
    var bucketHours: Int {
        switch self {
        case .day: 1
        case .week: 6
        case .month: 24
        case .quarter: 72
        case .half: 144
        }
    }

    /// Tranches en jours calendaires (coupées à minuit local, changement d'heure compris).
    var bucketDays: Int? { bucketHours % 24 == 0 ? bucketHours / 24 : nil }

    var bucketCount: Int { days * 24 / bucketHours }
}

/// `rawValue` stocké dans les réglages partagés (`usage.scope`) : ne jamais le changer, afficher `label`.
enum UsageScope: String, CaseIterable, Sendable {
    case all = "Tout", human = "Humain"

    var label: String {
        switch self {
        case .all: String(localized: "Tout")
        case .human: String(localized: "Humain")
        }
    }
}

/// Types de tokens, dans l'ordre où ils se lisent : ce qui est relu, écrit, envoyé, produit.
/// `rawValue` : clé interne des séries et du diagramme de flux ; `label` : texte affiché.
enum TokenKind: String, CaseIterable, Sendable {
    case cacheRead = "Cache lu", cacheWrite = "Cache écrit", input = "Entrée", output = "Sortie"

    var label: String {
        switch self {
        case .cacheRead: String(localized: "Cache lu")
        case .cacheWrite: String(localized: "Cache écrit")
        case .input: String(localized: "Entrée")
        case .output: String(localized: "Sortie")
        }
    }
}

/// Filtre croisé de la fenêtre Analyse : un projet, une famille de modèle, un jour (cumulables).
struct UsageFilter: Equatable, Sendable {
    var project: String?
    var model: String?
    var day: Date?

    var isEmpty: Bool { project == nil && model == nil && day == nil }
}

struct UsageBucket: Identifiable, Sendable {
    var id: Date { start }
    let start: Date
    let end: Date
    var costByModel: [String: Double] = [:]
    var costByKind: [TokenKind: Double] = [:]
    var tokensByKind: [TokenKind: Double] = [:]
    var calls = 0
    var mainCalls = 0
    var contextSum: Double = 0
    var contextMax: Double = 0
    /// Appels du thread principal au-delà du seuil de 220k.
    var contextOver = 0
    /// Dollars évités par le cache lu, et surcoût des écritures de cache, face au prix d'entrée.
    var cacheSaved: Double = 0
    var cachePremium: Double = 0
    /// Coût par appel des sessions actives dans la tranche.
    var costPerCallMedian: Double = 0
    var costPerCallP90: Double = 0
    var sessions = 0
    var topSession: String?
    var topSessionCost: Double = 0
    /// Coût de la tranche homologue de la période précédente.
    var previousCost: Double = 0

    var cost: Double { costByModel.values.reduce(0, +) }
    /// Contexte relu par appel du thread principal (ce que le harnais pilote) ; 0 sans appel.
    var avgContext: Double { mainCalls == 0 ? 0 : contextSum / Double(mainCalls) }
    var cacheNet: Double { cacheSaved - cachePremium }
    /// Part des tokens d'entrée servis par le cache.
    var cacheShare: Double {
        let side = (tokensByKind[.cacheRead] ?? 0) + (tokensByKind[.cacheWrite] ?? 0) + (tokensByKind[.input] ?? 0)
        return side == 0 ? 0 : (tokensByKind[.cacheRead] ?? 0) / side
    }
}

struct ProjectCost: Identifiable, Sendable {
    var id: String { name }
    let name: String
    var cost: Double
    var costByModel: [String: Double]
    var mainCost: Double = 0
    var subCost: Double = 0
    var mainCalls = 0
    var subCalls = 0
    var sessions = 0
    /// Part du quota hebdomadaire consommée sur la période ; au-delà de 1, plus d'une semaine entière.
    var quota: Double = 0
}

/// Un flux projet → modèle → type de token, en dollars (diagramme de flux).
struct UsageFlow: Sendable {
    let project: String
    let model: String
    let kind: TokenKind
    let cost: Double
}

struct SessionCost: Identifiable, Sendable {
    let id: String
    let project: String
    let firstPrompt: String
    let started: Date
    let ended: Date
    let cost: Double
    let calls: Int
    let peakContext: Double
    let human: Bool
    /// Famille qui porte le plus de coût dans la session.
    let family: String
    let subCost: Double
    var quota: Double = 0

    var costPerCall: Double { calls == 0 ? 0 : cost / Double(calls) }
    var duration: TimeInterval { max(ended.timeIntervalSince(started), 0) }
}

/// Un jour du calendrier (26 semaines, indépendant de la période).
struct DayStat: Identifiable, Sendable {
    var id: Date { date }
    let date: Date
    var cost: Double = 0
    var calls = 0
    var topProject = ""
}

struct UsageQuota: Codable, Sendable, Equatable {
    struct Window: Codable, Sendable, Equatable {
        let usedPercentage: Double
        let resetsAt: Date?
    }

    let capturedAt: Date
    let fiveHour: Window?
    let sevenDay: Window?

    /// Une fenêtre prête à afficher : part consommée, part du temps écoulée, niveau d'alerte.
    struct Gauge: Identifiable, Equatable, Sendable {
        enum Span: Sendable {
            case fiveHour, sevenDay
            var duration: TimeInterval { self == .fiveHour ? 5 * 3600 : 7 * 86_400 }
        }
        enum Level: Sendable { case normal, warning, critical }

        let span: Span
        /// 0…1 (le pourcentage brut est plafonné à 100).
        let used: Double
        /// 0…1, depuis le début de la fenêtre ; `nil` sans heure de reset.
        let elapsed: Double?
        let resetsAt: Date?
        /// Âge du relevé, en secondes.
        var age: TimeInterval = 0
        var id: Span { span }
        /// Au-delà d'une heure, l'affichage donne l'âge du relevé à la place du reset.
        var isStale: Bool { age >= 3600 }

        var level: Level { used >= 0.9 ? .critical : used >= 0.75 ? .warning : .normal }
    }

    /// Reprend d'un autre relevé l'heure de reset qui manque, s'il porte sur la même fenêtre.
    func fillingResets(from other: UsageQuota) -> UsageQuota {
        func fill(_ w: Window?, _ o: Window?, _ span: Gauge.Span) -> Window? {
            guard let w, w.resetsAt == nil, let r = o?.resetsAt,
                  r > capturedAt, r.addingTimeInterval(-span.duration) <= capturedAt else { return w }
            return Window(usedPercentage: w.usedPercentage, resetsAt: r)
        }
        return UsageQuota(capturedAt: capturedAt, fiveHour: fill(fiveHour, other.fiveHour, .fiveHour),
                          sevenDay: fill(sevenDay, other.sevenDay, .sevenDay))
    }

    /// Fenêtres encore en cours : une fenêtre dont l'heure de reset est passée a été remise à zéro
    /// côté Claude, son pourcentage ne veut plus rien dire. Sans heure de reset, elle est finie au plus tard
    /// une durée de fenêtre après le relevé.
    func gauges(now: Date) -> [Gauge] {
        [(Gauge.Span.fiveHour, fiveHour), (.sevenDay, sevenDay)].compactMap { span, w in
            guard let w else { return nil }
            let age = now.timeIntervalSince(capturedAt)
            if w.resetsAt.map({ $0 <= now }) ?? (age >= span.duration) { return nil }
            let elapsed = w.resetsAt.map { min(max(1 - $0.timeIntervalSince(now) / span.duration, 0), 1) }
            return Gauge(span: span, used: min(max(w.usedPercentage, 0), 100) / 100, elapsed: elapsed, resetsAt: w.resetsAt, age: max(age, 0))
        }
    }
}

struct UsageReport: Sendable {
    let period: UsagePeriod
    let scope: UsageScope
    let now: Date
    let lastScan: Date?
    var filter = UsageFilter()
    /// Calendrier des jours et des heures du rapport (fuseau compris).
    var calendar: Calendar = .current

    var cost: Double = 0
    /// `nil` quand l'historique ne couvre pas toute la période précédente : pas de variation inventée.
    var previousCost: Double?
    var costByKind: [TokenKind: Double] = [:]
    var tokensByKind: [TokenKind: Double] = [:]
    var calls = 0
    var mainCalls = 0
    var contextSum: Double = 0
    var peakContext: Double = 0
    var contextOver = 0
    var cacheSaved: Double = 0
    var cachePremium: Double = 0
    /// Coût par jour au rythme récent (7 derniers jours, ou la période si elle est plus courte).
    var recentDailyRate: Double = 0
    /// Modèles par coût décroissant sur la période.
    var models: [String] = []
    var buckets: [UsageBucket] = []
    /// Coût par jour de semaine (lundi = 0) × heure locale, sur les 7 derniers jours, et le projet principal de chaque case.
    var heatmap: [[Double]] = Array(repeating: Array(repeating: 0, count: 24), count: 7)
    var heatmapTop: [[String]] = Array(repeating: Array(repeating: "", count: 24), count: 7)
    /// Coût de la période par heure locale (0–23) et par jour de semaine (lundi = 0).
    var hourProfile: [Double] = Array(repeating: 0, count: 24)
    var weekdayProfile: [Double] = Array(repeating: 0, count: 7)
    /// Coût par heure des 168 dernières heures (la dernière est l'heure en cours), indépendant de la période.
    var hourly: [Double] = Array(repeating: 0, count: 168)
    /// Coût par heure locale sur les 28 derniers jours : la forme d'une journée type, pour la prévision.
    var hourShape: [Double] = Array(repeating: 0, count: 24)
    /// Première heure connue de la base : avant elle, un zéro veut dire « pas d'historique », pas « rien dépensé ».
    var historyStart: Date?
    /// 26 semaines, du lundi au dimanche, pour le calendrier.
    var days: [DayStat] = []
    /// Les 5 premiers projets, puis « autres ».
    var projects: [ProjectCost] = []
    /// Tous les projets de la période, même minimes.
    var allProjects: [ProjectCost] = []
    var flows: [UsageFlow] = []
    var todayCost: Double = 0
    /// Moyenne quotidienne des 7 jours précédant aujourd'hui.
    var dailyAverage: Double = 0
    var lastDay: [Double] = []
    /// Toutes les sessions de la période, par coût décroissant.
    var allSessions: [SessionCost] = []
    var quota: UsageQuota?
    /// Usage en part du quota 7 j ; `nil` sans relevé.
    var weekly: QuotaUsage?
    /// Modèles rencontrés sans tarif connu : leurs tokens sont comptés, pas leur coût.
    var unpriced: [String] = []

    var sessions: [SessionCost] { Array(allSessions.prefix(8)) }
    var avgContext: Double { mainCalls == 0 ? 0 : contextSum / Double(mainCalls) }
    var totalTokens: Double { tokensByKind.values.reduce(0, +) }
    var cacheNet: Double { cacheSaved - cachePremium }
    /// Part des tokens d'entrée servis par le cache.
    var cacheShare: Double {
        let inputSide = (tokensByKind[.cacheRead] ?? 0) + (tokensByKind[.cacheWrite] ?? 0) + (tokensByKind[.input] ?? 0)
        return inputSide == 0 ? 0 : (tokensByKind[.cacheRead] ?? 0) / inputSide
    }
    var isEmpty: Bool { calls == 0 }
    var seriesStart: Date { buckets.first?.start ?? now }
    var seriesEnd: Date { buckets.last?.end ?? now }
    /// Libellé de la plage affichée : la période, ou le jour filtré.
    var rangeLabel: String { filter.day.map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) } ?? period.label }

    func bucket(at date: Date) -> UsageBucket? { buckets.last { $0.start <= date && date < $0.end } }
}

// MARK: Écriture (scanner)

/// Ligne agrégée : une heure × une session × thread (principal ou subagent) × un modèle.
struct UsageRow: Sendable, Equatable {
    var calls = 0
    var input: Int64 = 0
    var cacheWrite5m: Int64 = 0
    var cacheWrite1h: Int64 = 0
    var cacheRead: Int64 = 0
    var output: Int64 = 0
    var costInput: Double = 0
    var costCacheWrite: Double = 0
    var costCacheRead: Double = 0
    var costOutput: Double = 0
    var priced = true
    var contextSum: Int64 = 0
    var contextMax: Int64 = 0
    /// Appels dont le contexte dépasse `UsagePricing.contextWarning`.
    var contextOver = 0
}

struct UsageKey: Hashable, Sendable {
    let hour: Int64
    let sid: String
    let sub: Bool
    let model: String
}

struct SessionMeta: Sendable, Equatable {
    var dir: String
    var project: String?
    var entry: String?
    var firstPrompt: String?
    var started: Date?
}

/// Base d'usage (`usage.sqlite`, conteneur App Group) : écrite par l'app, lue par le widget.
final class UsageStore {
    private let db: SQLiteConnection
    /// Sous-chaînes de dossiers de projet exclues de toute analyse ; `daily` les garde pour la parité ccusage.
    var excludedProjects: [String] = []

    init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try migrate()
    }

    convenience init(url: URL) throws { try self.init(path: url.path) }

    static func defaultURL() throws -> URL {
        try UsageShared.containerURL().appending(path: "usage.sqlite")
    }

    /// Base de l'app et du widget, avec les exclusions réglées par l'utilisateur.
    static func openDefault() throws -> UsageStore {
        let store = try UsageStore(url: try defaultURL())
        store.excludedProjects = UsageSettings.excludedProjects
        return store
    }

    private func migrate() throws {
        try db.exec("PRAGMA journal_mode=WAL")
        try db.exec("""
            CREATE TABLE IF NOT EXISTS usage_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS usage_files(path TEXT PRIMARY KEY, offset INTEGER NOT NULL, size INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS usage_seen(h INTEGER PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS usage_sessions(
              sid TEXT PRIMARY KEY, dir TEXT NOT NULL, project TEXT, entry TEXT, first_prompt TEXT,
              started REAL, human INTEGER NOT NULL DEFAULT 1
            );
            CREATE TABLE IF NOT EXISTS usage_hourly(
              hour INTEGER NOT NULL, sid TEXT NOT NULL, sub INTEGER NOT NULL, model TEXT NOT NULL,
              calls INTEGER NOT NULL, input INTEGER NOT NULL, cw5 INTEGER NOT NULL, cw1h INTEGER NOT NULL,
              cr INTEGER NOT NULL, output INTEGER NOT NULL,
              cost_in REAL NOT NULL, cost_cw REAL NOT NULL, cost_cr REAL NOT NULL, cost_out REAL NOT NULL,
              priced INTEGER NOT NULL, ctx_sum INTEGER NOT NULL, ctx_max INTEGER NOT NULL,
              ctx_over INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY(hour, sid, sub, model)
            );
            CREATE TABLE IF NOT EXISTS usage_quota(captured INTEGER PRIMARY KEY, seven REAL NOT NULL);
            """)
        // Base antérieure à `ctx_over` : la colonne est ajoutée, le changement de règles (v3) force le re-scan qui la remplit.
        var columns = Set<String>()
        try db.each("PRAGMA table_info(usage_hourly)") { columns.insert($0.text(1)) }
        if !columns.contains("ctx_over") {
            try db.exec("ALTER TABLE usage_hourly ADD COLUMN ctx_over INTEGER NOT NULL DEFAULT 0")
        }
    }

    // MARK: Méta

    func meta(_ key: String) throws -> String? {
        var out: String?
        try db.each("SELECT value FROM usage_meta WHERE key = ?", [.text(key)]) { out = $0.text(0) }
        return out
    }

    func setMeta(_ key: String, _ value: String) throws {
        try db.run("INSERT INTO usage_meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                   [.text(key), .text(value)])
    }

    /// Garde chaque relevé du quota 7 j (en %) : ni Claude Code ni Claude Desktop n'en tiennent un historique complet.
    func recordQuota(_ readings: [UsageQuota]) throws {
        try db.transaction {
            let stmt = try db.statement("INSERT OR IGNORE INTO usage_quota(captured, seven) VALUES (?, ?)")
            for r in readings {
                // Un relevé sans date (`distantPast`) ne se place pas dans une semaine.
                guard let seven = r.sevenDay, r.capturedAt.timeIntervalSince1970 > 0 else { continue }
                try stmt.run([.int(Int64(r.capturedAt.timeIntervalSince1970)), .double(seven.usedPercentage)])
            }
            // Claude Desktop ne donne pas l'heure de reset : la dernière connue cale toutes les semaines.
            if let reset = readings.compactMap({ $0.sevenDay?.resetsAt }).max() {
                try setMeta("quota_reset7", String(reset.timeIntervalSince1970))
            }
        }
    }

    /// Un relevé par heure au plus, le dernier : le grain des coûts.
    func quotaReadings() throws -> [QuotaReading] {
        var out: [QuotaReading] = []
        try db.each("SELECT MAX(captured), seven FROM usage_quota GROUP BY captured / 3600 ORDER BY captured") {
            out.append(QuotaReading(date: Date(timeIntervalSince1970: Double($0.int(0))), used: min(max($0.double(1) / 100, 0), 1)))
        }
        return out
    }

    /// Le quota compte tout l'usage : ni périmètre, ni filtre, ni projet exclu.
    private func quotaHistory(from: Date, now: Date) throws -> QuotaUsage? {
        let reset = try meta("quota_reset7").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        var hourly: [Int64: Double] = [:]
        try db.each("SELECT hour, SUM(cost_in + cost_cw + cost_cr + cost_out) FROM usage_hourly WHERE hour >= ? GROUP BY hour",
                    [.int(Int64(from.timeIntervalSince1970) / 3600)]) { hourly[$0.int(0)] = $0.double(1) }
        guard let history = QuotaHistory(readings: try quotaReadings(), reset: reset, hourly: hourly,
                                         since: max(from, try historyStart() ?? from), now: now) else { return nil }
        var usage = QuotaUsage(history: history, total: history.perDollar.reduce(into: [:]) { $0[$1.key] = $1.value * (hourly[$1.key] ?? 0) })
        usage.excluded.weeks = Array(repeating: 0, count: history.weeks.count)
        if !excludedProjects.isEmpty {
            try db.each("""
                SELECT h.hour, SUM(h.cost_in + h.cost_cw + h.cost_cr + h.cost_out)
                FROM usage_hourly h JOIN usage_sessions s USING(sid) WHERE h.hour >= ? AND (\(excludedClause)) GROUP BY h.hour
                """, [.int(Int64(from.timeIntervalSince1970) / 3600)]) { r in
                let hour = r.int(0), cost = r.double(1)
                usage.excluded.cost += cost
                if let w = history.weekIndex(Date(timeIntervalSince1970: Double(hour) * 3600)) {
                    usage.excluded.weeks[w] += cost * (history.perDollar[hour] ?? 0)
                }
            }
        }
        return usage
    }

    /// Vide les agrégats (changement de tarifs ou de règles) : le scan suivant repart de zéro. Les relevés de quota restent.
    func reset() throws {
        try db.exec("DELETE FROM usage_files; DELETE FROM usage_seen; DELETE FROM usage_sessions; DELETE FROM usage_hourly;")
    }

    /// Tarife en place les lignes d'un modèle scanné avant d'avoir un tarif. Le calcul part des tokens agrégés :
    /// il est exact au tarif standard, mais ne voit ni le mode fast ni un palier de prix par appel.
    func repriceUnpriced() throws {
        var updates: [[SQLiteConnection.Value]] = []
        try db.each("SELECT rowid, model, input, cw5, cw1h, cr, output FROM usage_hourly WHERE priced = 0") { r in
            let call = UsagePricing.Call(input: r.int(2), cacheWrite5m: r.int(3), cacheWrite1h: r.int(4),
                                         cacheRead: r.int(5), output: r.int(6))
            guard let c = UsagePricing.cost(model: r.text(1), call: call) else { return }
            updates.append([.double(c.input), .double(c.cacheWrite), .double(c.cacheRead), .double(c.output), .int(r.int(0))])
        }
        guard !updates.isEmpty else { return }
        try db.transaction {
            let stmt = try db.statement("UPDATE usage_hourly SET cost_in = ?, cost_cw = ?, cost_cr = ?, cost_out = ?, priced = 1 WHERE rowid = ?")
            for u in updates { try stmt.run(u) }
        }
    }

    // MARK: Fichiers

    func fileOffsets() throws -> [String: (offset: Int64, size: Int64)] {
        var out: [String: (Int64, Int64)] = [:]
        try db.each("SELECT path, offset, size FROM usage_files") { out[$0.text(0)] = ($0.int(1), $0.int(2)) }
        return out
    }

    /// Écrit le résultat d'un fichier en une transaction : agrégats, sessions, dédoublonnage et curseur,
    /// pour qu'un scan interrompu ne compte jamais deux fois les mêmes octets.
    func commit(path: String, offset: Int64, size: Int64, rows: [UsageKey: UsageRow],
                seen: [Int64], sessions: [String: SessionMeta]) throws {
        try db.transaction {
            let seenStmt = try db.statement("INSERT OR IGNORE INTO usage_seen(h) VALUES (?)")
            for h in seen { try seenStmt.run([.int(h)]) }
            let rowStmt = try db.statement("""
                INSERT INTO usage_hourly VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(hour, sid, sub, model) DO UPDATE SET
                  calls = calls + excluded.calls, input = input + excluded.input,
                  cw5 = cw5 + excluded.cw5, cw1h = cw1h + excluded.cw1h, cr = cr + excluded.cr,
                  output = output + excluded.output, cost_in = cost_in + excluded.cost_in,
                  cost_cw = cost_cw + excluded.cost_cw, cost_cr = cost_cr + excluded.cost_cr,
                  cost_out = cost_out + excluded.cost_out, priced = min(priced, excluded.priced),
                  ctx_sum = ctx_sum + excluded.ctx_sum, ctx_max = max(ctx_max, excluded.ctx_max),
                  ctx_over = ctx_over + excluded.ctx_over
                """)
            for (k, r) in rows {
                try rowStmt.run([
                    .int(k.hour), .text(k.sid), .int(k.sub ? 1 : 0), .text(k.model), .int(Int64(r.calls)),
                    .int(r.input), .int(r.cacheWrite5m), .int(r.cacheWrite1h), .int(r.cacheRead), .int(r.output),
                    .double(r.costInput), .double(r.costCacheWrite), .double(r.costCacheRead), .double(r.costOutput),
                    .int(r.priced ? 1 : 0), .int(r.contextSum), .int(r.contextMax), .int(Int64(r.contextOver)),
                ])
            }
            let sessionStmt = try db.statement("""
                INSERT INTO usage_sessions(sid, dir, project, entry, first_prompt, started) VALUES (?,?,?,?,?,?)
                ON CONFLICT(sid) DO UPDATE SET
                  project = COALESCE(project, excluded.project), entry = COALESCE(entry, excluded.entry),
                  first_prompt = COALESCE(first_prompt, excluded.first_prompt), started = COALESCE(started, excluded.started)
                """)
            for (sid, m) in sessions {
                try sessionStmt.run([
                    .text(sid), .text(m.dir), m.project.map { .text($0) } ?? .null, m.entry.map { .text($0) } ?? .null,
                    m.firstPrompt.map { .text($0) } ?? .null, m.started.map { .double($0.timeIntervalSince1970) } ?? .null,
                ])
            }
            try db.run("INSERT INTO usage_files(path, offset, size) VALUES (?,?,?) ON CONFLICT(path) DO UPDATE SET offset = excluded.offset, size = excluded.size",
                       [.text(path), .int(offset), .int(size)])
        }
    }

    /// Clés de dédoublonnage déjà comptées, parmi `candidates`.
    func alreadySeen(_ candidates: [Int64]) throws -> Set<Int64> {
        var out = Set<Int64>()
        for chunk in stride(from: 0, to: candidates.count, by: 500).map({ Array(candidates[$0..<min($0 + 500, candidates.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            try db.each("SELECT h FROM usage_seen WHERE h IN (\(marks))", chunk.map { .int($0) }) { out.insert($0.int(0)) }
        }
        return out
    }

    /// Recalcule le drapeau « humain » de chaque session avec la règle fournie.
    func classifySessions(_ isHuman: (SessionMeta) -> Bool) throws {
        var updates: [(String, Bool)] = []
        try db.each("SELECT sid, dir, project, entry, first_prompt, human FROM usage_sessions") { r in
            let meta = SessionMeta(dir: r.text(1), project: r.isNull(2) ? nil : r.text(2), entry: r.isNull(3) ? nil : r.text(3),
                                   firstPrompt: r.isNull(4) ? nil : r.text(4), started: nil)
            let human = isHuman(meta)
            if human != (r.int(5) == 1) { updates.append((r.text(0), human)) }
        }
        guard !updates.isEmpty else { return }
        try db.transaction {
            for (sid, human) in updates {
                try db.run("UPDATE usage_sessions SET human = ? WHERE sid = ?", [.int(human ? 1 : 0), .text(sid)])
            }
        }
    }

    // MARK: Lecture (widget, vue Analyse, CLI)

    /// Coût et tokens par jour local, pour la comparaison avec ccusage.
    func daily(since: Date, scope: UsageScope = .all) throws -> [(day: String, cost: Double, tokens: Int64)] {
        var byDay: [String: (Double, Int64)] = [:]
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        try db.each("""
            SELECT h.hour, SUM(cost_in + cost_cw + cost_cr + cost_out), SUM(input + cw5 + cw1h + cr + output)
            FROM usage_hourly h LEFT JOIN usage_sessions s USING(sid)
            WHERE h.hour >= ? \(scope == .human ? "AND s.human = 1" : "") GROUP BY h.hour
            """, [.int(Int64(since.timeIntervalSince1970) / 3600)]) { r in
            let day = f.string(from: Date(timeIntervalSince1970: Double(r.int(0)) * 3600))
            let cur = byDay[day] ?? (0, 0)
            byDay[day] = (cur.0 + r.double(1), cur.1 + r.int(2))
        }
        return byDay.keys.sorted().map { ($0, byDay[$0]!.0, byDay[$0]!.1) }
    }

    private func scopeClause(_ scope: UsageScope) -> String {
        let human = scope == .human ? " AND s.human = 1" : ""
        return excludedProjects.isEmpty ? human : "AND NOT COALESCE(\(excludedClause), 0)" + human
    }

    private var excludedClause: String {
        excludedProjects
            .map { "s.dir LIKE '%\($0.replacingOccurrences(of: "'", with: "''"))%'" }
            .joined(separator: " OR ")
    }

    func report(period: UsagePeriod, scope: UsageScope, filter: UsageFilter = UsageFilter(),
                now: Date = .now, calendar: Calendar = .current) throws -> UsageReport {
        let lastScan = try meta("last_scan").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        var rep = UsageReport(period: period, scope: scope, now: now, lastScan: lastScan, filter: filter, calendar: calendar)
        rep.quota = try meta("quota").flatMap { try? JSONDecoder.usage.decode(UsageQuota.self, from: Data($0.utf8)) }

        // Bornes. La série commence avec sa première tranche : totaux et graphes couvrent les mêmes heures.
        let edges = Self.seriesEdges(period: period, day: filter.day, now: now, calendar: calendar)
        let shift = filter.day == nil ? period.days : 1
        let previousEdges = edges.map { calendar.date(byAdding: .day, value: -shift, to: $0)! }
        let periodStart = edges.first!, periodEnd = edges.last!
        let previousStart = previousEdges.first!
        let hourNow = calendar.dateInterval(of: .hour, for: now)!.start
        let todayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -7, to: todayStart)!
        let heatStart = calendar.date(byAdding: .day, value: -7, to: hourNow)!
        let recentDays = filter.day == nil ? min(7, period.days) : 1
        let recentStart = filter.day == nil ? calendar.date(byAdding: .day, value: -recentDays, to: now)! : periodStart
        let mondayOffset = (calendar.component(.weekday, from: todayStart) + 5) % 7
        let calendarStart = calendar.date(byAdding: .day, value: -(mondayOffset + 25 * 7), to: todayStart)!
        let shapeStart = calendar.date(byAdding: .day, value: -28, to: todayStart)!
        let loadFrom = min(previousStart, weekStart, heatStart, calendarStart)

        rep.weekly = try quotaHistory(from: loadFrom, now: now)
        let perDollar = rep.weekly?.history.perDollar ?? [:]
        let weekCount = rep.weekly?.history.weeks.count ?? 0
        var weekOf: [Int64: Int] = [:]
        for h in perDollar.keys { weekOf[h] = rep.weekly?.history.weekIndex(Date(timeIntervalSince1970: Double(h) * 3600)) }
        var projectWeeks: [String: QuotaUsage.ProjectWeeks] = [:]

        var buckets = zip(edges, edges.dropFirst()).map { UsageBucket(start: $0, end: $1) }
        var dayIndex: [Date: Int] = [:]
        var cursor = calendarStart
        while cursor <= todayStart {
            dayIndex[cursor] = rep.days.count
            rep.days.append(DayStat(date: cursor))
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
        }

        struct SessionAcc {
            var project = ""
            var cost = 0.0, subCost = 0.0, calls = 0, peak = 0.0, quota = 0.0
            var first = Int64.max, last = Int64.min
            var byFamily: [String: Double] = [:]
        }
        struct HourInfo { let date: Date; let day: Date; let weekday: Int; let hour: Int }
        var hourCache: [Int64: HourInfo] = [:]
        var modelCost: [String: Double] = [:]
        var projectCost: [String: ProjectCost] = [:]
        var projectSessions: [String: Set<String>] = [:]
        var flowCost: [String: [String: [TokenKind: Double]]] = [:]
        var sessions: [String: SessionAcc] = [:]
        var bucketSessions = Array(repeating: [String: (cost: Double, calls: Int)](), count: buckets.count)
        var dayProjects = Array(repeating: [String: Double](), count: rep.days.count)
        var heatProjects = Array(repeating: Array(repeating: [String: Double](), count: 24), count: 7)
        var lastDay = Array(repeating: 0.0, count: 24)
        var previousDays = 0.0, recentCost = 0.0
        var unpriced = Set<String>()

        try db.each("""
            SELECT h.hour, h.sub, h.model, h.calls, h.input, h.cw5, h.cw1h, h.cr, h.output,
                   h.cost_in, h.cost_cw, h.cost_cr, h.cost_out, h.priced, h.ctx_sum, h.ctx_max, h.ctx_over,
                   COALESCE(s.project, ''), h.sid
            FROM usage_hourly h LEFT JOIN usage_sessions s USING(sid)
            WHERE h.hour >= ? \(scopeClause(scope))
            """, [.int(Int64(loadFrom.timeIntervalSince1970) / 3600)]) { r in
            let model = Self.family(r.text(2))
            let project = Self.projectLabel(r.text(17))
            if let f = filter.model, f != model { return }
            let hour = r.int(0)
            let rowCost = r.double(9) + r.double(10) + r.double(11) + r.double(12)
            let quota = rowCost * (perDollar[hour] ?? 0)
            if let w = weekOf[hour], rowCost > 0 {
                projectWeeks[project, default: .init(name: project, weeks: Array(repeating: 0, count: weekCount))].weeks[w] += quota
                projectWeeks[project]!.cost += rowCost
            }
            if let f = filter.project, f != project { return }
            if quota > 0 { rep.weekly?.byHour[hour, default: [:]][model, default: 0] += quota }
            let info: HourInfo
            if let cached = hourCache[hour] { info = cached } else {
                let d = Date(timeIntervalSince1970: Double(hour) * 3600)
                info = HourInfo(date: d, day: calendar.startOfDay(for: d), weekday: (calendar.component(.weekday, from: d) + 5) % 7,
                                hour: calendar.component(.hour, from: d))
                hourCache[hour] = info
            }
            let start = info.date
            let sub = r.int(1) == 1
            let calls = Int(r.int(3))
            let cw5 = Double(r.int(5)), cw1h = Double(r.int(6))
            let kindCost: [TokenKind: Double] = [.input: r.double(9), .cacheWrite: r.double(10), .cacheRead: r.double(11), .output: r.double(12)]
            let kindTokens: [TokenKind: Double] = [.input: Double(r.int(4)), .cacheWrite: cw5 + cw1h, .cacheRead: Double(r.int(7)), .output: Double(r.int(8))]
            let cost = kindCost.values.reduce(0, +)
            if r.int(13) == 0 { unpriced.insert(r.text(2)) }

            // Calendrier, heatmap, jour, moyenne : indépendants de la période choisie.
            if let di = dayIndex[info.day] {
                rep.days[di].cost += cost
                rep.days[di].calls += calls
                dayProjects[di][project, default: 0] += cost
            }
            if start >= weekStart && start < todayStart { previousDays += cost }
            if start > heatStart {
                rep.heatmap[info.weekday][info.hour] += cost
                heatProjects[info.weekday][info.hour][project, default: 0] += cost
            }
            if start >= todayStart { rep.todayCost += cost }
            let hoursAgo = Int(hourNow.timeIntervalSince(start) / 3600)
            if (0..<24).contains(hoursAgo) { lastDay[23 - hoursAgo] += cost }
            if (0..<168).contains(hoursAgo) { rep.hourly[167 - hoursAgo] += cost }
            if start >= shapeStart { rep.hourShape[info.hour] += cost }

            if start >= previousStart && start < periodStart {
                rep.previousCost = (rep.previousCost ?? 0) + cost
                if let i = previousEdges.lastIndex(where: { $0 <= start }), i < buckets.count { buckets[i].previousCost += cost }
                return
            }
            guard start >= periodStart && start < periodEnd else { return }

            // Cache : le lu évite le prix d'entrée ; l'écrit coûte ×1,25 (5 min) ou ×2 (1 h) au lieu de ×1.
            let saved = Self.familySavings(model: r.text(2), cacheReadCost: kindCost[.cacheRead]!)
            let premium = cw5 + cw1h > 0 ? kindCost[.cacheWrite]! * (1 - (cw5 + cw1h) / (1.25 * cw5 + 2 * cw1h)) : 0

            rep.cost += cost
            rep.calls += calls
            rep.hourProfile[info.hour] += cost
            rep.weekdayProfile[info.weekday] += cost
            rep.cacheSaved += saved
            rep.cachePremium += premium
            if start >= recentStart { recentCost += cost }
            for k in TokenKind.allCases {
                rep.costByKind[k, default: 0] += kindCost[k]!
                rep.tokensByKind[k, default: 0] += kindTokens[k]!
            }
            if !sub {
                rep.mainCalls += calls
                rep.contextSum += r.double(14)
                rep.peakContext = max(rep.peakContext, r.double(15))
                rep.contextOver += Int(r.int(16))
            }
            modelCost[model, default: 0] += cost
            projectCost[project, default: ProjectCost(name: project, cost: 0, costByModel: [:])].cost += cost
            projectCost[project]!.costByModel[model, default: 0] += cost
            projectCost[project]!.quota += quota
            if sub {
                projectCost[project]!.subCost += cost
                projectCost[project]!.subCalls += calls
            } else {
                projectCost[project]!.mainCost += cost
                projectCost[project]!.mainCalls += calls
            }
            let sid = r.text(18)
            projectSessions[project, default: []].insert(sid)
            for k in TokenKind.allCases { flowCost[project, default: [:]][model, default: [:]][k, default: 0] += kindCost[k]! }

            var s = sessions[sid] ?? SessionAcc(project: project)
            s.cost += cost
            s.quota += quota
            s.calls += calls
            if sub { s.subCost += cost } else { s.peak = max(s.peak, r.double(15)) }
            s.first = min(s.first, hour)
            s.last = max(s.last, hour)
            s.byFamily[model, default: 0] += cost
            sessions[sid] = s

            guard let b = edges.lastIndex(where: { $0 <= start }), b < buckets.count else { return }
            buckets[b].costByModel[model, default: 0] += cost
            buckets[b].calls += calls
            buckets[b].cacheSaved += saved
            buckets[b].cachePremium += premium
            for k in TokenKind.allCases {
                buckets[b].costByKind[k, default: 0] += kindCost[k]!
                buckets[b].tokensByKind[k, default: 0] += kindTokens[k]!
            }
            if !sub {
                buckets[b].mainCalls += calls
                buckets[b].contextSum += r.double(14)
                buckets[b].contextMax = max(buckets[b].contextMax, r.double(15))
                buckets[b].contextOver += Int(r.int(16))
            }
            let cur = bucketSessions[b][sid] ?? (0, 0)
            bucketSessions[b][sid] = (cur.cost + cost, cur.calls + calls)
        }

        rep.historyStart = try historyStart()
        if let start = rep.historyStart, start <= previousStart {
            rep.previousCost = rep.previousCost ?? 0
        } else {
            rep.previousCost = nil
        }
        // Coût par appel des sessions de chaque tranche : médiane et 90e centile (rang le plus proche).
        for (i, per) in bucketSessions.enumerated() where !per.isEmpty {
            let values = per.values.filter { $0.calls > 0 }.map { $0.cost / Double($0.calls) }.sorted()
            buckets[i].sessions = per.count
            if !values.isEmpty {
                buckets[i].costPerCallMedian = values[(values.count - 1) / 2]
                buckets[i].costPerCallP90 = values[min(values.count - 1, Int((Double(values.count) * 0.9).rounded(.up)) - 1)]
            }
            if let top = per.max(by: { $0.value.cost < $1.value.cost }) {
                buckets[i].topSession = top.key
                buckets[i].topSessionCost = top.value.cost
            }
        }
        rep.models = modelCost.sorted { $0.value > $1.value }.map(\.key)
        rep.buckets = buckets
        rep.lastDay = lastDay
        rep.dailyAverage = previousDays / 7
        rep.recentDailyRate = recentCost / Double(recentDays)
        rep.unpriced = unpriced.sorted()
        for i in rep.days.indices { rep.days[i].topProject = dayProjects[i].max { $0.value < $1.value }?.key ?? "" }
        for d in 0..<7 { for h in 0..<24 { rep.heatmapTop[d][h] = heatProjects[d][h].max { $0.value < $1.value }?.key ?? "" } }

        // Top 5 projets, le reste regroupé ; `allProjects` garde la longue traîne pour les vues étendues.
        for (p, sids) in projectSessions { projectCost[p]?.sessions = sids.count }
        rep.allProjects = projectCost.values.filter { $0.cost > 0 }.sorted { ($1.cost, $0.name) < ($0.cost, $1.name) }
        rep.weekly?.projects = projectWeeks.values.sorted { ($1.cost, $0.name) < ($0.cost, $1.name) }
        let ranked = rep.allProjects.filter { $0.cost >= 0.005 }
        rep.projects = Array(ranked.prefix(5))
        let rest = ranked.dropFirst(5)
        if !rest.isEmpty {
            var other = ProjectCost(name: Self.otherProjects, cost: 0, costByModel: [:])
            for p in rest {
                other.cost += p.cost
                other.quota += p.quota
                other.mainCost += p.mainCost
                other.subCost += p.subCost
                other.mainCalls += p.mainCalls
                other.subCalls += p.subCalls
                other.sessions += p.sessions
                for (m, c) in p.costByModel { other.costByModel[m, default: 0] += c }
            }
            rep.projects.append(other)
        }
        let top = Set(rep.projects.prefix(5).map(\.name))
        var merged: [String: [String: [TokenKind: Double]]] = [:]
        for (p, models) in flowCost {
            let name = top.contains(p) ? p : Self.otherProjects
            for (m, kinds) in models { for (k, c) in kinds { merged[name, default: [:]][m, default: [:]][k, default: 0] += c } }
        }
        rep.flows = merged.flatMap { p, models in
            models.flatMap { m, kinds in kinds.compactMap { k, c in c > 0 ? UsageFlow(project: p, model: m, kind: k, cost: c) : nil } }
        }

        var metas: [String: (prompt: String, started: Double?, human: Bool)] = [:]
        try db.each("SELECT sid, COALESCE(first_prompt, ''), started, human FROM usage_sessions") { r in
            metas[r.text(0)] = (r.text(1), r.isNull(2) ? nil : r.double(2), r.int(3) == 1)
        }
        rep.allSessions = sessions.map { sid, s in
            let m = metas[sid]
            let first = Date(timeIntervalSince1970: Double(s.first) * 3600)
            return SessionCost(
                id: sid, project: s.project, firstPrompt: m?.prompt ?? "",
                started: min(m?.started.map(Date.init(timeIntervalSince1970:)) ?? first, first),
                ended: Date(timeIntervalSince1970: Double(s.last + 1) * 3600),
                cost: s.cost, calls: s.calls, peakContext: s.peak, human: m?.human ?? true,
                family: s.byFamily.max { $0.value < $1.value }?.key ?? Self.otherModels, subCost: s.subCost, quota: s.quota
            )
        }
        .sorted { $0.cost > $1.cost }
        return rep
    }

    /// Libellé du regroupement de la longue traîne des projets (non filtrable).
    static let otherProjects = String(localized: "autres", comment: "Projets regroupés au-delà des 5 premiers")
    /// Famille des modèles inconnus ; sert aussi de clé de série (couleur neutre).
    static let otherModels = String(localized: "Autres", comment: "Famille de modèles non reconnue")

    private static func familySavings(model: String, cacheReadCost: Double) -> Double {
        guard cacheReadCost > 0, let factor = UsagePricing.cacheReadSavingsFactor(model: model) else { return 0 }
        return cacheReadCost * factor
    }

    /// Début de l'historique continu : le premier jour après le dernier trou de plus de 30 jours
    /// (une session isolée de mai ne fait pas un historique).
    func historyStart() throws -> Date? {
        var start: Int64?
        var previous: Int64?
        try db.each("SELECT DISTINCT hour / 24 FROM usage_hourly ORDER BY 1") { r in
            let day = r.int(0)
            if start == nil || (previous.map { day - $0 > 30 } ?? false) { start = day }
            previous = day
        }
        return start.map { Date(timeIntervalSince1970: Double($0) * 86_400) }
    }

    // MARK: Aides

    /// Bornes des tranches (n + 1 dates) : la période, ou les 24 heures du jour filtré.
    static func seriesEdges(period: UsagePeriod, day: Date?, now: Date, calendar: Calendar) -> [Date] {
        var edges: [Date] = []
        if let day {
            let start = calendar.startOfDay(for: day)
            let end = calendar.date(byAdding: .day, value: 1, to: start)!
            var c = start
            while c < end {
                edges.append(c)
                c = calendar.date(byAdding: .hour, value: 1, to: c)!
            }
            edges.append(end)
            return edges
        }
        var c = seriesStart(period: period, now: now, calendar: calendar)
        for _ in 0...period.bucketCount {
            edges.append(c)
            c = period.bucketDays.map { calendar.date(byAdding: .day, value: $0, to: c)! }
                ?? calendar.date(byAdding: .hour, value: period.bucketHours, to: c)!
        }
        return edges
    }

    static func seriesStart(period: UsagePeriod, now: Date, calendar: Calendar) -> Date {
        let hourNow = calendar.dateInterval(of: .hour, for: now)!.start
        switch period {
        case .day:
            return calendar.date(byAdding: .hour, value: -23, to: hourNow)!
        case .week:
            let h = calendar.component(.hour, from: hourNow)
            let slot = calendar.date(byAdding: .hour, value: -(h % 6), to: hourNow)!
            return calendar.date(byAdding: .hour, value: -6 * (period.bucketCount - 1), to: slot)!
        case .month, .quarter, .half:
            // La dernière tranche contient aujourd'hui : la série couvre exactement `days` jours.
            return calendar.date(byAdding: .day, value: -(period.days - 1), to: calendar.startOfDay(for: now))!
        }
    }

    /// Série d'un modèle : sa famille. La couleur suit l'entité, et une nouvelle version ne repeint rien.
    static func family(_ id: String) -> String {
        let parts = id.split(separator: "-")
        guard parts.count >= 2, parts[0] == "claude" else { return otherModels }
        switch parts[1] {
        case "opus": return "Opus"
        case "fable", "mythos": return "Fable"
        case "sonnet": return "Sonnet"
        case "haiku": return "Haiku"
        default: return otherModels
        }
    }

    static func projectLabel(_ project: String) -> String { project.isEmpty ? noProject : project }
    static let noProject = String(localized: "hors projet", comment: "Session lancée hors d'un dossier de projet")
}

extension JSONDecoder {
    static var usage: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }
}

extension JSONEncoder {
    static var usage: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }
}
