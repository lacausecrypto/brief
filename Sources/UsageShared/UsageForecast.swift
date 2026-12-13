import Foundation

// MARK: Horizon

/// Horizon de prévision : la période calendaire en cours (jour, semaine du lundi, mois, trimestre),
/// celle d'un budget mensuel ou d'un reset hebdomadaire, plutôt que la fenêtre glissante affichée.
enum ForecastHorizon: Sendable, Equatable {
    case day, week, month, quarter

    init(_ period: UsagePeriod) {
        switch period {
        case .day: self = .day
        case .week: self = .week
        case .month: self = .month
        case .quarter, .half: self = .quarter
        }
    }

    /// Pas de la série : l'heure pour la journée, le jour au-delà.
    var hourly: Bool { self == .day }

    func interval(containing date: Date, calendar: Calendar) -> DateInterval {
        let day = calendar.startOfDay(for: date)
        let start: Date
        switch self {
        case .day:
            start = day
        case .week:
            start = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: day) + 5) % 7), to: day)!
        case .month:
            start = calendar.date(from: calendar.dateComponents([.year, .month], from: day))!
        case .quarter:
            var c = calendar.dateComponents([.year, .month], from: day)
            c.month = (c.month! - 1) / 3 * 3 + 1
            start = calendar.date(from: c)!
        }
        return DateInterval(start: start, end: advance(start, by: 1, calendar: calendar))
    }

    func previous(_ interval: DateInterval, calendar: Calendar) -> DateInterval {
        let start = advance(interval.start, by: -1, calendar: calendar)
        return DateInterval(start: start, end: interval.start)
    }

    private func advance(_ date: Date, by n: Int, calendar: Calendar) -> Date {
        switch self {
        case .day: calendar.date(byAdding: .day, value: n, to: date)!
        case .week: calendar.date(byAdding: .day, value: 7 * n, to: date)!
        case .month: calendar.date(byAdding: .month, value: n, to: date)!
        case .quarter: calendar.date(byAdding: .month, value: 3 * n, to: date)!
        }
    }

    /// « aujourd'hui », « cette semaine », « décembre », « T4 2026 ».
    func label(_ interval: DateInterval, calendar: Calendar) -> String {
        switch self {
        case .day: String(localized: "aujourd'hui")
        case .week: String(localized: "cette semaine")
        case .month: interval.start.formatted(.dateTime.month(.wide))
        case .quarter: String(localized: "T\((calendar.component(.month, from: interval.start) - 1) / 3 + 1) \(String(calendar.component(.year, from: interval.start)))")
        }
    }

    /// Budget mensuel ramené à l'horizon : ×3 au trimestre, au prorata des jours (mois moyen) en deçà.
    func budget(monthly: Double, interval: DateInterval) -> Double {
        switch self {
        case .month: monthly
        case .quarter: monthly * 3
        case .day, .week: monthly * (interval.duration / 86_400).rounded() / 30.4375
        }
    }
}

// MARK: Entrée

/// Ce dont la prévision a besoin, sans base ni rapport : les tests la construisent à la main.
struct ForecastInput: Sendable {
    /// Jours locaux consécutifs, le dernier étant aujourd'hui (partiel).
    var days: [DayStat]
    /// 168 heures, la dernière étant l'heure en cours.
    var hourly: [Double]
    /// Coût par heure locale sur les dernières semaines (forme d'une journée).
    var hourShape: [Double]
    var historyStart: Date?
    var now: Date
    var calendar: Calendar

    var today: Int { days.count - 1 }
    var currentHour: Date { calendar.dateInterval(of: .hour, for: now)!.start }

