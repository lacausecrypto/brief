import Foundation

/// Un relevé du quota 7 j : part consommée (0…1) à un instant.
struct QuotaReading: Sendable, Equatable {
    let date: Date
    let used: Double
}

/// Le quota hebdomadaire dans le temps, réparti sur les heures d'usage.
///
/// Anthropic ne publie que le pourcentage de l'instant, et le prix d'un point change d'une semaine à l'autre
/// (modèle, type de tokens). On ne convertit donc pas les dollars en % à taux fixe : entre deux relevés, la hausse
/// mesurée est répartie au prorata du coût. Au-delà du dernier relevé, le ratio de la semaine (ou, sans relevé,
/// la médiane des semaines relevées) donne une estimation, marquée comme telle et bornée à 100 %.
struct QuotaHistory: Sendable {
    struct Week: Identifiable, Sendable, Equatable {
        let start: Date
        let end: Date
        /// Part consommée à la fin de la fenêtre, ou maintenant pour la semaine en cours.
        var used: Double = 0
        /// Part de `used` estimée faute de relevé.
        var estimated: Double = 0
        /// Hausses mesurées sans aucun transcript en face (claude.ai, autre machine), à la date de leur relevé.
        var outside: [QuotaReading] = []
        var readings: [QuotaReading] = []
        var id: Date { start }
        var lastReading: Date? { readings.last?.date }
        /// L'estimation pèse assez pour être signalée (« ≈ »).
        var isEstimated: Bool { estimated >= 0.005 }
        func contains(_ d: Date) -> Bool { start <= d && d < end }
    }

    static let weekLength: TimeInterval = 7 * 86_400
    /// Une baisse plus forte entre deux relevés est un reset anticipé ; en dessous, un arrondi.
    static let resetDrop = 0.015
    /// Sous 3 %, l'arrondi des relevés fausse trop le ratio pour estimer la suite.
    static let minimumForRatio = 0.03

    /// De la plus ancienne à la semaine en cours.
    private(set) var weeks: [Week] = []
    /// Part du quota consommée par dollar dans l'heure (clé : heures depuis 1970).
    private(set) var perDollar: [Int64: Double] = [:]
    /// Coût d'un point de quota ($) dans les semaines relevées, la moins et la plus chère.
    private(set) var pointCost: ClosedRange<Double>?

    /// `nil` sans relevé ni heure de reset : rien à quoi se caler.
    init?(readings: [QuotaReading], reset: Date?, hourly: [Int64: Double], since: Date, now: Date) {
        guard let reset, !readings.isEmpty else { return nil }
        let sorted = readings.filter { $0.date <= now }.sorted { $0.date < $1.date }

        // Fenêtres de 7 jours calées sur le reset connu, à l'heure pile (grain des coûts).
        var end = Date(timeIntervalSince1970: (reset.timeIntervalSince1970 / 3600).rounded() * 3600)
        while end <= now { end += Self.weekLength }
        while end - Self.weekLength > now { end -= Self.weekLength }
        var spans: [(Date, Date)] = []
        while end > since { spans.append((end - Self.weekLength, end)); end -= Self.weekLength }

        for (start, end) in spans.reversed() {
            var week = Week(start: start, end: end)
            for r in sorted where week.contains(r.date) {
                if let last = week.readings.last, r.used < last.used - Self.resetDrop {
                    let cut = Date(timeIntervalSince1970: (last.date.timeIntervalSince1970 / 3600).rounded(.up) * 3600)
                    if cut > week.start, cut <= r.date {
                        weeks.append(Week(start: week.start, end: cut, readings: week.readings))
                        week = Week(start: cut, end: end)
                    }
                }
                week.readings.append(r)
            }
            weeks.append(week)
        }

        /// Part de l'heure `h` (écourtée si elle est en cours) comprise entre `a` et `b`.
        func overlap(_ h: Int64, _ a: Date, _ b: Date) -> Double {
            let s = Double(h) * 3600, e = max(min(s + 3600, now.timeIntervalSince1970), s + 1)
            return max(min(e, b.timeIntervalSince1970) - max(s, a.timeIntervalSince1970), 0) / (e - s)
        }
        let hours = hourly.filter { $0.value > 0 }.sorted { $0.key < $1.key }
        let byWeek = weeks.map { w in
            hours.filter { w.contains(Date(timeIntervalSince1970: Double($0.key) * 3600)) }
        }
        func cost(_ i: Int, _ a: Date, _ b: Date) -> Double { byWeek[i].reduce(0) { $0 + $1.value * overlap($1.key, a, b) } }

        // Ratio part/dollar de chaque semaine relevée.
        let ratios = weeks.indices.map { i -> Double? in
            guard let last = weeks[i].readings.last, last.used >= Self.minimumForRatio else { return nil }
            let c = cost(i, weeks[i].start, last.date)
            return c > 0 ? last.used / c : nil
        }
        let known = ratios.compactMap(\.self).sorted()
        let median = known.isEmpty ? nil : (known[(known.count - 1) / 2] + known[known.count / 2]) / 2
        if let low = known.first, let high = known.last { pointCost = 0.01 / high...0.01 / low }

        for i in weeks.indices {
            var from = weeks[i].start
            var level = 0.0
            func spread(_ rise: Double, over c: Double, to: Date) {
                for (h, _) in byWeek[i] {
                    let o = overlap(h, from, to)
                    if o > 0 { perDollar[h, default: 0] += rise / c * o }
                }
            }
            for r in Self.plateaus(weeks[i].readings) {
                let rise = r.used - level
                let c = cost(i, from, r.date)
                if c > 0 { spread(rise, over: c, to: r.date) } else { weeks[i].outside.append(QuotaReading(date: r.date, used: rise)) }
                level = r.used
                from = r.date
            }
            let until = min(weeks[i].end, now)
            let rest = cost(i, from, until)
            if rest > 0, let ratio = ratios[i] ?? median {
                let rise = min(rest * ratio, max(1 - level, 0))
                spread(rise, over: rest, to: until)
                weeks[i].estimated = rise
                level += rise
            }
            weeks[i].used = level
        }
    }

