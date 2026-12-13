import Charts
import SwiftUI

// MARK: Survol commun

/// Infobulle de tous les graphes : titre, lignes (pastille, libellé, valeur), pied.
/// Matériau épais plutôt que verre : la lentille du verre déformerait les marques dessous.
struct ChartTooltip: View {
    struct Row {
        var color: Color?
        let label: String
        let value: String
        var dashed = false
    }

    let title: String
    let rows: [Row]
    var footer: [String] = []
    var width: CGFloat = 184

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(2)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(spacing: 5) {
                    if let c = r.color {
                        if r.dashed {
                            Capsule().stroke(c, style: StrokeStyle(lineWidth: 1.5, dash: [2, 1.5])).frame(width: 9, height: 2)
                        } else {
                            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 7, height: 7)
                        }
                    }
                    Text(r.label).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(r.value).monospacedDigit().lineLimit(1)
                }
            }
            if !footer.isEmpty {
                Divider()
                ForEach(footer, id: \.self) { Text($0).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
        .font(.system(size: 10))
        .padding(8)
        .frame(width: width, alignment: .leading)
        .background(.thickMaterial, in: .rect(cornerRadius: Theme.inner))
        .overlay(RoundedRectangle(cornerRadius: Theme.inner).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .allowsHitTesting(false)
    }
}

/// Infobulle posée près du curseur dans une vue dessinée à la main (heatmap, calendrier, flux, barres) :
/// elle passe de l'autre côté du curseur quand elle déborderait.
struct HoverTooltipOverlay<T: View>: View {
    let location: CGPoint?
    let size: CGSize
    var width: CGFloat = 184
    @ViewBuilder let content: () -> T

    var body: some View {
        if let p = location {
            let x = p.x + 14 + width > size.width ? max(p.x - width - 14, 0) : p.x + 14
            let below = p.y <= size.height / 2
            content()
                .fixedSize()
                .offset(x: x, y: below ? p.y + 12 : -(size.height - p.y) - 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: below ? .topLeading : .bottomLeading)
                .zIndex(10)
        }
    }
}

/// Date survolée partagée entre graphes temporels, et l'infobulle réservée au graphe sous le curseur.
struct ChartHover {
    var date: Binding<Date?>?
    var showsTooltip = false

    static let none = ChartHover(date: nil)
}

struct SelectionModifier: ViewModifier {
    let selection: Binding<Date?>?
    func body(content: Content) -> some View {
        if let selection { content.chartXSelection(value: selection) } else { content }
    }
}

extension UsageBucket {
    var mid: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
}

extension Fmt {
    /// Libellé d'une tranche : heure, plage d'heures, jour ou plage de jours.
    static func span(_ start: Date, _ end: Date) -> String {
        let hours = end.timeIntervalSince(start) / 3600
        if hours <= 1.01 { return start.formatted(.dateTime.weekday().day().hour()) }
        if hours < 23 {
            return start.formatted(.dateTime.weekday().day().hour()) + " – " + end.formatted(.dateTime.hour())
        }
        if hours <= 25 { return start.formatted(.dateTime.weekday(.wide).day().month()) }
        let last = Calendar.current.date(byAdding: .day, value: -1, to: end)!
        return start.formatted(.dateTime.day().month()) + " – " + last.formatted(.dateTime.day().month())
    }

    static func signedMoney(_ x: Double) -> String { (x >= 0 ? "+" : "−") + money(abs(x)) }

    static func duration(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        return m < 60 ? String(localized: "\(m) min")
            : m < 48 * 60 ? String(localized: "\(m / 60) h \(String(format: "%02d", m % 60))")
            : String(localized: "\(m / 1440) j")
    }

    static func prompt(_ s: String, limit: Int = 90) -> String {
        let flat = s.replacing(/\s+/, with: " ")
        return flat.isEmpty ? String(localized: "(sans prompt)") : flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }
}

/// Axes partagés des graphes temporels : grille discrète, valeurs à droite, dates en bas.
struct TimeAxes: ViewModifier {
    let report: UsageReport
    var y: (Double) -> String = { Fmt.axisMoney($0) }
    var showX = true
    var xLabels = 5

    func body(content: Content) -> some View {
        content
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(y(d)).font(.system(size: 8.5)) } }
                }
            }
            .chartXAxis {
                if showX {
                    AxisMarks(values: .automatic(desiredCount: xLabels)) { _ in
                        AxisValueLabel(format: xFormat).font(.system(size: 8.5))
                    }
                }
            }
    }

    private var xFormat: Date.FormatStyle {
        report.filter.day != nil || report.period == .day ? .dateTime.hour() : .dateTime.day().month(.abbreviated)
    }
}