    func dayIndex(_ date: Date) -> Int? {
        guard let first = days.first?.date else { return nil }
        let d = calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: date)).day!
        return days.indices.contains(d) ? d : nil
    }

    /// Premier jour d'historique dans `days` : avant lui, les zéros ne sont pas des jours sans dépense.
    var firstDay: Int? {
        if let h = historyStart {
            let start = calendar.startOfDay(for: h)
            if start <= days.first!.date { return 0 }
            return dayIndex(start)
        }
        return days.firstIndex { $0.cost > 0 }
    }

    /// Coût de l'heure commençant à `hour`, si elle est dans les 168 dernières.
    func hourCost(_ hour: Date) -> Double {
        let back = Int((currentHour.timeIntervalSince(hour) / 3600).rounded())
        return (0..<hourly.count).contains(back) ? hourly[hourly.count - 1 - back] : 0
    }
}

extension UsageReport {
    var forecastInput: ForecastInput {
        ForecastInput(days: days, hourly: hourly, hourShape: hourShape, historyStart: historyStart, now: now, calendar: calendar)
    }
}

// MARK: Modèle

/// Générateur déterministe : à données égales, le cône ne bouge pas d'un rafraîchissement à l'autre.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }
}

/// Rythme journalier connu au début d'un jour : moyenne pondérée (demi-vie 7 j) des 28 jours complets
/// précédents, corrigée du jour de semaine. Les tirages du cône reprennent ces jours par blocs de 7 jours
/// consécutifs : une semaine chargée reste chargée, ce qu'un tirage jour par jour indépendant effacerait
/// (fourchette trop étroite, rejeu à 19 % de couverture sur un historique réel).
struct ForecastModel: Sendable {
    static let minimumDays = 3
    static let window = 28
    static let halfLife = 7.0
    static let block = 7

    /// Dollars par jour, jour de semaine moyen.
    let rate: Double
    /// Facteur par jour de semaine (lundi = 0), de moyenne 1.
    let weekday: [Double]
    /// Jours de la fenêtre, désaisonnalisés, dans l'ordre.
    let samples: [Double]
    /// Longueur des blocs tirés (la fenêtre entière si elle est plus courte).
    let block: Int
    /// Répartition cumulée des débuts de bloc, pondérés par le poids de leurs jours.
    let cdf: [Double]

    init?(input: ForecastInput, before index: Int) {
        guard let first = input.firstDay, index - first >= Self.minimumDays, index <= input.days.count else { return nil }
        let cal = input.calendar
        func wd(_ i: Int) -> Int { (cal.component(.weekday, from: input.days[i].date) + 5) % 7 }

        // Jour de semaine : rapport moyenne du jour / moyenne globale sur 8 semaines, rétréci vers 1
        // tant que l'historique est court (à 3 semaines, un lundi chargé n'est pas encore une habitude).
        let seasonal = max(first, index - 56)..<index
        var factor = Array(repeating: 1.0, count: 7)
        if seasonal.count >= 21 {
            let mean = seasonal.reduce(0) { $0 + input.days[$1].cost } / Double(seasonal.count)
            if mean > 0 {
                var sum = Array(repeating: 0.0, count: 7), count = Array(repeating: 0, count: 7)
                for i in seasonal { sum[wd(i)] += input.days[i].cost; count[wd(i)] += 1 }
                let shrink = 0.6 * min(Double(seasonal.count) / 56, 1)
                factor = (0..<7).map { d in count[d] == 0 ? 1 : 1 + shrink * (sum[d] / Double(count[d]) / mean - 1) }
                let m = factor.reduce(0, +) / 7
                factor = factor.map { $0 / m }
            }
        }
        weekday = factor

        let recent = max(first, index - Self.window)..<index
        var values: [Double] = [], weights: [Double] = []
        for i in recent {
            values.append(input.days[i].cost / factor[wd(i)])
            weights.append(pow(0.5, Double(index - i - 1) / Self.halfLife))
        }
        let total = weights.reduce(0, +)
        rate = zip(values, weights).reduce(0) { $0 + $1.0 * $1.1 } / total
        samples = values
        let block = min(Self.block, values.count)
        self.block = block
        let starts = (0...(values.count - block)).map { s in weights[s..<(s + block)].reduce(0, +) }
        let startTotal = starts.reduce(0, +)
        var acc = 0.0
        cdf = starts.map { acc += $0 / startTotal; return acc }
    }

