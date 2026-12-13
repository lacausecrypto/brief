import CoreGraphics
import Foundation

/// Lectures dérivées du rapport pour la fenêtre Analyse : rien n'est relu en base, tout vient des agrégats.
extension UsageReport {
    /// Une semaine du calendrier (lundi → dimanche) ; la dernière est en cours.
    struct WeekStat: Identifiable, Sendable {
        var id: Date { start }
        let start: Date
        let end: Date
        let cost: Double
        let calls: Int
        let activeDays: Int
        /// Semaine en cours : comparée sur ses seuls jours écoulés, elle paraîtrait toujours en baisse.
        let partial: Bool
    }

    /// Les 26 semaines du calendrier. `days` commence un lundi : on le découpe par 7.
    var weeks: [WeekStat] {
        stride(from: 0, to: days.count, by: 7).map { i in
            let slice = days[i..<min(i + 7, days.count)]
            let start = slice.first!.date
            return WeekStat(start: start, end: Calendar.current.date(byAdding: .day, value: 7, to: start)!,
                            cost: slice.reduce(0) { $0 + $1.cost }, calls: slice.reduce(0) { $0 + $1.calls },
                            activeDays: slice.filter { $0.cost > 0 }.count, partial: slice.count < 7)
        }
    }

    /// Semaines à montrer en tendance : depuis la première semaine facturée (moins une, pour le contexte),
    /// au moins `minimum` semaines. Avant l'historique, des zéros ne diraient rien.
    func trendWeeks(minimum: Int = 8) -> [WeekStat] {
        let all = weeks
        guard let first = all.firstIndex(where: { $0.cost > 0 }) else { return Array(all.suffix(minimum)) }
        return Array(all[max(min(first - 1, all.count - minimum), 0)...])
    }

    /// Moyenne glissante sur `window` semaines complètes (la semaine en cours n'entre jamais dans la moyenne).
    /// Une fenêtre qui commence avant la première semaine facturée n'a pas de moyenne : l'historique manque.
    func rollingWeekly(window: Int = 4) -> [(start: Date, value: Double)] {
        let full = weeks.filter { !$0.partial }
        guard let first = full.firstIndex(where: { $0.cost > 0 }), full.count - first >= window else { return [] }
        return (first + window - 1..<full.count).map { i in
            (full[i].start, full[i - window + 1...i].reduce(0) { $0 + $1.cost } / Double(window))
        }
    }

    /// Jours du calendrier avec au moins un appel facturé.
    var activeDays: Int { days.filter { $0.cost > 0 }.count }