// MARK: Empilements explicites

/// Segment empilé d'une tranche : rectangles à la largeur exacte de la tranche (6 h ou 3 j ne sont pas des unités de calendrier).
struct StackSegment: Identifiable {
    let start: Date
    let end: Date
    let key: String
    let low: Double
    let high: Double
    let bucket: Date
    var id: String { "\(start.timeIntervalSince1970)-\(key)" }
}

func stackSegments(_ buckets: [UsageBucket], keys: [String], normalized: Bool = false,
                   value: (UsageBucket, String) -> Double) -> [StackSegment] {
    buckets.flatMap { b -> [StackSegment] in
        let width = b.end.timeIntervalSince(b.start)
        let total = keys.reduce(0) { $0 + value(b, $1) }
        guard total > 0 else { return [] }
        var y = 0.0
        return keys.compactMap { k in
            let v = value(b, k) / (normalized ? total : 1)
            guard v > 0 else { return nil }
            defer { y += v }
            return StackSegment(start: b.start.addingTimeInterval(width * 0.08), end: b.start.addingTimeInterval(width * 0.92),
                                key: k, low: y, high: y + v, bucket: b.start)
        }
    }
}

// MARK: 1 · Cumul et projection

/// Coût cumulé de la période, la période précédente en pointillé, et la projection du modèle de prévision.
struct CumulativeChart: View {
    let report: UsageReport
    var hover = ChartHover.none

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        let series: String
        var id: String { "\(series)-\(date.timeIntervalSince1970)" }
    }

    private var current: [Point] { Self.current(report) }

    private static func current(_ report: UsageReport) -> [Point] {
        var total = 0.0
        var out = [Point(date: report.seriesStart, value: 0, series: "Période")]
        for b in report.buckets where b.start <= report.now {
            total += b.cost
            out.append(Point(date: min(b.end, report.now), value: total, series: "Période"))
        }
        return out
    }

    private var previous: [Point] {
        guard report.previousCost != nil else { return [] }
        var total = 0.0
        return [Point(date: report.seriesStart, value: 0, series: "Précédente")] + report.buckets.map { b in
            total += b.previousCost
            return Point(date: b.end, value: total, series: "Précédente")
        }
    }

    /// Projection : un quart de la période (6 h pour 24 h), coût attendu par le modèle de prévision (rythme pondéré,
    /// jour de semaine, forme de la journée) ; aucune sur un jour filtré ni avant 3 jours d'historique.
    static func projection(_ report: UsageReport) -> (end: Date, value: Double, days: Double)? {
        guard report.filter.day == nil, let last = current(report).last else { return nil }
        let days = report.period == .day ? 0.25 : Double(max(report.period.days / 4, 1))
        let end = last.date.addingTimeInterval(days * 86_400)
        guard let added = UsageForecast.expectedCost(report.forecastInput, until: end) else { return nil }
        return (end, last.value + added, days)
    }

    var body: some View {
        let cur = current, prev = previous, proj = Self.projection(report)
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        Chart {
            ForEach(cur) { p in
                AreaMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", p.series))
                    .foregroundStyle(LinearGradient(colors: [UsagePalette.ink.opacity(0.28), UsagePalette.ink.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", p.series))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            ForEach(prev) { p in
                LineMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", p.series))
                    .foregroundStyle(Color.primary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
            if let proj, let last = cur.last {
                LineMark(x: .value("Date", last.date), y: .value("Cumul", last.value), series: .value("Série", "Projection"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                LineMark(x: .value("Date", proj.end), y: .value("Cumul", proj.value), series: .value("Série", "Projection"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                PointMark(x: .value("Date", proj.end), y: .value("Cumul", proj.value))
                    .foregroundStyle(UsagePalette.ink)
                    .symbolSize(18)
            }
            if let b = hovered {
                RuleMark(x: .value("Date", min(b.end, report.now)))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { tooltip(b) }
                    }
            }
        }
        .chartXScale(domain: report.seriesStart...(proj?.end ?? report.seriesEnd))
        .chartYScale(domain: 0...Self.yTop(cur.map(\.value) + prev.map(\.value) + [proj?.value ?? 0]))
        .modifier(TimeAxes(report: report))
        .modifier(SelectionModifier(selection: hover.date))
    }

    /// Légende du module : la fin prévue de la période calendaire et le budget (lisibles même dans un widget où le graphe
    /// est trop bas pour une annotation), puis la ligne pointillée, qui n'existe que si l'historique couvre la période
    /// précédente. `forecast` évite de refaire la prévision quand l'appelant l'a déjà.
    static func caption(_ r: UsageReport, forecast: UsageForecast? = nil, monthlyBudget: Double? = UsageSettings.monthlyBudget) -> String {
        var parts: [String] = []
        let f = forecast ?? (r.filter.day == nil ? UsageForecast.make(r.forecastInput, horizon: ForecastHorizon(r.period), detail: false) : nil)
        if let f {
            let label = f.horizon.label(f.interval, calendar: r.calendar)
            parts.append(String(localized: "≈ \(Fmt.money(f.end.median)) fin \(label)"))
            if let b = monthlyBudget {
                switch f.budget(monthly: b).crossing {
                case .already: parts.append(String(localized: "budget dépassé"))
                case .projected(let d):
                    let when = f.horizon.hourly ? d.formatted(.dateTime.hour().minute()) : d.formatted(.dateTime.day().month(.abbreviated))
                    parts.append(String(localized: "budget dépassé le \(when)"))
                case .none: break
                }
            }
        }
        if r.previousCost != nil { parts.append(String(localized: "pointillé : précédente")) }
        return parts.joined(separator: " · ")
    }

    /// Borne haute : la plus grande valeur + 8 % (l'échelle automatique arrondit jusqu'au double).
    static func yTop(_ values: [Double]) -> Double {
        max((values.max() ?? 0) * 1.08, 1)
    }

    private func tooltip(_ b: UsageBucket) -> some View {
        let upTo = report.buckets.filter { $0.start <= b.start }
        let cum = upTo.reduce(0) { $0 + $1.cost }
        let prevCum = upTo.reduce(0) { $0 + $1.previousCost }
        var rows: [ChartTooltip.Row] = [.init(color: UsagePalette.ink, label: String(localized: "Cumul"), value: Fmt.money(cum))]
        if report.previousCost != nil {
            rows.append(.init(color: .secondary, label: String(localized: "Période précédente"), value: Fmt.money(prevCum), dashed: true))
            rows.append(.init(label: String(localized: "Écart"), value: Fmt.signedMoney(cum - prevCum)))
        }
        rows.append(.init(label: String(localized: "Dans la tranche"), value: Fmt.money(b.cost)))
        var footer = [String(localized: "Rythme récent : \(Fmt.money(report.recentDailyRate)) / jour")]
        if let p = Self.projection(report) {
            let span = p.days < 1 ? String(localized: "6 h") : String(localized: "\(Int(p.days)) j")
            footer.append(String(localized: "Projection +\(span) : ≈ \(Fmt.money(p.value))"))
        }
        return ChartTooltip(title: Fmt.span(b.start, b.end), rows: rows, footer: footer)
    }
}

// MARK: 2 · Mix des modèles en %

struct ModelMixChart: View {
    let report: UsageReport
    var hover = ChartHover.none
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let models = UsagePalette.sorted(report.models)
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        // Une part se lit avec son volume : une tranche à quelques centimes s'efface devant une tranche à 300 $.
        let peak = max(report.buckets.map(\.cost).max() ?? 0, 0.0001)
        let volume = Dictionary(uniqueKeysWithValues: report.buckets.map { ($0.start, 0.22 + 0.78 * ($0.cost / peak).squareRoot()) })
        Chart {
            ForEach(stackSegments(report.buckets, keys: models, normalized: true) { $0.costByModel[$1] ?? 0 }) { s in
                RectangleMark(xStart: .value("Début", s.start), xEnd: .value("Fin", s.end),
                              yStart: .value("Bas", s.low), yEnd: .value("Haut", s.high))
                    .foregroundStyle(by: .value("Modèle", s.key))
                    .opacity((volume[s.bucket] ?? 1) * (hovered == nil || hovered?.start == s.bucket ? 1 : 0.4))
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(.clear)
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { tooltip(b, models) }
                    }
            }
        }
        .chartForegroundStyleScale(domain: models, range: models.map { UsagePalette.color($0, scheme) })
        .chartLegend(.hidden)
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .chartYScale(domain: 0...1)
        .modifier(TimeAxes(report: report, y: { Fmt.percent($0) }))
        .modifier(SelectionModifier(selection: hover.date))
    }

    private func tooltip(_ b: UsageBucket, _ models: [String]) -> some View {
        let total = max(b.cost, 0.0001)
        return ChartTooltip(
            title: Fmt.span(b.start, b.end),
            rows: models.filter { (b.costByModel[$0] ?? 0) > 0.005 }.map { m in
                .init(color: UsagePalette.color(m, scheme), label: "\(m)  \(Fmt.percent((b.costByModel[m] ?? 0) / total))",
                      value: Fmt.money(b.costByModel[m] ?? 0))
            },
            footer: b.cost > 0 ? ["\(Fmt.calls(b.calls)) · \(Fmt.money(b.cost))"] : [String(localized: "Aucun appel")]
        )
    }
}

// MARK: 3 · Calendrier (26 semaines)

struct CalendarHeatmap: View {
    let report: UsageReport
    var interactive = false
    var onSelectDay: ((Date) -> Void)?
    @State private var hoverPoint: CGPoint?

    private let dayLetters = Fmt.weekdays(\.veryShortStandaloneWeekdaySymbols)

    private struct Layout {
        let cw: CGFloat
        let ch: CGFloat
        let gap: CGFloat = 2
        let left: CGFloat = 12
        let top: CGFloat = 12
        func rect(_ i: Int) -> CGRect {
            CGRect(x: left + CGFloat(i / 7) * (cw + gap), y: top + CGFloat(i % 7) * (ch + gap), width: cw, height: ch)
        }
        func index(at p: CGPoint, count: Int) -> Int? {
            let col = Int((p.x - left) / (cw + gap)), row = Int((p.y - top) / (ch + gap))
            guard p.x >= left, p.y >= top, (0..<7).contains(row) else { return nil }
            let i = col * 7 + row
            return i < count ? i : nil
        }
    }

    private func layout(_ size: CGSize) -> Layout {
        let weeks = CGFloat((report.days.count + 6) / 7)
        return Layout(cw: max((size.width - 12) / weeks - 2, 3), ch: max((size.height - 12) / 7 - 2, 3))
    }

    var body: some View {
        GeometryReader { geo in
            let l = layout(geo.size)
            let peak = max(report.days.map(\.cost).max() ?? 0, 0.0001)
            let hovered = hoverPoint.flatMap { l.index(at: $0, count: report.days.count) }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    var lastMonth = -1
                    for (i, d) in report.days.enumerated() {
                        let r = l.rect(i)
                        let o = d.cost <= 0 ? 0.06 : 0.16 + 0.84 * (d.cost / peak).squareRoot()
                        let inPeriod = d.date >= report.seriesStart && d.date < report.seriesEnd
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2),
                                 with: .color(d.cost <= 0 ? .primary.opacity(o) : UsagePalette.ink.opacity(inPeriod ? o : o * 0.45)))
                        if let f = report.filter.day, Calendar.current.isDate(f, inSameDayAs: d.date) {
                            ctx.stroke(Path(roundedRect: r.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.primary), lineWidth: 1.2)
                        } else if i == hovered {
                            ctx.stroke(Path(roundedRect: r.insetBy(dx: -0.5, dy: -0.5), cornerRadius: 2.5), with: .color(.primary.opacity(0.8)), lineWidth: 1)
                        }
                        let month = Calendar.current.component(.month, from: d.date)
                        if i % 7 == 0 && month != lastMonth {
                            lastMonth = month
                            ctx.draw(Text(d.date.formatted(.dateTime.month(.abbreviated))).font(.system(size: 8)).foregroundStyle(.secondary),
                                     at: CGPoint(x: r.minX, y: 5), anchor: .leading)
                        }
                    }
                    for row in [0, 2, 4, 6] {
                        ctx.draw(Text(dayLetters[row]).font(.system(size: 7)).foregroundStyle(.secondary),
                                 at: CGPoint(x: 4, y: l.top + CGFloat(row) * (l.ch + l.gap) + l.ch / 2))
                    }
                }
                if interactive {
                    HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 176) {
                        if let i = hovered { tooltip(report.days[i]) }
                    }
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                guard interactive else { return }
                if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil }
            }
            .onTapGesture { p in
                if interactive, let i = l.index(at: p, count: report.days.count), report.days[i].cost > 0 { onSelectDay?(report.days[i].date) }
            }
        }
    }

    private func tooltip(_ d: DayStat) -> some View {
        ChartTooltip(
            title: d.date.formatted(.dateTime.weekday(.wide).day().month(.wide)),
            rows: [.init(color: UsagePalette.ink, label: String(localized: "Coût"), value: Fmt.money(d.cost)),
                   .init(label: String(localized: "Appels"), value: "\(d.calls)")],
            footer: d.cost > 0 ? [String(localized: "Projet principal : \(d.topProject)"), String(localized: "Clic : filtrer sur ce jour")]
                : [String(localized: "Aucun appel")],
            width: 176
        )
    }
}

