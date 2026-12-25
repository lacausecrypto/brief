import Charts
import SwiftUI

// Graphes propres à la fenêtre Analyse (le widget n'en a pas la place).

// MARK: Bandeau d'indicateurs

/// Huit chiffres sur une ligne, séparés par des filets : la période lue avant les graphes.
struct AnalysisKPIBand: View {
    let report: UsageReport

    var body: some View {
        let r = report
        HStack(spacing: 0) {
            KPI(label: "Coût \(r.period.label)", value: Fmt.money(r.cost), detail: Fmt.delta(r.cost, r.previousCost))
            rule
            KPI(label: "Rythme récent", value: String(localized: "\(Fmt.money(r.recentDailyRate)) / j"),
                detail: String(localized: "≈ \(Fmt.money(r.recentDailyRate * 30)) sur 30 j"))
            rule
            KPI(label: "Aujourd'hui", value: Fmt.money(r.todayCost), detail: String(localized: "moy. 7 j \(Fmt.money(r.dailyAverage))"))
            rule
            KPI(label: "Sessions", value: r.countedSessions.count.formatted(), detail: String(localized: "médiane \(Fmt.money(r.medianSessionCost))"))
            rule
            KPI(label: "Appels", value: r.calls.formatted(.number), detail: String(localized: "\(Fmt.percent(r.subCallShare)) subagents"))
            rule
            KPI(label: "Contexte / appel", value: Fmt.tokens(r.avgContext), detail: String(localized: "pic \(Fmt.tokens(r.peakContext))"))
            rule
            KPI(label: "Cache lu", value: Fmt.percent(r.cacheShare), detail: String(localized: "\(Fmt.signedMoney(r.cacheNet)) évités"))
            rule
            KPI(label: "Prix effectif", value: String(localized: "\(Fmt.money(r.pricePerMTok)) / Mtok"),
                detail: String(localized: "\(Fmt.tokens(r.totalTokens)) tokens"))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: Theme.inner))
    }

    private var rule: some View {
        Rectangle().fill(.primary.opacity(0.1)).frame(width: 0.5, height: 30).padding(.horizontal, 8)
    }
}

/// Quota 5 h / 7 j dans l'en-tête de la fenêtre.
struct QuotaInline: View {
    let report: UsageReport

    var body: some View {
        let gauges = report.quota?.gauges(now: report.now) ?? []
        if !gauges.isEmpty {
            HStack(spacing: 12) {
                ForEach(gauges) { QuotaRow(gauge: $0, prefixed: true, reset: .short, size: 10).frame(width: 168) }
            }
        }
    }
}

// MARK: Répartition (anneaux)

/// Où va l'argent : anneau extérieur par modèle, anneau intérieur par type de token, total au centre.
struct ShareRings: View {
    let report: UsageReport
    /// Colonne étroite (popover) : les montants seuls, la part se lit sur l'anneau.
    var compact = false
    @Environment(\.colorScheme) private var scheme

    private struct Slice: Identifiable {
        let id: String
        let label: String
        let value: Double
        let color: Color
    }

    private var models: [Slice] {
        UsagePalette.sorted(report.models).compactMap { m in
            let v = report.buckets.reduce(0) { $0 + ($1.costByModel[m] ?? 0) }
            return v > 0 ? Slice(id: m, label: m, value: v, color: UsagePalette.color(m, scheme)) : nil
        }
    }

    private var kinds: [Slice] {
        TokenKind.allCases.compactMap { k in
            let v = report.costByKind[k] ?? 0
            return v > 0 ? Slice(id: k.rawValue, label: k.label, value: v, color: UsagePalette.kind(k, scheme)) : nil
        }
    }

    var body: some View {
        let m = models, k = kinds
        HStack(spacing: 10) {
            ZStack {
                ring(m, inner: 0.8, outer: 1)
                ring(k, inner: 0.56, outer: 0.74)
                VStack(spacing: 0) {
                    Text(Fmt.money(report.cost)).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("payés").font(.system(size: 8.5)).foregroundStyle(.secondary)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 6) {
                legend("Modèles", m)
                legend("Types de tokens", k)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func ring(_ slices: [Slice], inner: CGFloat, outer: CGFloat) -> some View {
        Chart(slices) { s in
            SectorMark(angle: .value("Coût", s.value), innerRadius: .ratio(inner), outerRadius: .ratio(outer), angularInset: 1)
                .foregroundStyle(s.color)
                .cornerRadius(2)
        }
        .chartLegend(.hidden)
    }

    private func legend(_ title: LocalizedStringKey, _ slices: [Slice]) -> some View {
        let total = max(report.cost, 0.0001)
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.tertiary).textCase(.uppercase)
            ForEach(slices) { s in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(s.color).frame(width: 7, height: 7)
                    Text(s.label).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 2)
                    if !compact { Text(Fmt.percent(s.value / total)).foregroundStyle(.secondary).monospacedDigit() }
                    Text(Fmt.money(s.value)).monospacedDigit().frame(width: 42, alignment: .trailing)
                }
                .font(.system(size: 9))
            }
        }
    }
}