    /// Plus longue série de jours actifs consécutifs sur les 26 semaines.
    var longestStreak: Int {
        var best = 0, run = 0
        for d in days {
            run = d.cost > 0 ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    /// Jour le plus coûteux des 26 semaines.
    var peakDay: DayStat? { days.filter { $0.cost > 0 }.max { $0.cost < $1.cost } }

    /// Coût par million de tokens, tous types confondus : le prix réellement payé, cache compris.
    /// Part des appels faits par des subagents.
    var subCallShare: Double { calls == 0 ? 0 : Double(calls - mainCalls) / Double(calls) }

    var pricePerMTok: Double { totalTokens > 0 ? cost / totalTokens * 1e6 : 0 }

    /// Sessions qui comptent : au moins un appel et un centime (le reste est du bruit de lancement).
    var countedSessions: [SessionCost] { allSessions.filter { $0.calls > 0 && $0.cost >= 0.01 } }

    var medianSessionCost: Double {
        let v = countedSessions.map(\.cost).sorted()
        return v.isEmpty ? 0 : v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }

    /// Courbe de concentration : part des sessions (de la plus chère à la moins chère) → part cumulée du coût.
    var concentration: [(x: Double, y: Double)] {
        let costs = countedSessions.map(\.cost).sorted(by: >)
        let total = costs.reduce(0, +)
        guard total > 0 else { return [] }
        var cum = 0.0
        return [(0, 0)] + costs.enumerated().map { i, c in
            cum += c
            return (Double(i + 1) / Double(costs.count), cum / total)
        }
    }

    /// Part du coût portée par la fraction `top` des sessions les plus chères (au moins une session).
    func costShare(ofTopSessions top: Double) -> Double {
        let costs = countedSessions.map(\.cost).sorted(by: >)
        let total = costs.reduce(0, +)
        guard total > 0 else { return 0 }
        let n = max(1, Int((Double(costs.count) * top).rounded(.up)))
        return costs.prefix(n).reduce(0, +) / total
    }

    struct SessionBin: Identifiable, Sendable {
        var id: Double { low }
        let low: Double
        let high: Double
        var count = 0
        var cost: Double = 0
        var calls = 0
    }

    /// Histogramme des sessions par coût, en demi-décades (1–3, 3–10, 10–30 $…), de la première à la dernière classe non vide.
    var sessionHistogram: [SessionBin] {
        let edges: [Double] = [0.01, 0.03, 0.1, 0.3, 1, 3, 10, 30, 100, 300, 1_000, 3_000, 10_000, .infinity]
        var bins = zip(edges, edges.dropFirst()).map { SessionBin(low: $0, high: $1) }
        for s in countedSessions {
            guard let i = bins.firstIndex(where: { s.cost >= $0.low && s.cost < $0.high }) else { continue }
            bins[i].count += 1
            bins[i].cost += s.cost
            bins[i].calls += s.calls
        }
        guard let first = bins.firstIndex(where: { $0.count > 0 }), let last = bins.lastIndex(where: { $0.count > 0 }) else { return [] }
        return Array(bins[first...last])
    }

    /// Nombre maximal de sessions actives dans la même heure, et l'heure où il est atteint.
    var peakConcurrency: (count: Int, at: Date)? {
        var load: [Int64: Int] = [:]
        for s in countedSessions {
            let a = Int64(s.started.timeIntervalSince1970 / 3600), b = Int64(s.ended.timeIntervalSince1970 / 3600)
            for h in a..<max(b, a + 1) { load[h, default: 0] += 1 }
        }
        guard let top = load.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) else { return nil }
        return (top.value, Date(timeIntervalSince1970: Double(top.key) * 3600))
    }

    /// Heure locale (0–23) la plus coûteuse de la période.
    var peakHour: Int? {
        guard let m = hourProfile.max(), m > 0 else { return nil }
        return hourProfile.firstIndex(of: m)
    }

    /// Ce que la période aurait coûté sans cache : le coût payé plus l'économie nette.
    var costWithoutCache: Double { cost + cacheNet }
}

/// Treemap « squarified » (Bruls, Huizing, van Wijk) : des tuiles aussi carrées que possible, dans l'ordre des valeurs.
enum Treemap {
    /// Un rectangle par valeur, d'aire proportionnelle ; une valeur nulle ou négative donne `.zero`.
    static func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.filter { $0 > 0 }.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { max($0, 0) * scale }
        var out: [CGRect] = []
        var free = rect
        var row: [Double] = []

        func worst(_ row: [Double], _ side: Double) -> Double {
            let s = row.reduce(0, +)
            return max(side * side * row.max()! / (s * s), (s * s) / (side * side * row.min()!))
        }
        func place(_ row: [Double]) {
            let s = CGFloat(row.reduce(0, +))
            if free.width >= free.height {
                let w = s / free.height
                var y = free.minY
                for a in row {
                    let h = CGFloat(a) / w
                    out.append(CGRect(x: free.minX, y: y, width: w, height: h))
                    y += h
                }
                free = CGRect(x: free.minX + w, y: free.minY, width: max(free.width - w, 0), height: free.height)
            } else {
                let h = s / free.width
                var x = free.minX
                for a in row {
                    let w = CGFloat(a) / h
                    out.append(CGRect(x: x, y: free.minY, width: w, height: h))
                    x += w
                }
                free = CGRect(x: free.minX, y: free.minY + h, width: free.width, height: max(free.height - h, 0))
            }
        }

        var i = 0
        let positive = areas.filter { $0 > 0 }
        while i < positive.count {
            let side = Double(min(free.width, free.height))
            if row.isEmpty || worst(row + [positive[i]], side) <= worst(row, side) {
                row.append(positive[i])
                i += 1
            } else {
                place(row)
                row = []
            }
        }
        if !row.isEmpty { place(row) }
        // Remet les valeurs nulles à leur rang.
        var it = out.makeIterator()
        return areas.map { $0 > 0 ? it.next()! : .zero }
    }
}