// MARK: 4 · Nuage des sessions

struct SessionScatter: View {
    let report: UsageReport
    var onSelect: ((SessionCost) -> Void)?
    @State private var hovered: String?
    @State private var hoverPoint: CGPoint?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let points = report.allSessions.filter { $0.calls > 0 && $0.cost >= 0.01 }
        let maxPeak = max(points.map(\.peakContext).max() ?? 1, 1)
        let maxCalls = Double(max(points.map(\.calls).max() ?? 10, 10))
        let maxCost = max(points.map(\.cost).max() ?? 1, 1)
        Chart(points) { s in
            PointMark(x: .value("Appels", Double(s.calls)), y: .value("Coût", s.cost))
                .symbolSize(24 + 420 * s.peakContext / maxPeak)
                .foregroundStyle(UsagePalette.color(s.family, scheme).opacity(hovered == nil ? 0.7 : hovered == s.id ? 1 : 0.18))
        }
        .chartXScale(domain: 1...maxCalls * 1.3, type: .log)
        .chartYScale(domain: 0.01...maxCost * 1.4, type: .log)
        .chartXAxis {
            AxisMarks(values: [1, 10, 100, 1_000, 10_000].filter { $0 <= maxCalls * 1.3 }) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.calls(Int(d))).font(.system(size: 8.5)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0.01, 0.1, 1, 10, 100, 1_000].filter { $0 <= maxCost * 1.4 }) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.money(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotFrame.map { geo[$0] } ?? .zero
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        guard case .active(let p) = phase else { hovered = nil; hoverPoint = nil; return }
                        // Session la plus proche à moins de 14 pt.
                        var best: (String, CGFloat, CGPoint)?
                        for s in points {
                            guard let pos = proxy.position(for: (x: Double(s.calls), y: s.cost)) else { continue }
                            let q = CGPoint(x: pos.x + plot.minX, y: pos.y + plot.minY)
                            let d = hypot(q.x - p.x, q.y - p.y)
                            if d < 14, d < (best?.1 ?? .infinity) { best = (s.id, d, q) }
                        }
                        hovered = best?.0
                        hoverPoint = best?.2
                    }
                    .onTapGesture { if let id = hovered, let s = points.first(where: { $0.id == id }) { onSelect?(s) } }
                HoverTooltipOverlay(location: hoverPoint, size: geo.size, width: 230) {
                    if let id = hovered, let s = points.first(where: { $0.id == id }) { tooltip(s) }
                }
            }
        }
    }

    private func tooltip(_ s: SessionCost) -> some View {
        ChartTooltip(
            title: Fmt.prompt(s.firstPrompt),
            rows: [
                .init(color: UsagePalette.color(s.family, scheme), label: "\(s.project) · \(s.family)", value: Fmt.money(s.cost)),
                .init(label: String(localized: "Appels"), value: "\(s.calls)"),
                .init(label: String(localized: "Coût par appel"), value: Fmt.money(s.costPerCall)),
                .init(label: String(localized: "Pic de contexte"), value: Fmt.tokens(s.peakContext)),
                .init(label: String(localized: "Durée"), value: Fmt.duration(s.duration)),
                .init(label: String(localized: "Subagents"), value: Fmt.percent(s.cost > 0 ? s.subCost / s.cost : 0)),
            ],
            footer: ["\(s.started.formatted(.dateTime.weekday().day().month().hour().minute()))\(s.human ? "" : " · " + String(localized: "auto"))",
                     String(localized: "Clic : copie claude --resume")],
            width: 230
        )
    }
}