// MARK: Tendance sur 26 semaines

/// Coût par semaine sur tout le calendrier, et la moyenne glissante sur 4 semaines complètes.
/// Les semaines hors de la période choisie sont plus pâles : on voit où la période se place.
struct WeeklyTrend: View {
    let report: UsageReport
    @State private var selection: Date?

    var body: some View {
        let weeks = report.trendWeeks()
        let avg = report.rollingWeekly()
        let hovered = selection.flatMap { d in weeks.last { $0.start <= d } }
        Chart {
            ForEach(weeks) { w in
                let width = w.end.timeIntervalSince(w.start)
                let inPeriod = w.end > report.seriesStart && w.start < report.seriesEnd
                RectangleMark(xStart: .value("Début", w.start.addingTimeInterval(width * 0.1)),
                              xEnd: .value("Fin", w.start.addingTimeInterval(width * 0.9)),
                              yStart: .value("Bas", 0), yEnd: .value("Coût", w.cost))
                    .foregroundStyle(UsagePalette.ink.opacity((inPeriod ? 0.5 : 0.22) * (hovered == nil || hovered?.start == w.start ? 1 : 0.55)))
                    .cornerRadius(2)
            }
            ForEach(avg, id: \.start) { p in
                LineMark(x: .value("Semaine", p.start.addingTimeInterval(3.5 * 86_400)), y: .value("Moyenne", p.value))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            if let w = hovered {
                RuleMark(x: .value("Semaine", w.start.addingTimeInterval(3.5 * 86_400)))
                    .foregroundStyle(.clear)
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { tooltip(w, weeks, avg) }
            }
        }
        .chartXScale(domain: (weeks.first?.start ?? report.now)...(weeks.last?.end ?? report.now))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.axisMoney(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: weeks.count > 12 ? .stride(by: .month) : .stride(by: .weekOfYear, count: 2)) { _ in
                AxisValueLabel(format: weeks.count > 12 ? .dateTime.month(.abbreviated) : .dateTime.day().month(.abbreviated))
                    .font(.system(size: 8.5))
            }
        }
        .chartXSelection(value: $selection)
    }

    private func tooltip(_ w: UsageReport.WeekStat, _ weeks: [UsageReport.WeekStat], _ avg: [(start: Date, value: Double)]) -> some View {
        var rows: [ChartTooltip.Row] = [
            .init(color: UsagePalette.ink.opacity(0.5), label: String(localized: "Coût"), value: Fmt.money(w.cost)),
            .init(label: String(localized: "Jours actifs"), value: "\(w.activeDays) / 7"),
            .init(label: String(localized: "Appels"), value: w.calls.formatted()),
        ]
        if let a = avg.first(where: { $0.start == w.start }) {
            rows.append(.init(color: UsagePalette.ink, label: String(localized: "Moyenne 4 sem."), value: Fmt.money(a.value)))
        }
        if let i = weeks.firstIndex(where: { $0.start == w.start }), i > 0 {
            rows.append(.init(label: String(localized: "vs semaine précédente"), value: Fmt.delta(w.cost, weeks[i - 1].cost)))
        }
        return ChartTooltip(title: String(localized: "Semaine du \(w.start.formatted(.dateTime.day().month()))"), rows: rows,
                            footer: w.partial ? [String(localized: "Semaine en cours")] : [], width: 196)
    }
}

// MARK: Rythme (horloge 24 h, jours de semaine)

/// Coût de la période par heure locale (horloge radiale) et par jour de semaine.
struct RhythmView: View {
    let report: UsageReport

