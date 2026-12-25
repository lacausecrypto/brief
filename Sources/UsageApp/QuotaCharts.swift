import Charts
import SwiftUI

// MARK: Quota semaine par semaine

/// Le quota monte vers 100 % puis retombe à zéro au reset. Aires : modèles, après périmètre et filtres ; l'aire pâle
/// au-dessus est le reste (projets exclus, filtrés ou sans transcript).
/// Trait : tout l'usage, plein jusqu'au dernier relevé, pointillé ensuite.
struct WeeklyQuotaChart: View {
    private struct Slice: Identifiable {
        let week: QuotaHistory.Week
        let points: [QuotaUsage.Point]
        let families: [String]
        var id: Date { week.start }
        /// Niveau atteint à la date du dernier relevé : jointure des traits plein et pointillé.
        var split: (date: Date, value: Double)? {
            week.lastReading.map { ($0, week.used - week.estimated) }
        }

        func bounds(_ family: String, _ p: QuotaUsage.Point) -> (low: Double, high: Double) {
            let low = families.prefix { $0 != family }.reduce(0) { $0 + (p.byModel[$1] ?? 0) }
            return (low, low + (p.byModel[family] ?? 0))
        }

        static func rest(_ p: QuotaUsage.Point) -> Double { max(p.total - p.byModel.values.reduce(0, +), 0) }
    }

    private let slices: [Slice]
    private let now: Date
    private let hover: ChartHover
    @Environment(\.colorScheme) private var scheme

    init(usage: QuotaUsage, period: UsagePeriod, now: Date, hover: ChartHover) {
        self.hover = hover
        let weeks = usage.history.weeks
        // L'historique peut commencer après le début de la période : pas de semaines vides à gauche.
        let first = weeks.firstIndex { $0.used >= 0.01 } ?? weeks.endIndex - 1
        let shown = weeks.indices.suffix(max(4, period.days / 7 + 2)).filter { $0 >= first }
        // Un point toutes les 6 h ; un par jour au-delà de 6 semaines, pour rester sous ~700 marques.
        let step = shown.count <= 6 ? 6 : 24
        slices = shown.map { i in
            let points = usage.cumulative(week: i, step: step, now: now)
            return Slice(week: weeks[i], points: points, families: UsagePalette.sorted(Array((points.last?.byModel ?? [:]).keys)))
        }
        self.now = now
    }