// MARK: 5 · Coût par appel

struct CostPerCallChart: View {
    let report: UsageReport
    var hover = ChartHover.none

    private struct Point: Identifiable {
        let date: Date
        let value: Double
        let series: String
        let segment: Int
        var id: String { "\(series)-\(date.timeIntervalSince1970)" }
    }

    /// Une tranche sans session coupe les lignes : on ne relie pas deux rafales séparées par du vide.
    private var points: [Point] {
        var out: [Point] = []
        var seg = 0, previousEmpty = true
        for b in report.buckets {
            guard b.sessions > 0 else { previousEmpty = true; continue }
            if previousEmpty { seg += 1 }
            previousEmpty = false
            out.append(Point(date: b.mid, value: b.costPerCallMedian, series: "Médiane", segment: seg))
            out.append(Point(date: b.mid, value: b.costPerCallP90, series: "90e centile", segment: seg))
        }
        return out
    }

    var body: some View {
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Date", p.date), y: .value("$ / appel", p.value), series: .value("Série", "\(p.series)-\(p.segment)"))
                    .foregroundStyle(UsagePalette.ink.opacity(p.series == "Médiane" ? 1 : 0.55))
                    .lineStyle(StrokeStyle(lineWidth: p.series == "Médiane" ? 2 : 1.3, dash: p.series == "Médiane" ? [] : [3, 2]))
                PointMark(x: .value("Date", p.date), y: .value("$ / appel", p.value))
                    .foregroundStyle(UsagePalette.ink.opacity(p.series == "Médiane" ? 1 : 0.55))
                    .symbolSize(hovered?.mid == p.date ? 34 : 10)
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { tooltip(b) }
                    }
            }
        }
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .modifier(TimeAxes(report: report))
        .modifier(SelectionModifier(selection: hover.date))
    }

    private func tooltip(_ b: UsageBucket) -> some View {
        var footer: [String] = []
        if let id = b.topSession, let s = report.allSessions.first(where: { $0.id == id }) {
            footer = [String(localized: "Plus chère : \(Fmt.money(b.topSessionCost)) · \(s.project)"), Fmt.prompt(s.firstPrompt, limit: 60)]
        }
        return ChartTooltip(
            title: Fmt.span(b.start, b.end),
            rows: b.sessions == 0 ? [.init(label: String(localized: "Aucune session"), value: "")] : [
                .init(color: UsagePalette.ink, label: String(localized: "Médiane"), value: Fmt.money(b.costPerCallMedian)),
                .init(color: UsagePalette.ink.opacity(0.55), label: String(localized: "90e centile"), value: Fmt.money(b.costPerCallP90), dashed: true),
                .init(label: String(localized: "Sessions"), value: "\(b.sessions)"),
                .init(label: String(localized: "Appels"), value: "\(b.calls)"),
            ],
            footer: footer,
            width: 210
        )
    }
}