    var body: some View {
        HStack(spacing: 18) {
            HourClock(report: report).aspectRatio(1, contentMode: .fit)
            WeekdayBars(report: report).frame(maxWidth: 132)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct HourClock: View {
    let report: UsageReport
    @State private var hoverPoint: CGPoint?

    private struct Geometry {
        let center: CGPoint
        let inner: CGFloat
        let outer: CGFloat

        init(_ size: CGSize) {
            center = CGPoint(x: size.width / 2, y: size.height / 2)
            outer = min(size.width, size.height) / 2 - 9
            inner = outer * 0.44
        }

        /// 0 h en haut, sens horaire.
        func angle(_ hour: Double) -> Angle { .radians(-Double.pi / 2 + hour * 2 * .pi / 24) }

        func hour(at p: CGPoint) -> Int? {
            let dx = p.x - center.x, dy = p.y - center.y
            let d = hypot(dx, dy)
            guard d >= inner * 0.7, d <= outer + 6 else { return nil }
            var a = atan2(dy, dx) + .pi / 2
            if a < 0 { a += 2 * .pi }
            return min(Int(a / (2 * .pi / 24)), 23)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let g = Geometry(geo.size)
            let values = report.hourProfile
            let peak = max(values.max() ?? 0, 0.0001)
            let hovered = hoverPoint.flatMap(g.hour(at:))
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for h in 0..<24 {
                        let v = values[h]
                        let ratio = v / peak
                        let a0 = g.angle(Double(h) + 0.06), a1 = g.angle(Double(h) + 0.94)
                        ctx.fill(sector(g, a0, a1, g.outer), with: .color(.primary.opacity(0.05)))
                        guard v > 0 else { continue }
                        let r = g.inner + (g.outer - g.inner) * max(ratio.squareRoot(), 0.08)
                        let lit = hovered == nil || hovered == h
                        ctx.fill(sector(g, a0, a1, r), with: .color(UsagePalette.ink.opacity(lit ? 0.3 + 0.65 * ratio : 0.15)))
                    }
                    for h in [0, 6, 12, 18] {
                        let a = g.angle(Double(h)).radians
                        let p = CGPoint(x: g.center.x + cos(a) * (g.outer + 6), y: g.center.y + sin(a) * (g.outer + 6))
                        ctx.draw(Text(verbatim: "\(h)").font(.system(size: 7.5)).foregroundStyle(.tertiary), at: p)
                    }
                    if let top = report.peakHour {
                        ctx.draw(Text(verbatim: "\(top) h").font(.system(size: 10, weight: .semibold, design: .rounded)),
                                 at: CGPoint(x: g.center.x, y: g.center.y - 3))
                        ctx.draw(Text("pic").font(.system(size: 7)).foregroundStyle(.secondary),
                                 at: CGPoint(x: g.center.x, y: g.center.y + 7))
                    }
                }
                HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 168) {
                    if let h = hovered {
                        ChartTooltip(title: String(localized: "\(h) h – \(h + 1) h"), rows: [
                            .init(color: UsagePalette.ink, label: String(localized: "Coût"), value: Fmt.money(values[h])),
                            .init(label: String(localized: "Part de la période"), value: Fmt.percent(values[h] / max(report.cost, 0.0001))),
                        ], footer: [String(localized: "Heure locale, sur \(report.rangeLabel)")], width: 168)
                    }
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil } }
        }
    }

    private func sector(_ g: Geometry, _ a0: Angle, _ a1: Angle, _ r: CGFloat) -> Path {
        var p = Path()
        p.addArc(center: g.center, radius: r, startAngle: a0, endAngle: a1, clockwise: false)
        p.addArc(center: g.center, radius: g.inner, startAngle: a1, endAngle: a0, clockwise: true)
        p.closeSubpath()
        return p
    }
}

private struct WeekdayBars: View {
    let report: UsageReport
    @State private var hovered: Int?
    @State private var hoverPoint: CGPoint?
    private let letters = Fmt.weekdays(\.veryShortStandaloneWeekdaySymbols)
    private let names = Fmt.weekdays(\.standaloneWeekdaySymbols)

    /// Nombre de jours de la période tombant sur chaque jour de semaine (`days` commence un lundi).
    private var occurrences: [Int] {
        var out = Array(repeating: 0, count: 7)
        let from = Calendar.current.startOfDay(for: report.seriesStart)
        for (i, d) in report.days.enumerated() where d.date >= from && d.date < report.seriesEnd { out[i % 7] += 1 }
        return out
    }

    var body: some View {
        let values = report.weekdayProfile
        let peak = max(values.max() ?? 0, 0.0001)
        let occ = occurrences
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(0..<7, id: \.self) { d in
                        VStack(spacing: 3) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(UsagePalette.ink.opacity(hovered == nil || hovered == d ? 0.3 + 0.6 * values[d] / peak : 0.15))
                                .frame(height: max((geo.size.height - 14) * values[d] / peak, values[d] > 0 ? 2 : 1))
                            Text(verbatim: letters[d]).font(.system(size: 8)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                        .onHover { inside in hovered = inside ? d : (hovered == d ? nil : hovered) }
                    }
                }
                HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 176) {
                    if let d = hovered {
                        ChartTooltip(title: names[d].capitalized, rows: [
                            .init(color: UsagePalette.ink, label: String(localized: "Coût"), value: Fmt.money(values[d])),
                            .init(label: String(localized: "Part de la période"), value: Fmt.percent(values[d] / max(report.cost, 0.0001))),
                            .init(label: String(localized: "Moyenne par jour"), value: occ[d] > 0 ? Fmt.money(values[d] / Double(occ[d])) : "–"),
                        ], width: 176)
                    }
                }
            }
            .onContinuousHover { phase in if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil; hovered = nil } }
        }
    }
}