    func factor(_ day: Date, _ calendar: Calendar) -> Double { weekday[(calendar.component(.weekday, from: day) + 5) % 7] }

    /// Début d'un bloc tiré au hasard selon les poids.
    func drawBlock(_ rng: inout SplitMix64) -> Int {
        let u = rng.unit()
        var lo = 0, hi = cdf.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if cdf[mid] < u { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

/// Forme d'une journée : part cumulée du coût quotidien à chaque instant. Un dixième uniforme
/// garde une part aux heures creuses : on peut travailler à 3 h même si on ne l'a jamais fait.
struct DayShape: Sendable {
    let cumulative: [Double]

    init(_ hours: [Double]) {
        let total = hours.reduce(0, +)
        let share = hours.map { total > 0 ? 0.9 * $0 / total + 0.1 / 24 : 1.0 / 24 }
        var acc = 0.0
        cumulative = [0] + share.map { acc += $0; return acc }
    }

    func fraction(at t: Date, dayStart: Date, calendar: Calendar) -> Double {
        if t <= dayStart { return 0 }
        let next = calendar.date(byAdding: .day, value: 1, to: dayStart)!
        if t >= next { return 1 }
        let hour = calendar.dateInterval(of: .hour, for: t)!
        let h = calendar.component(.hour, from: t)
        return cumulative[h] + (cumulative[h + 1] - cumulative[h]) * t.timeIntervalSince(hour.start) / hour.duration
    }
}

/// Coût futur cumulé de `start` à chacun des `points`, jour par jour selon le modèle et la forme de journée.
private struct Simulator {
    let model: ForecastModel
    let calendar: Calendar
    /// Jours couverts, part de chaque jour encore à venir après `start`, facteur de jour de semaine.
    var dayShare: [Double] = []
    var dayFactor: [Double] = []
    /// Pour chaque point : jour qui le contient et part de ce jour écoulée entre `start` et lui.
    var pointDay: [Int] = []
    var pointPartial: [Double] = []

    init(model: ForecastModel, shape: DayShape, start: Date, points: [Date], calendar: Calendar) {
        self.model = model
        self.calendar = calendar
        let first = calendar.startOfDay(for: start)
        var day = first
        let last = points.max() ?? start
        while day < last || dayShare.isEmpty {
            let a = shape.fraction(at: start, dayStart: day, calendar: calendar)
            dayShare.append(1 - a)
            dayFactor.append(model.factor(day, calendar))
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        for p in points {
            let k = max(calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: p)).day!, 0)
            if k >= dayShare.count {
                // Le point tombe pile à minuit après le dernier jour : il clôt ce jour.
                pointDay.append(dayShare.count - 1)
                pointPartial.append(dayShare[dayShare.count - 1])
            } else {
                let dayStart = calendar.date(byAdding: .day, value: k, to: first)!
                let a = 1 - dayShare[k]
                pointDay.append(k)
                pointPartial.append(max(shape.fraction(at: p, dayStart: dayStart, calendar: calendar) - a, 0))
            }
        }
    }

    func cumulate(_ dayValue: (Int) -> Double) -> [Double] {
        var prefix = [0.0], values: [Double] = []
        for k in dayShare.indices {
            let v = dayValue(k)
            values.append(v)
            prefix.append(prefix[k] + v * dayShare[k])
        }
        return zip(pointDay, pointPartial).map { k, partial in prefix[k] + values[k] * partial }
    }

    var expected: [Double] { cumulate { model.rate * dayFactor[$0] } }

    /// Tirages triés par point.
    func simulate(_ sims: Int, seed: UInt64) -> [[Double]] {
        var rng = SplitMix64(seed: seed)
        var out = Array(repeating: [Double](), count: pointDay.count)
        for i in out.indices { out[i].reserveCapacity(sims) }
        for _ in 0..<sims {
            // Un nouveau bloc de jours consécutifs tous les `block` jours.
            var start = 0
            let path = cumulate { k in
                if k % model.block == 0 { start = model.drawBlock(&rng) }
                return model.samples[start + k % model.block] * dayFactor[k]
            }
            for (i, v) in path.enumerated() { out[i].append(v) }
        }
        return out.map { $0.sorted() }
    }
}

private func quantile(_ sorted: [Double], _ q: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let x = q * Double(sorted.count - 1)
    let i = Int(x), f = x - Double(i)
    return i + 1 < sorted.count ? sorted[i] + (sorted[i + 1] - sorted[i]) * f : sorted[i]
}

// MARK: Prévision

struct UsageForecast: Sendable {
    struct Point: Identifiable, Sendable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    /// Fourchette à 80 % (p10–p90), médiane et espérance d'un cumul.
    struct Band: Identifiable, Sendable {
        let date: Date
        let low: Double
        let median: Double
        let high: Double
        let mean: Double
        var id: Date { date }

        init(date: Date, sorted: [Double], offset: Double = 0, mean: Double) {
            self.date = date
            low = quantile(sorted, 0.1) + offset
            median = quantile(sorted, 0.5) + offset
            high = quantile(sorted, 0.9) + offset
            self.mean = mean + offset
        }
    }

    /// Une prévision à 7 jours rejouée : ce qu'on prévoyait, et ce qui s'est passé.
    struct Check: Identifiable, Sendable {
        /// Fin de la fenêtre de 7 jours.
        let date: Date
        let predicted: Double
        let low: Double
        let high: Double
        let actual: Double
        var id: Date { date }
        var covered: Bool { actual >= low && actual <= high }
    }

    struct Accuracy: Sendable {
        /// Erreur absolue rapportée au réel (WAPE) : 0,2 = on se trompe de 20 % en moyenne.
        let error: Double
        /// Part des réels tombés dans la fourchette à 80 %.
        let coverage: Double
        /// Biais : positif quand on surestime.
        let bias: Double
        let count: Int
    }

    enum Crossing: Sendable, Equatable {
        case already(Date)
        case projected(Date)
        case none
    }

    static let checkDays = 7

    let horizon: ForecastHorizon
    let interval: DateInterval
    let now: Date
    /// Cumul réel, du début de l'horizon à maintenant.
    let actual: [Point]
    /// Trajectoire attendue au début de l'horizon (modèle d'alors), sur tout l'horizon ; `nil` sans historique avant.
    let plan: [Point]?
    /// Cumul de l'horizon précédent, pas pour pas ; `nil` si l'historique ne le couvre pas.
    let previous: [Point]?
    /// De maintenant à la fin de l'horizon.
    let cone: [Band]
    /// Cumul final de chaque tirage, trié.
    let endSamples: [Double]
    /// Dollars par jour au rythme pondéré actuel, et à celui du début de l'horizon.
    let rate: Double
    let planRate: Double?
    /// Prévision de fin refaite à chaque pas déjà écoulé.
    let convergence: [Band]
    let checks: [Check]
    let accuracy: Accuracy?

    var actualNow: Double { actual.last!.value }
    var end: Band { cone.last! }
    var planNow: Double? { plan.map { Self.value($0, at: now) } }
    var gap: Double? { planNow.map { actualNow - $0 } }

    func probability(above threshold: Double) -> Double {
        guard !endSamples.isEmpty else { return 0 }
        return Double(endSamples.filter { $0 > threshold }.count) / Double(endSamples.count)
    }

    /// Franchissement d'un seuil : déjà fait (date du réel), projeté (médiane du cône) ou non.
    func crossing(_ threshold: Double) -> Crossing {
        if actualNow >= threshold, let d = Self.firstCrossing(actual.map { ($0.date, $0.value) }, threshold) { return .already(d) }
        if let d = Self.firstCrossing(cone.map { ($0.date, $0.median) }, threshold) { return .projected(d) }
        return .none
    }

    static func firstCrossing(_ points: [(Date, Double)], _ threshold: Double) -> Date? {
        for (a, b) in zip(points, points.dropFirst()) where b.1 >= threshold {
            if a.1 >= threshold { return a.0 }
            let f = (threshold - a.1) / (b.1 - a.1)
            return a.0.addingTimeInterval(b.0.timeIntervalSince(a.0) * f)
        }
        return points.count == 1 && points[0].1 >= threshold ? points[0].0 : nil
    }

    /// Valeur interpolée d'une série croissante en dates.
    static func value(_ points: [Point], at date: Date) -> Double {
        guard let next = points.firstIndex(where: { $0.date >= date }) else { return points.last?.value ?? 0 }
        guard next > 0 else { return points[0].value }
        let a = points[next - 1], b = points[next]
        let span = b.date.timeIntervalSince(a.date)
        return span <= 0 ? b.value : a.value + (b.value - a.value) * date.timeIntervalSince(a.date) / span
    }

    /// Prévision de l'horizon en cours. `nil` quand l'historique fait moins de 3 jours : pas de rythme à prolonger.
    /// `detail` ajoute le rejeu à 7 jours et la convergence (plus coûteux, réservé à l'onglet Prévision).
    static func make(_ input: ForecastInput, horizon: ForecastHorizon, sims: Int = 2_000, detail: Bool = true) -> UsageForecast? {
        let cal = input.calendar
        let today = input.today
        precondition(input.days.last?.date == cal.startOfDay(for: input.now), "ForecastInput : le dernier jour doit être aujourd'hui")
        guard let model = ForecastModel(input: input, before: today) else { return nil }
        let shape = DayShape(input.hourShape)
        let interval = horizon.interval(containing: input.now, calendar: cal)
        let now = input.now
        let steps = boundaries(interval, hourly: horizon.hourly, calendar: cal)

        // Réel : coût cumulé à chaque pas écoulé, puis à maintenant.
        func cumulative(to t: Date) -> Double {
            if horizon.hourly {
                // Heures commencées avant `t` : l'heure en cours compte ce qui est déjà dépensé.
                var sum = 0.0, h = interval.start
                while h < t && h <= input.currentHour {
                    sum += input.hourCost(h)
                    h = cal.date(byAdding: .hour, value: 1, to: h)!
                }
                return sum
            }
            var sum = 0.0, d = interval.start
            while d < t, let i = input.dayIndex(d) {
                sum += input.days[i].cost
                d = cal.date(byAdding: .day, value: 1, to: d)!
            }
            return sum
        }
        let past = steps.filter { $0 < now }
        var actual = past.map { Point(date: $0, value: cumulative(to: $0)) }
        actual.append(Point(date: now, value: horizon.hourly ? cumulative(to: now) : cumulative(to: interval.end)))
        let actualNow = actual.last!.value

        // Cône : tirages du coût à venir, de maintenant à chaque pas restant.
        let ahead = [now] + steps.filter { $0 > now }
        let sim = Simulator(model: model, shape: shape, start: now, points: ahead, calendar: cal)
        let draws = sim.simulate(sims, seed: 0x5EED)
        let mean = sim.expected
        let cone = ahead.indices.map { Band(date: ahead[$0], sorted: draws[$0], offset: actualNow, mean: mean[$0]) }

        // Plan : ce que le modèle du premier jour attendait, sur tout l'horizon.
        let startIndex = input.dayIndex(interval.start) ?? 0
        let planModel = ForecastModel(input: input, before: startIndex)
        let plan = planModel.map { m in
            let pts = (steps + [now]).sorted()
            let e = Simulator(model: m, shape: shape, start: interval.start, points: pts, calendar: cal).expected
            return zip(pts, e).map { Point(date: $0, value: $1) }
        }

        // Horizon précédent, recalé pas pour pas.
        let prior = horizon.previous(interval, calendar: cal)
        var previous: [Point]?
        if let first = input.firstDay, let pi = input.dayIndex(prior.start), first <= pi {
            let priorSteps = boundaries(prior, hourly: horizon.hourly, calendar: cal)
            var sum = 0.0
            var pts = [Point(date: steps[0], value: 0)]
            for k in 1..<min(priorSteps.count, steps.count) {
                if horizon.hourly {
                    sum += input.hourCost(priorSteps[k - 1])
                } else if let i = input.dayIndex(priorSteps[k - 1]) {
                    sum += input.days[i].cost
                }
                pts.append(Point(date: steps[k], value: sum))
            }
            previous = pts
        }

        var convergence: [Band] = []
        var checks: [Check] = []
        var accuracy: Accuracy?
        if detail {
            // Convergence : à chaque pas écoulé, la fin prévue avec ce qu'on savait alors.
            for (i, t) in (past + [now]).enumerated() {
                guard let dayIdx = input.dayIndex(t), let m = ForecastModel(input: input, before: dayIdx) else { continue }
                let s = Simulator(model: m, shape: shape, start: t, points: [interval.end], calendar: cal)
                let known = t == now ? actualNow : cumulative(to: t)
                convergence.append(Band(date: t, sorted: s.simulate(500, seed: 0xC0DE &+ UInt64(i))[0], offset: known, mean: s.expected[0]))
            }

            // Rejeu à 7 jours sur les 8 dernières semaines : uniquement des fenêtres entièrement écoulées.
            let lastStart = today - checkDays
            if let first = input.firstDay, lastStart >= first + ForecastModel.minimumDays {
                for k in max(first + ForecastModel.minimumDays, lastStart - 55)...lastStart {
                    guard let m = ForecastModel(input: input, before: k) else { continue }
                    let start = input.days[k].date, endDate = input.days[k + checkDays].date
                    let s = Simulator(model: m, shape: shape, start: start, points: [endDate], calendar: cal)
                    let sorted = s.simulate(500, seed: 0xBAC0 &+ UInt64(k))[0]
                    let real = input.days[k..<(k + checkDays)].reduce(0) { $0 + $1.cost }
                    checks.append(Check(date: endDate, predicted: s.expected[0], low: quantile(sorted, 0.1), high: quantile(sorted, 0.9), actual: real))
                }
                let real = checks.reduce(0) { $0 + $1.actual }
                if !checks.isEmpty, real > 0 {
                    accuracy = Accuracy(error: checks.reduce(0) { $0 + abs($1.predicted - $1.actual) } / real,
                                        coverage: Double(checks.filter(\.covered).count) / Double(checks.count),
                                        bias: checks.reduce(0) { $0 + $1.predicted - $1.actual } / real,
                                        count: checks.count)
                }
            }
        }

        return UsageForecast(horizon: horizon, interval: interval, now: now, actual: actual, plan: plan, previous: previous,
                             cone: cone, endSamples: draws.last!.map { $0 + actualNow }, rate: model.rate, planRate: planModel?.rate,
                             convergence: convergence, checks: checks, accuracy: accuracy)
    }

    /// Bornes des pas de l'horizon, début et fin compris.
    static func boundaries(_ interval: DateInterval, hourly: Bool, calendar: Calendar) -> [Date] {
        var out = [interval.start], t = interval.start
        while t < interval.end {
            t = calendar.date(byAdding: hourly ? .hour : .day, value: 1, to: t)!
            out.append(min(t, interval.end))
        }
        return out
    }

    /// Coût attendu entre maintenant et `end` au rythme pondéré (légende du popover et du widget).
    static func expectedCost(_ input: ForecastInput, until end: Date) -> Double? {
        guard let model = ForecastModel(input: input, before: input.today) else { return nil }
        return Simulator(model: model, shape: DayShape(input.hourShape), start: input.now, points: [end], calendar: input.calendar).expected[0]
    }
}

// MARK: Budget

struct BudgetStatus: Sendable {
    let amount: Double
    let remaining: Double
    /// Dépense possible par jour d'ici la fin sans dépasser ; `nil` une fois dépassé.
    let perDay: Double?
    let crossing: UsageForecast.Crossing
    let probability: Double

    var level: UsageQuota.Gauge.Level {
        if case .already = crossing { return .critical }
        if case .projected = crossing { return .critical }
        return probability >= 0.25 ? .warning : .normal
    }
}

extension UsageForecast {
    func budget(monthly: Double) -> BudgetStatus {
        let amount = horizon.budget(monthly: monthly, interval: interval)
        let remaining = amount - actualNow
        let days = interval.end.timeIntervalSince(now) / 86_400
        return BudgetStatus(amount: amount, remaining: remaining, perDay: remaining > 0 && days > 0 ? remaining / days : nil,
                            crossing: crossing(amount), probability: probability(above: amount))
    }
}

// MARK: Quota

/// Projection d'une fenêtre de quota jusqu'à son reset. Le relevé n'a pas d'historique : la part consommée
/// est recalée sur le coût de la fenêtre (part par dollar), puis prolongée au rythme du modèle.
struct QuotaForecast: Identifiable, Sendable {
    let span: UsageQuota.Gauge.Span
    let used: Double
    let resetsAt: Date
    /// Part reconstruite depuis le début de la fenêtre (part par dollar × coût cumulé).
    let past: [UsageForecast.Point]
    /// De maintenant au reset, en part du quota (1 = 100 %).
    let cone: [UsageForecast.Band]
    /// Probabilité d'atteindre 100 % avant le reset.
    let probability: Double
    /// 100 % atteint, selon la médiane.
    let crossing: Date?
    /// `false` : trop peu de coût dans la fenêtre pour caler la part par dollar, prolongation linéaire dans le temps.
    let calibrated: Bool
    var id: UsageQuota.Gauge.Span { span }
    var atReset: UsageForecast.Band { cone.last! }

    var level: UsageQuota.Gauge.Level {
        if used >= 0.9 || crossing != nil { return .critical }
        return probability >= 0.25 || used >= 0.75 ? .warning : .normal
    }

    static func make(_ gauge: UsageQuota.Gauge, input: ForecastInput, sims: Int = 1_000) -> QuotaForecast? {
        guard let reset = gauge.resetsAt, reset > input.now else { return nil }
        let cal = input.calendar
        let now = input.now
        let windowStart = reset.addingTimeInterval(-gauge.span.duration)
        var hours: [Date] = []
        var h = cal.dateInterval(of: .hour, for: windowStart)!.start
        while h <= input.currentHour { hours.append(h); h = cal.date(byAdding: .hour, value: 1, to: h)! }
        let windowCost = hours.reduce(0) { $0 + input.hourCost($1) }

        var ahead = [now]
        var t = cal.date(byAdding: .hour, value: 1, to: input.currentHour)!
        while t < reset { ahead.append(t); t = cal.date(byAdding: .hour, value: 1, to: t)! }
        ahead.append(reset)

        if windowCost >= 0.5, let model = ForecastModel(input: input, before: input.today) {
            let perDollar = gauge.used / windowCost
            var sum = 0.0
            var past = [UsageForecast.Point(date: windowStart, value: 0)]
            for hour in hours {
                sum += input.hourCost(hour)
                past.append(.init(date: min(cal.date(byAdding: .hour, value: 1, to: hour)!, now), value: sum * perDollar))
            }
            let sim = Simulator(model: model, shape: DayShape(input.hourShape), start: now, points: ahead, calendar: cal)
            let draws = sim.simulate(sims, seed: 0x0_0A7A)
            let mean = sim.expected
            let cone = ahead.indices.map { i in
                UsageForecast.Band(date: ahead[i], sorted: draws[i].map { $0 * perDollar }, offset: gauge.used, mean: mean[i] * perDollar)
            }
            let over = draws.last!.filter { gauge.used + $0 * perDollar >= 1 }.count
            return QuotaForecast(span: gauge.span, used: gauge.used, resetsAt: reset, past: past, cone: cone,
                                 probability: gauge.used >= 1 ? 1 : Double(over) / Double(sims),
                                 crossing: UsageForecast.firstCrossing(cone.map { ($0.date, $0.median) }, 1), calibrated: true)
        }

        // Trop peu de dépense dans la fenêtre : la part avance au rythme observé depuis le début de la fenêtre.
        let elapsed = max(now.timeIntervalSince(windowStart), 60)
        let perSecond = gauge.used / elapsed
        let line = ahead.map { d -> UsageForecast.Band in
            let v = gauge.used + perSecond * d.timeIntervalSince(now)
            return UsageForecast.Band(date: d, sorted: [v], mean: v)
        }
        let crossing = UsageForecast.firstCrossing(line.map { ($0.date, $0.median) }, 1)
        return QuotaForecast(span: gauge.span, used: gauge.used, resetsAt: reset,
                             past: [.init(date: windowStart, value: 0), .init(date: now, value: gauge.used)],
                             cone: line, probability: crossing == nil ? 0 : 1, crossing: crossing, calibrated: false)
    }
}

// MARK: Alertes

/// Un dépassement projeté à signaler : une notification par clé (période budgétaire, fenêtre de quota).
struct ForecastAlert: Sendable, Equatable {
    let key: String
    let level: UsageQuota.Gauge.Level
    let title: String
    let body: String

    /// Budget sur le mois calendaire, quotas jusqu'à leur reset. Seuls les niveaux critiques notifient ;
    /// le niveau le plus haut teinte la barre des menus.
    static func evaluate(month: UsageForecast?, monthlyBudget: Double?, quotas: [QuotaForecast], calendar: Calendar) -> [ForecastAlert] {
        var out: [ForecastAlert] = []
        if let f = month, let b = monthlyBudget, b > 0 {
            let s = f.budget(monthly: b)
            let key = "budget-\(calendar.component(.year, from: f.interval.start))-\(calendar.component(.month, from: f.interval.start))"
            switch s.crossing {
            case .already(let d):
                out.append(.init(key: key, level: .critical, title: String(localized: "Budget mensuel dépassé"),
                                 body: String(localized: "\(Fmt.money(f.actualNow)) dépensés sur \(Fmt.money(s.amount)), depuis le \(d.formatted(.dateTime.day().month()))")))
            case .projected(let d):
                out.append(.init(key: key, level: .critical, title: String(localized: "Budget mensuel : dépassement projeté"),
                                 body: String(localized: "≈ \(Fmt.money(f.end.median)) en fin de mois pour \(Fmt.money(s.amount)) ; dépassé vers le \(d.formatted(.dateTime.day().month()))")))
            case .none where s.level == .warning:
                out.append(.init(key: key, level: .warning, title: "", body: ""))
            case .none:
                break
            }
        }
        for q in quotas where q.level != .normal {
            let name = q.span == .fiveHour ? String(localized: "Quota 5 h") : String(localized: "Quota 7 j")
            let key = "quota-\(q.span == .fiveHour ? "5h" : "7d")-\(Int(q.resetsAt.timeIntervalSince1970))"
            if let c = q.crossing {
                out.append(.init(key: key, level: .critical, title: String(localized: "\(name) : 100 % avant le reset"),
                                 body: String(localized: "Au rythme actuel, atteint vers \(c.formatted(.dateTime.weekday().hour().minute())) ; reset \(q.resetsAt.formatted(.dateTime.weekday().hour().minute()))")))
            } else {
                out.append(.init(key: key, level: q.level, title: "", body: ""))
            }
        }
        return out
    }

    /// Ce qui reste à notifier : les alertes critiques dont la clé n'a pas encore été envoyée, et la liste des
    /// clés envoyées mise à jour (les `memory` plus récentes seulement).
    static func unsent(_ alerts: [ForecastAlert], sent: [String], memory: Int = 40) -> (fresh: [ForecastAlert], sent: [String]) {
        let fresh = alerts.filter { $0.level == .critical && !sent.contains($0.key) }
        return (fresh, Array((sent + fresh.map(\.key)).suffix(memory)))
    }
}