// MARK: 6 · Coût par type de token

struct TokenKindChart: View {
    let report: UsageReport
    var hover = ChartHover.none
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let kinds = TokenKind.allCases.map(\.rawValue)
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        Chart {
            ForEach(stackSegments(report.buckets, keys: kinds) { b, k in b.costByKind[TokenKind(rawValue: k)!] ?? 0 }) { s in
                RectangleMark(xStart: .value("Début", s.start), xEnd: .value("Fin", s.end),
                              yStart: .value("Bas", s.low), yEnd: .value("Haut", s.high))
                    .foregroundStyle(by: .value("Type", s.key))
                    .cornerRadius(1.5)
                    .opacity(hovered == nil || hovered?.start == s.bucket ? 1 : 0.4)
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(.clear)
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { tooltip(b) }
                    }
            }
        }
        .chartForegroundStyleScale(domain: kinds, range: TokenKind.allCases.map { UsagePalette.kind($0, scheme) })
        .chartLegend(.hidden)
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .modifier(TimeAxes(report: report))
        .modifier(SelectionModifier(selection: hover.date))
    }

    private func tooltip(_ b: UsageBucket) -> some View {
        ChartTooltip(
            title: Fmt.span(b.start, b.end),
            rows: TokenKind.allCases.reversed().map { k in
                .init(color: UsagePalette.kind(k, scheme), label: "\(k.label)  \(Fmt.tokens(b.tokensByKind[k] ?? 0))",
                      value: Fmt.money(b.costByKind[k] ?? 0))
            },
            footer: [String(localized: "Total \(Fmt.money(b.cost)) · \(Fmt.calls(b.calls))")],
            width: 200
        )
    }
}