// MARK: Distribution des sessions

/// Combien de sessions par classe de coût (barres), et quelle part du coût chaque classe porte (opacité, chiffre).
struct SessionHistogram: View {
    let report: UsageReport
    @State private var selection: String?

    var body: some View {
        let bins = report.sessionHistogram
        let total = max(bins.reduce(0) { $0 + $1.cost }, 0.0001)
        let maxShare = max(bins.map { $0.cost / total }.max() ?? 0, 0.0001)
        Chart {
            ForEach(bins) { b in
                let share = b.cost / total
                BarMark(x: .value("Classe", label(b)), y: .value("Sessions", b.count), width: .ratio(0.78))
                    .foregroundStyle(UsagePalette.ink.opacity((0.22 + 0.7 * share / maxShare) * (selection == nil || selection == label(b) ? 1 : 0.45)))
                    .cornerRadius(2)
                    .annotation(position: .top, spacing: 1) {
                        Text(Fmt.percent(share)).font(.system(size: 7.5)).foregroundStyle(.secondary).fixedSize()
                    }
            }
            if let s = selection, let b = bins.first(where: { label($0) == s }) {
                RuleMark(x: .value("Classe", s))
                    .foregroundStyle(.clear)
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(title: range(b), rows: [
                            .init(color: UsagePalette.ink.opacity(0.6), label: String(localized: "Sessions"), value: "\(b.count)"),
                            .init(label: String(localized: "Coût cumulé"), value: Fmt.money(b.cost)),
                            .init(label: String(localized: "Part du coût"), value: Fmt.percent(b.cost / total)),
                            .init(label: String(localized: "Appels / session"), value: (b.calls / max(b.count, 1)).formatted()),
                        ], width: 184)
                    }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Int.self) { Text(verbatim: "\(d)").font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.system(size: 7.5)) } }
        .chartXSelection(value: $selection)
    }

    /// Borne basse de la classe : « 3 $ » couvre 3 à 10 $.
    private func label(_ b: UsageReport.SessionBin) -> String { Fmt.axisMoney(b.low) }

    private func range(_ b: UsageReport.SessionBin) -> String {
        b.high.isFinite ? "\(Fmt.axisMoney(b.low)) – \(Fmt.axisMoney(b.high))" : "≥ \(Fmt.axisMoney(b.low))"
    }
}

/// Courbe de concentration : sessions de la plus chère à la moins chère → part cumulée du coût.
/// Plus elle colle au coin haut-gauche, plus quelques sessions font la facture.
struct ConcentrationCurve: View {
    let report: UsageReport

    var body: some View {
        let points = report.concentration
        let marks = [0.1, 0.5].map { (x: $0, y: report.costShare(ofTopSessions: $0)) }
        Chart {
            LineMark(x: .value("Sessions", 0.0), y: .value("Coût", 0.0), series: .value("Série", "Égalité"))
                .foregroundStyle(Color.primary.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            LineMark(x: .value("Sessions", 1.0), y: .value("Coût", 1.0), series: .value("Série", "Égalité"))
                .foregroundStyle(Color.primary.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                AreaMark(x: .value("Sessions", p.x), y: .value("Coût", p.y), series: .value("Série", "Courbe"))
                    .foregroundStyle(LinearGradient(colors: [UsagePalette.ink.opacity(0.22), UsagePalette.ink.opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Sessions", p.x), y: .value("Coût", p.y), series: .value("Série", "Courbe"))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if !points.isEmpty {
                ForEach(marks, id: \.x) { m in
                    PointMark(x: .value("Sessions", m.x), y: .value("Coût", m.y))
                        .foregroundStyle(UsagePalette.ink)
                        .symbolSize(18)
                        .annotation(position: .bottomTrailing, spacing: 2) {
                            Text(verbatim: "\(Fmt.percent(m.x)) → \(Fmt.percent(m.y))")
                                .font(.system(size: 8.5, weight: .medium)).monospacedDigit().fixedSize()
                        }
                }
            }
        }
        .chartXScale(domain: 0...1)
        .chartYScale(domain: 0...1)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 0.5, 1]) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.percent(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: [0, 0.25, 0.5, 0.75, 1]) { v in
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.percent(d)).font(.system(size: 8.5)) } }
            }
        }
    }

    static func caption(_ r: UsageReport) -> String {
        r.countedSessions.isEmpty ? ""
            : String(localized: "10 % des sessions = \(Fmt.percent(r.costShare(ofTopSessions: 0.1))) du coût")
    }
}