    static func caption(_ u: QuotaUsage) -> String {
        var parts: [String] = []
        if let w = u.history.weeks.last {
            parts.append(String(localized: "\(w.isEstimated ? "≈ " : "")\(Fmt.percent(w.used)) cette semaine, reset \(w.end.formatted(.dateTime.weekday().hour().minute()))"))
        }
        if let c = u.history.pointCost {
            parts.append(String(localized: "1 % ≈ \(Fmt.money(c.lowerBound)) à \(Fmt.money(c.upperBound))"))
        }
        parts.append(String(localized: "points : relevés · pointillé : estimé"))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let start = slices.first?.week.start ?? now, end = slices.last?.week.end ?? now
        let hovered = hover.date?.wrappedValue.map { min(max($0, start), now) }
        Chart {
            ForEach(slices) { s in areas(s) }
            ForEach(slices) { s in total(s) }
            RuleMark(y: .value("Plafond", 1.0))
                .foregroundStyle(UsagePalette.critical.opacity(0.8))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            if let t = hovered, let s = slices.last(where: { $0.week.contains(t) }) {
                RuleMark(x: .value("Date", t))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { if hover.showsTooltip { tooltip(s, t) } }
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...1.16)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 0.25, 0.5, 0.75, 1]) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.percent(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            // Une graduation par reset ; au-delà de 8 semaines, un libellé sur deux ou plus.
            AxisMarks(values: slices.enumerated().filter { $0.offset % (slices.count / 9 + 1) == 0 }.map(\.element.week.start)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.12))
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.system(size: 8.5))
            }
        }
        .modifier(SelectionModifier(selection: hover.date))
    }

    @ChartContentBuilder
    private func areas(_ s: Slice) -> some ChartContent {
        ForEach(s.families, id: \.self) { family in
            ForEach(s.points, id: \.date) { p in
                let b = s.bounds(family, p)
                AreaMark(x: .value("Date", p.date), yStart: .value("Bas", b.low), yEnd: .value("Haut", b.high),
                         series: .value("Série", "\(family) \(s.week.start.timeIntervalSince1970)"))
                    .foregroundStyle(UsagePalette.color(family, scheme).opacity(0.45))
            }
        }
        if s.points.contains(where: { Slice.rest($0) >= 0.005 }) {
            ForEach(s.points, id: \.date) { p in
                AreaMark(x: .value("Date", p.date), yStart: .value("Bas", p.total - Slice.rest(p)), yEnd: .value("Haut", p.total),
                         series: .value("Série", "Reste \(s.week.start.timeIntervalSince1970)"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.09))
            }
        }
    }

    @ChartContentBuilder
    private func total(_ s: Slice) -> some ChartContent {
        let id = s.week.start.timeIntervalSince1970
        let split = s.split
        let measured = split.map { x in s.points.filter { $0.date < x.date }.map { ($0.date, min($0.total, x.value)) } + [(x.date, x.value)] } ?? []
        let guessed = (split.map { [($0.date, $0.value)] } ?? [])
            + s.points.filter { p in split.map { p.date > $0.date } ?? true }.map { ($0.date, max($0.total, split?.value ?? 0)) }
        ForEach(measured, id: \.0) { p in
            LineMark(x: .value("Date", p.0), y: .value("Part", p.1), series: .value("Série", "Relevé \(id)"))
                .foregroundStyle(UsagePalette.ink)
                .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        ForEach(guessed, id: \.0) { p in
            LineMark(x: .value("Date", p.0), y: .value("Part", p.1), series: .value("Série", "Estimé \(id)"))
                .foregroundStyle(UsagePalette.ink.opacity(0.85))
                .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
        }
        ForEach(s.week.readings, id: \.date) { r in
            PointMark(x: .value("Date", r.date), y: .value("Part", r.used)).foregroundStyle(UsagePalette.ink).symbolSize(14)
        }
        if let last = s.points.last, s.week.used > 0 {
            // La chute au reset, puis le niveau atteint, à gauche du sommet.
            if s.week.end <= now {
                RuleMark(x: .value("Date", s.week.end), yStart: .value("Bas", 0), yEnd: .value("Haut", s.week.used))
                    .foregroundStyle(UsagePalette.ink.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            PointMark(x: .value("Date", last.date), y: .value("Part", s.week.used))
                .foregroundStyle(.clear)
                .annotation(position: .topLeading, spacing: 1) {
                    if slices.count <= 16 {
                        Text(verbatim: (s.week.isEstimated ? "≈ " : "") + Fmt.percent(s.week.used))
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                }
        }
    }

    private func tooltip(_ s: Slice, _ t: Date) -> some View {
        let p = s.points.last { $0.date <= t } ?? s.points[0]
        let guessed = s.week.isEstimated && s.week.lastReading.map { p.date > $0 } ?? true
        return ChartTooltip(
            title: p.date.formatted(.dateTime.weekday().day().month().hour()),
            rows: [.init(color: UsagePalette.ink, label: String(localized: "Tout l'usage"),
                         value: (guessed ? "≈ " : "") + Fmt.finePercent(p.total), dashed: guessed)]
                + s.families.filter { (p.byModel[$0] ?? 0) > 0 }.map {
                    .init(color: UsagePalette.color($0, scheme), label: $0, value: Fmt.finePercent(p.byModel[$0] ?? 0))
                }
                + (Slice.rest(p) >= 0.005 ? [.init(color: UsagePalette.ink.opacity(0.2), label: String(localized: "Exclus ou filtrés"),
                                                   value: Fmt.finePercent(Slice.rest(p)))] : []),
            footer: [String(localized: "Semaine : \(s.week.isEstimated ? "≈ " : "")\(Fmt.percent(s.week.used)) · reset \(s.week.end.formatted(.dateTime.weekday().day().month().hour()))")]
        )
    }
}

// MARK: Tous les projets, semaine par semaine

/// Une ligne par projet, même minime ; une colonne par semaine de quota. Teinte : part du quota de la semaine.
struct QuotaMatrix: View {
    let usage: QuotaUsage
    var selected: String?
    var onSelectProject: ((String) -> Void)?

    private enum Sort: Equatable { case name, cost, week(Int) }
    /// `nil` : la semaine en cours, puis le coût.
    @State private var sort: Sort?
    @State private var hovered: String?

    /// Les 12 dernières semaines où le quota a servi.
    private var shown: [Int] {
        Array(usage.history.weeks.indices.filter { usage.history.weeks[$0].used >= 0.0005 || $0 == usage.history.weeks.count - 1 }.suffix(12))
    }

    var body: some View {
        let weeks = usage.history.weeks
        let shown = self.shown
        let key = sort ?? .week(weeks.count - 1)
        let rows = sorted(key)
        let peak = max(rows.flatMap { p in shown.map { p.weeks[$0] } }.max() ?? 0, 0.0001)
        let excluded = usage.excluded
        let rest = weeks.indices.map { i in max(weeks[i].used - usage.projects.reduce(0) { $0 + $1.weeks[i] } - excluded.weeks[i], 0) }
        VStack(spacing: 0) {
            line {
                header(Text("Projet"), .name, key).frame(maxWidth: .infinity, alignment: .leading)
            } cost: {
                header(Text("Coût"), .cost, key)
            } week: { i in
                header(Text(weeks[i].start, format: .dateTime.day().month(.abbreviated)), .week(i), key)
                    .help(String(localized: "Semaine du \(weeks[i].start.formatted(.dateTime.day().month().hour())) au \(weeks[i].end.formatted(.dateTime.day().month().hour()))"))
            }
            .font(.system(size: 8.5, weight: .semibold)).textCase(.uppercase)
            .padding(.bottom, 3)
            line {
                Text("Tout l'usage").frame(maxWidth: .infinity, alignment: .leading)
            } cost: {
                Text(Fmt.money(usage.projects.reduce(excluded.cost) { $0 + $1.cost }))
            } week: { i in
                Text(verbatim: (weeks[i].isEstimated ? "≈ " : "") + Fmt.finePercent(weeks[i].used))
            }
            .font(.system(size: 10, weight: .semibold)).monospacedDigit().padding(.vertical, 3)
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5).padding(.vertical, 2)
            LazyVStack(spacing: 0) {
                ForEach(rows) { p in
                    line {
                        Text(p.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } cost: {
                        Text(Fmt.money(p.cost)).foregroundStyle(.secondary)
                    } week: { i in
                        let v = p.weeks[i]
                        Text(Fmt.finePercent(v))
                            .foregroundStyle(v > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(UsagePalette.ink.opacity(v > 0 ? 0.03 + 0.25 * (v / peak).squareRoot() : 0), in: .rect(cornerRadius: 4))
                    }
                    .font(.system(size: 10)).monospacedDigit()
                    .padding(.vertical, 1)
                    .background(hovered == p.name || selected == p.name ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                    .onHover { inside in hovered = inside ? p.name : (hovered == p.name ? nil : hovered) }
                    .onTapGesture { onSelectProject?(p.name) }
                }
            }
            if excluded.cost > 0 {
                line {
                    Text("Projets exclus").frame(maxWidth: .infinity, alignment: .leading)
                } cost: {
                    Text(Fmt.money(excluded.cost))
                } week: { i in
                    Text(Fmt.finePercent(excluded.weeks[i])).padding(.trailing, 5)
                }
                .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().padding(.vertical, 3)
                .help("Exclus de l'analyse par le réglage usage.excludedProjects, mais décomptés du quota.")
            }
            if shown.contains(where: { rest[$0] >= 0.005 }) {
                line {
                    Text("Hors de ce tableau").frame(maxWidth: .infinity, alignment: .leading)
                } cost: {
                    Text(verbatim: "")
                } week: { i in
                    Text(Fmt.finePercent(rest[i])).padding(.trailing, 5)
                }
                .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().padding(.vertical, 3)
                .help("Usage sans transcript sur ce Mac (claude.ai, autre machine), ou hors du périmètre et du modèle choisis.")
            }
        }
    }

    private func sorted(_ key: Sort) -> [QuotaUsage.ProjectWeeks] {
        // `usage.projects` arrive trié par coût : l'indice départage les égalités.
        switch key {
        case .cost: usage.projects
        case .name: usage.projects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .week(let w):
            usage.projects.enumerated().sorted { a, b in
                a.element.weeks[w] == b.element.weeks[w] ? a.offset < b.offset : a.element.weeks[w] > b.element.weeks[w]
            }.map(\.element)
        }
    }

    private func header(_ text: Text, _ s: Sort, _ current: Sort) -> some View {
        Button { sort = s } label: {
            HStack(spacing: 2) {
                text.lineLimit(1)
                if s == current { Image(systemName: s == .name ? "chevron.up" : "chevron.down").font(.system(size: 6.5, weight: .bold)) }
            }
            .foregroundStyle(s == current ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func line<N: View, C: View, W: View>(@ViewBuilder name: () -> N, @ViewBuilder cost: () -> C,
                                                 @ViewBuilder week: @escaping (Int) -> W) -> some View {
        HStack(spacing: 4) {
            name()
            cost().frame(width: 62, alignment: .trailing)
            ForEach(shown, id: \.self) { i in
                week(i).frame(width: 60, alignment: .trailing)
            }
        }
        .padding(.horizontal, 6)
    }
}