struct TokenKindLegend: View {
    let report: UsageReport
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            ForEach(TokenKind.allCases, id: \.self) { k in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(UsagePalette.kind(k, scheme)).frame(width: 8, height: 8)
                    Text(k.label).fixedSize()
                    Text(Fmt.percent((report.costByKind[k] ?? 0) / max(report.cost, 0.0001))).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10))
    }
}

// MARK: 7 · Économie du cache

/// Dollars nets évités par le cache dans chaque tranche (lu au lieu d'entrée, moins le surcoût des écritures).
struct CacheSavingsChart: View {
    let report: UsageReport
    var hover = ChartHover.none

    var body: some View {
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        let nets = report.buckets.map(\.cacheNet)
        let low = min(nets.min() ?? 0, 0), high = max(nets.max() ?? 0, 0.01)
        Chart {
            ForEach(report.buckets.filter { $0.cacheSaved > 0 || $0.cachePremium > 0 }) { b in
                let w = b.end.timeIntervalSince(b.start)
                RectangleMark(xStart: .value("Début", b.start.addingTimeInterval(w * 0.1)), xEnd: .value("Fin", b.start.addingTimeInterval(w * 0.9)),
                              yStart: .value("Bas", min(b.cacheNet, 0)), yEnd: .value("Haut", max(b.cacheNet, 0)))
                    .foregroundStyle(b.cacheNet >= 0 ? UsagePalette.ink : UsagePalette.critical)
                    .cornerRadius(1.5)
                    .opacity(hovered == nil || hovered?.start == b.start ? 1 : 0.4)
            }
            RuleMark(y: .value("Zéro", 0)).foregroundStyle(.primary.opacity(0.2)).lineStyle(StrokeStyle(lineWidth: 0.5))
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(.clear)
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { tooltip(b) }
                    }
            }
        }
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .chartYScale(domain: low...high * 1.05)
        .modifier(TimeAxes(report: report))
        .modifier(SelectionModifier(selection: hover.date))
    }

    private func tooltip(_ b: UsageBucket) -> some View {
        ChartTooltip(
            title: Fmt.span(b.start, b.end),
            rows: [
                .init(color: UsagePalette.ink, label: String(localized: "Évité (cache lu)"), value: Fmt.money(b.cacheSaved)),
                .init(label: String(localized: "Surcoût des écritures"), value: "−" + Fmt.money(b.cachePremium)),
                .init(label: String(localized: "Net"), value: Fmt.signedMoney(b.cacheNet)),
                .init(label: String(localized: "Taux de cache"), value: Fmt.percent(b.cacheShare)),
            ],
            footer: [String(localized: "Sans cache, la tranche aurait coûté \(Fmt.money(b.cost + b.cacheNet))")],
            width: 210
        )
    }
}