// MARK: Chronologie des sessions

/// Une ligne par projet, une barre par session (début → dernier appel), à la couleur de sa famille de modèle.
/// Les barres superposées se foncent : c'est le travail en parallèle.
struct SessionTimeline: View {
    let report: UsageReport
    var onSelect: ((SessionCost) -> Void)?
    @State private var hovered: String?
    @State private var hoverPoint: CGPoint?
    @Environment(\.colorScheme) private var scheme

    private struct Bar: Identifiable {
        let session: SessionCost
        let lane: String
        let start: Date
        let end: Date
        var id: String { session.id }
    }

    private var bars: [Bar] {
        let named = Set(report.projects.map(\.name))
        let minWidth = report.seriesEnd.timeIntervalSince(report.seriesStart) * 0.004
        return report.countedSessions.compactMap { s in
            guard s.ended > report.seriesStart, s.started < report.seriesEnd else { return nil }
            let start = max(s.started, report.seriesStart)
            let end = min(max(s.ended, start.addingTimeInterval(minWidth)), report.seriesEnd)
            return Bar(session: s, lane: named.contains(s.project) ? s.project : UsageStore.otherProjects, start: start, end: end)
        }
        .sorted { $0.session.cost < $1.session.cost } // la plus chère dessinée en dernier, au-dessus
    }

    var body: some View {
        let bars = bars
        var lanes = report.projects.map(\.name)
        if bars.contains(where: { $0.lane == UsageStore.otherProjects }), !lanes.contains(UsageStore.otherProjects) {
            lanes.append(UsageStore.otherProjects)
        }
        return Chart(bars) { b in
            RectangleMark(xStart: .value("Début", b.start), xEnd: .value("Fin", b.end), y: .value("Projet", b.lane), height: .ratio(0.62))
                .foregroundStyle(UsagePalette.color(b.session.family, scheme).opacity(hovered == nil ? 0.55 : hovered == b.id ? 1 : 0.14))
                .cornerRadius(2)
        }
        .chartYScale(domain: lanes)
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .chartYAxis {
            AxisMarks(position: .leading) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.06))
                AxisValueLabel {
                    if let s = v.as(String.self) {
                        Text(s).font(.system(size: 8.5)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 84, alignment: .leading)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.06))
                AxisValueLabel(format: report.filter.day != nil || report.period == .day ? .dateTime.hour() : .dateTime.day().month(.abbreviated))
                    .font(.system(size: 8.5))
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotFrame.map { geo[$0] } ?? .zero
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        guard case .active(let p) = phase,
                              let lane: String = proxy.value(atY: p.y - plot.minY),
                              let date: Date = proxy.value(atX: p.x - plot.minX) else { hovered = nil; hoverPoint = nil; return }
                        // Tolérance de 5 pt de part et d'autre : une session d'une heure reste attrapable sur 180 j.
                        let slack = TimeInterval(5 / max(plot.width, 1)) * report.seriesEnd.timeIntervalSince(report.seriesStart)
                        let hit = bars.filter { $0.lane == lane && $0.start.addingTimeInterval(-slack) <= date && date <= $0.end.addingTimeInterval(slack) }
                            .max { $0.session.cost < $1.session.cost }
                        hovered = hit?.id
                        hoverPoint = hit == nil ? nil : p
                    }
                    .onTapGesture { if let id = hovered, let b = bars.first(where: { $0.id == id }) { onSelect?(b.session) } }
                HoverTooltipOverlay(location: hoverPoint, size: geo.size, width: 230) {
                    if let id = hovered, let b = bars.first(where: { $0.id == id }) { tooltip(b.session) }
                }
            }
        }
    }

    private func tooltip(_ s: SessionCost) -> some View {
        ChartTooltip(
            title: Fmt.prompt(s.firstPrompt),
            rows: [
                .init(color: UsagePalette.color(s.family, scheme), label: "\(s.project) · \(s.family)", value: Fmt.money(s.cost)),
                .init(label: String(localized: "Début"), value: s.started.formatted(.dateTime.weekday().day().hour().minute())),
                .init(label: String(localized: "Durée"), value: Fmt.duration(s.duration)),
                .init(label: String(localized: "Appels"), value: "\(s.calls)"),
                .init(label: String(localized: "Pic de contexte"), value: Fmt.tokens(s.peakContext)),
            ],
            footer: [String(localized: "Clic : copie claude --resume")],
            width: 230
        )
    }

    static func caption(_ r: UsageReport) -> String {
        guard let c = r.peakConcurrency, c.count > 1 else { return String(localized: "survol : session · clic : copie la reprise") }
        return String(localized: "jusqu'à \(c.count) sessions ouvertes en même temps (\(c.at.formatted(.dateTime.day().month().hour())))")
    }
}