    /// Dernier relevé de chaque palier. Les relevés sont arrondis au point : l'usage fait pendant un palier compte
    /// dans la hausse qui y mène, sinon un petit projet tombé entre deux points vaudrait 0 %.
    private static func plateaus(_ readings: [QuotaReading]) -> [QuotaReading] {
        var out: [QuotaReading] = []
        for r in readings where r.used > 0 {
            if let last = out.last, r.used <= last.used {
                out[out.count - 1] = QuotaReading(date: r.date, used: last.used)
            } else {
                out.append(r)
            }
        }
        return out
    }

    func weekIndex(_ date: Date) -> Int? { weeks.lastIndex { $0.contains(date) } }
}

/// Usage du rapport exprimé en part du quota hebdomadaire (1 = une semaine entière de quota).
struct QuotaUsage: Sendable {
    let history: QuotaHistory
    /// Par heure et par famille de modèle, après périmètre et filtres.
    var byHour: [Int64: [String: Double]] = [:]
    /// Par heure, tout l'usage : la courbe du quota ne dépend ni du périmètre ni des filtres.
    var total: [Int64: Double] = [:]
    /// Part de chaque projet, semaine par semaine (indices de `history.weeks`), sans le filtre de projet.
    var projects: [ProjectWeeks] = []
    /// Projets exclus de l'analyse : ils consomment le quota, seule leur somme est montrée.
    var excluded = ProjectWeeks(name: "", weeks: [])

    struct ProjectWeeks: Identifiable, Sendable {
        let name: String
        var weeks: [Double]
        var cost: Double = 0
        var id: String { name }
    }

    struct Point: Sendable {
        let date: Date
        /// Part cumulée depuis le reset.
        let total: Double
        let byModel: [String: Double]
    }

    /// Cumul depuis le reset de la semaine `i`, un point toutes les `step` heures, jusqu'à maintenant au plus.
    func cumulative(week i: Int, step: Int, now: Date) -> [Point] {
        let w = history.weeks[i]
        let end = min(w.end, now)
        var out = [Point(date: w.start, total: 0, byModel: [:])]
        var total = 0.0, models: [String: Double] = [:]
        var h = Int64(w.start.timeIntervalSince1970) / 3600
        let last = Int64((end.timeIntervalSince1970 / 3600).rounded(.up))
        var n = 0
        while h < last {
            total += self.total[h] ?? 0
            for (m, v) in byHour[h] ?? [:] { models[m, default: 0] += v }
            for o in w.outside where Int64(o.date.timeIntervalSince1970) / 3600 == h { total += o.used }
            h += 1
            n += 1
            if n % step == 0 || h == last {
                out.append(Point(date: min(Date(timeIntervalSince1970: Double(h) * 3600), end), total: total, byModel: models))
            }
        }
        return out
    }
}