struct CacheShareChart: View {
    let report: UsageReport
    var hover = ChartHover.none

    var body: some View {
        let points = report.buckets.filter { ($0.tokensByKind[.cacheRead] ?? 0) + ($0.tokensByKind[.input] ?? 0) + ($0.tokensByKind[.cacheWrite] ?? 0) > 0 }
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        Chart {
            ForEach(points) { b in
                LineMark(x: .value("Date", b.mid), y: .value("Taux", b.cacheShare))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Date", b.mid), y: .value("Taux", b.cacheShare))
                    .foregroundStyle(UsagePalette.ink)
                    .symbolSize(hovered?.start == b.start ? 34 : 8)
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip {
                            ChartTooltip(title: Fmt.span(b.start, b.end), rows: [
                                .init(color: UsagePalette.ink, label: String(localized: "Taux de cache"), value: Fmt.percent(b.cacheShare)),
                                .init(label: TokenKind.cacheRead.label, value: Fmt.tokens(b.tokensByKind[.cacheRead] ?? 0)),
                                .init(label: TokenKind.cacheWrite.label, value: Fmt.tokens(b.tokensByKind[.cacheWrite] ?? 0)),
                                .init(label: String(localized: "Entrée hors cache"), value: Fmt.tokens(b.tokensByKind[.input] ?? 0)),
                            ], footer: [String(localized: "Un taux bas = du contexte réécrit (TTL expiré, /clear, nouveau projet)")], width: 210)
                        }
                    }
            }
        }
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .chartYScale(domain: max(0, (points.map(\.cacheShare).min() ?? 0) - 0.1)...1)
        .modifier(TimeAxes(report: report, y: { Fmt.percent($0) }))
        .modifier(SelectionModifier(selection: hover.date))
    }
}