// MARK: Effet du cache (cascade)

/// Du coût sans cache au coût payé : ce que le cache lu retire, ce que les écritures ajoutent.
struct CacheWaterfall: View {
    let report: UsageReport
    @Environment(\.colorScheme) private var scheme

    private struct Step: Identifiable {
        let id: Int
        let label: String
        let low: Double
        let high: Double
        let color: Color
        let value: String
    }

    var body: some View {
        let r = report
        let without = r.costWithoutCache
        let afterRead = without - r.cacheSaved
        let steps = [
            Step(id: 0, label: String(localized: "Sans cache"), low: 0, high: without, color: UsagePalette.ink.opacity(0.3), value: Fmt.money(without)),
            Step(id: 1, label: TokenKind.cacheRead.label, low: afterRead, high: without, color: UsagePalette.kind(.cacheRead, scheme),
                 value: "−" + Fmt.money(r.cacheSaved)),
            Step(id: 2, label: TokenKind.cacheWrite.label, low: afterRead, high: afterRead + r.cachePremium,
                 color: UsagePalette.kind(.cacheWrite, scheme), value: "+" + Fmt.money(r.cachePremium)),
            Step(id: 3, label: String(localized: "Payé"), low: 0, high: r.cost, color: UsagePalette.ink.opacity(0.85), value: Fmt.money(r.cost)),
        ]
        Chart {
            ForEach(steps) { s in
                BarMark(x: .value("Étape", s.label), yStart: .value("Bas", s.low), yEnd: .value("Haut", max(s.high, s.low + without * 0.004)),
                        width: .ratio(0.6))
                    .foregroundStyle(s.color)
                    .cornerRadius(2)
                    .annotation(position: .top, spacing: 2) {
                        Text(verbatim: s.value).font(.system(size: 8.5, weight: .medium)).monospacedDigit().fixedSize()
                    }
            }
            // Filets de liaison entre deux marches.
            ForEach([without, afterRead, r.cost], id: \.self) { y in
                RuleMark(y: .value("Niveau", y)).foregroundStyle(.primary.opacity(0.1)).lineStyle(StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
            }
        }
        .chartYScale(domain: 0...max(without * 1.15, 0.01))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.axisMoney(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.system(size: 8.5)) } }
    }

    static func caption(_ r: UsageReport) -> String {
        let without = r.costWithoutCache
        guard without > 0, r.cost > 0 else { return "" }
        return String(localized: "le cache retire \(Fmt.percent(1 - r.cost / without)) de la facture")
    }
}

// MARK: Volume et prix par type de token

/// Part des tokens face à la part du coût, puis le prix payé par million de tokens de chaque type.
struct VolumePriceView: View {
    let report: UsageReport
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let r = report
        let tokens = max(r.totalTokens, 1), cost = max(r.cost, 0.0001)
        VStack(alignment: .leading, spacing: 5) {
            bar("Tokens") { (r.tokensByKind[$0] ?? 0) / tokens }
            bar("Coût") { (r.costByKind[$0] ?? 0) / cost }
            Spacer(minLength: 6)
            VStack(spacing: 2) {
                row(Text(verbatim: ""), Text("Tokens"), Text("Coût"), Text("$ / Mtok"))
                    .font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.tertiary)
                ForEach(TokenKind.allCases.reversed(), id: \.self) { k in
                    let t = r.tokensByKind[k] ?? 0, c = r.costByKind[k] ?? 0
                    row(Text(k.label), Text(Fmt.tokens(t)), Text(Fmt.money(c)), Text(t > 0 ? Fmt.money(c / t * 1e6) : "–"), color: UsagePalette.kind(k, scheme))
                        .font(.system(size: 9.5)).monospacedDigit()
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                price("payé", r.pricePerMTok)
                price("sans cache", r.costWithoutCache / Double(tokens) * 1e6)
                price("du coût paie la sortie", outputShare(r), percent: true)
            }
        }
    }

    /// Part du coût qui paie la sortie : ce que le cache ne peut pas réduire.
    private func outputShare(_ r: UsageReport) -> Double { (r.costByKind[.output] ?? 0) / max(r.cost, 0.0001) }

    private func price(_ label: LocalizedStringKey, _ value: Double, percent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(percent ? Fmt.percent(value) : "\(Fmt.money(value)) / Mtok")
                .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 8.5)).foregroundStyle(.secondary)
        }
    }

    private func row(_ a: Text, _ b: Text, _ c: Text, _ d: Text, color: Color? = nil) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7) }
                a.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            b.frame(width: 50, alignment: .trailing)
            c.frame(width: 54, alignment: .trailing)
            d.frame(width: 58, alignment: .trailing)
        }
    }

    private func bar(_ label: LocalizedStringKey, _ share: @escaping (TokenKind) -> Double) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            GeometryReader { g in
                HStack(spacing: 1) {
                    ForEach(TokenKind.allCases, id: \.self) { k in
                        let w = g.size.width * share(k)
                        if w >= 0.5 {
                            RoundedRectangle(cornerRadius: 2).fill(UsagePalette.kind(k, scheme))
                                .frame(width: max(w - 1, 0.5))
                                .overlay {
                                    if w > 30 {
                                        Text(Fmt.percent(share(k))).font(.system(size: 8, weight: .semibold)).foregroundStyle(.black.opacity(0.72))
                                    }
                                }
                        }
                    }
                }
            }
            .frame(height: 13)
        }
    }
}