// MARK: 8 · Thread principal vs subagents

/// Barres divergentes par projet : thread principal à gauche, subagents à droite, même échelle.
struct MainSubChart: View {
    let report: UsageReport
    var onSelectProject: ((String) -> Void)?
    @State private var hovered: String?
    @State private var hoverPoint: CGPoint?

    var body: some View {
        let projects = report.projects
        let peak = max(projects.map { max($0.mainCost, $0.subCost) }.max() ?? 0, 0.0001)
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("← thread principal").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("subagents →").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 8.5)).foregroundStyle(.tertiary)
                    .padding(.leading, 96)
                    ForEach(projects) { p in
                        HStack(spacing: 6) {
                            Text(p.name).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle).frame(width: 90, alignment: .leading)
                            GeometryReader { bar in
                                let half = bar.size.width / 2
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.primary.opacity(0.15)).frame(width: 0.5).offset(x: half)
                                    RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.45))
                                        .frame(width: max(half * p.mainCost / peak, p.mainCost > 0 ? 1 : 0))
                                        .offset(x: half - half * p.mainCost / peak)
                                    RoundedRectangle(cornerRadius: 2).fill(UsagePalette.ink)
                                        .frame(width: max(half * p.subCost / peak, p.subCost > 0 ? 1 : 0))
                                        .offset(x: half + 1)
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 10)
                        }
                        .opacity(hovered == nil || hovered == p.name ? 1 : 0.4)
                        .contentShape(.rect)
                        .onTapGesture { if p.name != UsageStore.otherProjects { onSelectProject?(p.name) } }
                        .onHover { inside in hovered = inside ? p.name : (hovered == p.name ? nil : hovered) }
                    }
                    Spacer(minLength: 0)
                }
                HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 200) {
                    if let p = projects.first(where: { $0.name == hovered }) {
                        ChartTooltip(title: p.name, rows: [
                            .init(color: .primary.opacity(0.45), label: String(localized: "Thread principal · \(Fmt.calls(p.mainCalls))"), value: Fmt.money(p.mainCost)),
                            .init(color: UsagePalette.ink, label: String(localized: "Subagents · \(Fmt.calls(p.subCalls))"), value: Fmt.money(p.subCost)),
                            .init(label: String(localized: "Part des subagents"), value: Fmt.percent(p.cost > 0 ? p.subCost / p.cost : 0)),
                        ], footer: p.name == UsageStore.otherProjects ? [] : [String(localized: "Clic : filtrer sur ce projet")], width: 200)
                    }
                }
            }
            .onContinuousHover { phase in if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil; hovered = nil } }
        }
    }
}