// MARK: Treemap des projets

/// Aire = coût du projet ; chaque tuile est découpée par famille de modèle. Clic : filtrer sur le projet.
struct ProjectTreemap: View {
    let report: UsageReport
    /// Tous les projets au lieu des 5 premiers et « autres ».
    var all = false
    var onSelectProject: ((String) -> Void)?
    @State private var hoverPoint: CGPoint?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let projects = all ? report.allProjects : report.projects.filter { $0.cost > 0 }
            let rects = Treemap.squarify(projects.map(\.cost), in: CGRect(origin: .zero, size: geo.size))
            let hovered = hoverPoint.flatMap { p in zip(projects, rects).first { $0.1.contains(p) }?.0 }
            let total = max(report.cost, 0.0001)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for (p, r) in zip(projects, rects) {
                        let tile = r.insetBy(dx: 1.5, dy: 1.5)
                        guard tile.width > 1, tile.height > 1 else { continue }
                        let lit = hovered == nil || hovered?.name == p.name
                        let shape = Path(roundedRect: tile, cornerRadius: 5)
                        let wide = tile.width >= tile.height
                        ctx.drawLayer { layer in
                            layer.clip(to: shape)
                            var offset: CGFloat = 0
                            for m in UsagePalette.sorted(Array(p.costByModel.keys)) {
                                let share = CGFloat((p.costByModel[m] ?? 0) / p.cost)
                                guard share > 0 else { continue }
                                let seg = wide
                                    ? CGRect(x: tile.minX + offset, y: tile.minY, width: tile.width * share, height: tile.height)
                                    : CGRect(x: tile.minX, y: tile.minY + offset, width: tile.width, height: tile.height * share)
                                layer.fill(Path(seg), with: .color(UsagePalette.color(m, scheme).opacity(lit ? 0.4 : 0.12)))
                                offset += wide ? seg.width : seg.height
                            }
                        }
                        if hovered?.name == p.name { ctx.stroke(shape, with: .color(.primary.opacity(0.8)), lineWidth: 1) }
                        guard tile.width > 44, tile.height > 16 else { continue }
                        let name = Text(p.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.primary.opacity(lit ? 1 : 0.4))
                        let amount = Text(verbatim: Fmt.money(p.cost) + (tile.width > 84 ? " · \(Fmt.percent(p.cost / total))" : "")).font(.system(size: 9)).monospacedDigit()
                            .foregroundStyle(.primary.opacity(lit ? 0.7 : 0.3))
                        if tile.height > 30 {
                            let text = CGRect(x: tile.minX + 6, y: tile.minY + 4, width: tile.width - 12, height: 13)
                            ctx.draw(name, in: text)
                            ctx.draw(amount, in: text.offsetBy(dx: 0, dy: 13))
                        } else {
                            // Tuile basse : nom et montant sur une seule ligne, centrée verticalement.
                            ctx.draw(name + Text(verbatim: "  ") + amount,
                                     in: CGRect(x: tile.minX + 6, y: tile.midY - 6.5, width: tile.width - 12, height: 13))
                        }
                    }
                }
                HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 200) {
                    if let p = hovered { tooltip(p) }
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil } }
            .onTapGesture { p in
                if let hit = zip(projects, rects).first(where: { $0.1.contains(p) })?.0, hit.name != UsageStore.otherProjects {
                    onSelectProject?(hit.name)
                }
            }
        }
    }

    private func tooltip(_ p: ProjectCost) -> some View {
        ChartTooltip(
            title: String(localized: "\(p.name) · \(Fmt.percent(p.cost / max(report.cost, 0.0001))) du total"),
            rows: UsagePalette.sorted(Array(p.costByModel.keys)).filter { (p.costByModel[$0] ?? 0) > 0.005 }.map { m in
                .init(color: UsagePalette.color(m, scheme), label: m, value: Fmt.money(p.costByModel[m] ?? 0))
            },
            footer: [String(localized: "\(Fmt.sessions(p.sessions)) · \(Fmt.calls(p.mainCalls + p.subCalls))")] + Fmt.quotaLine(p.quota)
                + (p.name == UsageStore.otherProjects ? [] : [String(localized: "Clic : filtrer sur ce projet")]),
            width: 200
        )
    }
}

// MARK: Tableau des projets

/// Les projets en chiffres : coût, part, sessions, coût par session et par appel, part des subagents, modèle dominant.
struct ProjectTable: View {
    let report: UsageReport
    var all = false
    var onSelectProject: ((String) -> Void)?
    @State private var hovered: String?
    @Environment(\.colorScheme) private var scheme

    private let widths: [CGFloat] = [64, 104, 70, 56, 72, 64, 62, 62, 76]

    var body: some View {
        let total = max(report.cost, 0.0001)
        let projects = all ? report.allProjects : report.projects
        let peak = max(projects.map(\.cost).max() ?? 0, 0.0001)
        VStack(spacing: 0) {
            row(Text("Projet"), [Text("Coût"), Text("Part"), Text("Quota hebdo"), Text("Sessions"), Text("$ / session"), Text("Appels"),
                                 Text("$ / appel"), Text("Subagents"), Text("Modèle")])
                .font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.tertiary).textCase(.uppercase)
                .padding(.bottom, 3)
            ForEach(projects) { p in
                let calls = p.mainCalls + p.subCalls
                let top = p.costByModel.max { $0.value < $1.value }?.key ?? UsageStore.otherModels
                row(Text(p.name).fontWeight(.medium), [
                    Text(Fmt.money(p.cost)).fontWeight(.semibold),
                    Text(Fmt.finePercent(p.cost / total)),
                    Text(Fmt.finePercent(p.quota)),
                    Text(verbatim: "\(p.sessions)"),
                    Text(Fmt.money(p.sessions > 0 ? p.cost / Double(p.sessions) : 0)),
                    Text(calls.formatted()),
                    Text(Fmt.money(calls > 0 ? p.cost / Double(calls) : 0)),
                    Text(Fmt.percent(p.cost > 0 ? p.subCost / p.cost : 0)),
                    Text(verbatim: top),
                ], share: p.cost / peak, model: top)
                .font(.system(size: 10)).monospacedDigit()
                .padding(.vertical, 3)
                .background(hovered == p.name ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
                .onHover { inside in hovered = inside ? p.name : (hovered == p.name ? nil : hovered) }
                .onTapGesture { if p.name != UsageStore.otherProjects { onSelectProject?(p.name) } }
                .help(p.name == UsageStore.otherProjects ? "" : String(localized: "Filtrer sur \(p.name)"))
            }
        }
    }

    /// Colonne 2 : la part s'accompagne d'une barre ; dernière colonne : pastille du modèle.
    private func row(_ name: Text, _ cells: [Text], share: Double? = nil, model: String? = nil) -> some View {
        HStack(spacing: 8) {
            name.lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                switch i {
                case 1 where share != nil:
                    HStack(spacing: 5) {
                        Capsule().fill(UsagePalette.ink.opacity(0.55)).frame(width: max(54 * share!, 2), height: 4)
                            .frame(width: 54, alignment: .leading)
                        cell.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(width: widths[i])
                case cells.count - 1 where model != nil:
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(UsagePalette.color(model!, scheme)).frame(width: 7, height: 7)
                        cell.lineLimit(1)
                    }
                    .frame(width: widths[i], alignment: .leading)
                default:
                    cell.frame(width: widths[i], alignment: i == cells.count - 1 ? .leading : .trailing)
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

// MARK: Bilan thread principal / subagents

/// Une barre 100 % : la part du coût payée par les subagents, et leur part des appels en regard.
struct MainSubTotals: View {
    let report: UsageReport

    var body: some View {
        let main = report.projects.reduce(0) { $0 + $1.mainCost }
        let sub = report.projects.reduce(0) { $0 + $1.subCost }
        let share = sub / max(main + sub, 0.0001)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                HStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.45)).frame(width: max(g.size.width * (1 - share) - 1, 0))
                    RoundedRectangle(cornerRadius: 2).fill(UsagePalette.ink)
                }
            }
            .frame(height: 8)
            HStack(alignment: .firstTextBaseline) {
                Text("Thread principal \(Fmt.money(main))")
                Spacer()
                Text("Subagents \(Fmt.money(sub)) · \(Fmt.percent(share)) du coût, \(Fmt.percent(report.subCallShare)) des appels")
            }
            .font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
