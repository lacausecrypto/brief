import AppIntents
import Charts
import SwiftUI
import WidgetKit

// MARK: Réglages partagés (widget ↔ app)

enum UsageSettings {
    private static var defaults: UserDefaults { UserDefaults(suiteName: UsageShared.appGroup) ?? .standard }

    static var period: UsagePeriod {
        get { UsagePeriod(rawValue: defaults.string(forKey: "usage.period") ?? "") ?? .week }
        set { defaults.set(newValue.rawValue, forKey: "usage.period") }
    }

    static var scope: UsageScope {
        get { UsageScope(rawValue: defaults.string(forKey: "usage.scope") ?? "") ?? .all }
        set { defaults.set(newValue.rawValue, forKey: "usage.scope") }
    }

    /// Projets à ignorer (sous-chaînes du dossier, ex. un projet clos) :
    /// `defaults write <App Group> usage.excludedProjects -array mon-projet`.
    static var excludedProjects: [String] { defaults.stringArray(forKey: "usage.excludedProjects") ?? [] }

    /// Budget mensuel en dollars ; `nil` : pas de budget, seul le quota sert de seuil.
    static var monthlyBudget: Double? {
        get { (defaults.object(forKey: "usage.budget") as? Double).flatMap { $0 > 0 ? $0 : nil } }
        set { if let v = newValue, v > 0 { defaults.set(v, forKey: "usage.budget") } else { defaults.removeObject(forKey: "usage.budget") } }
    }

    /// Notifications de dépassement projeté et teinte de la barre des menus (désactivées par défaut).
    static var forecastAlerts: Bool {
        get { defaults.bool(forKey: "usage.forecastAlerts") }
        set { defaults.set(newValue, forKey: "usage.forecastAlerts") }
    }

    static let widgetKind = "UsageClaude"
}

struct SetUsagePeriodIntent: AppIntent {
    static let title: LocalizedStringResource = "Période d'usage"
    @Parameter(title: "Période") var period: String

    init() {}
    init(_ p: UsagePeriod) { period = p.rawValue }

    func perform() async throws -> some IntentResult {
        guard let p = UsagePeriod(rawValue: period) else { throw StoreError.sqlite(String(localized: "période inconnue : \(period)")) }
        UsageSettings.period = p
        return .result()
    }
}

struct ToggleUsageScopeIntent: AppIntent {
    static let title: LocalizedStringResource = "Tout ou sessions humaines"

    init() {}

    func perform() async throws -> some IntentResult {
        UsageSettings.scope = UsageSettings.scope == .all ? .human : .all
        return .result()
    }
}

// MARK: Couleurs (validées : skill dataviz, mode clair et sombre)

enum UsagePalette {
    /// Ordre fixe des séries : la couleur suit la famille, jamais son rang.
    static let order = ["Opus", "Fable", "Sonnet", "Haiku", UsageStore.otherModels]

    /// Opus, la série dominante, est à l'encre : gris clair (sombre) ou anthracite (clair), distinct du gris moyen
    /// d'« Autres » ; les autres familles gardent une teinte.
    static func color(_ family: String, _ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        return switch family {
        case "Opus": Color(hex: dark ? 0xD8D8DC : 0x48484A)
        case "Fable": Color(hex: dark ? 0xE76624 : 0xF47230)
        case "Sonnet": Color(hex: dark ? 0x9887EF : 0x6A4CE2)
        case "Haiku": Color(hex: dark ? 0x00A888 : 0x00B894)
        default: Color(hex: dark ? 0x8E8E93 : 0x8A8A8E)
        }
    }

    /// Encre des données à une seule série : la couleur du texte (blanc en sombre, noir en clair).
    /// Aucun bleu dans l'app Usage : widget, popover et fenêtre Analyse partagent la même encre.
    static let ink = Color.primary

    static let warning = Color(hex: 0xFBB315)
    static let critical = Color(hex: 0xDC3C3D)

    /// Types de tokens : teintes catégorielles hors de celles des modèles (magenta, jaune, neutre, vert),
    /// ordre validé par `validate_palette.js` en clair et en sombre. « Entrée » est le neutre : c'est le plus petit poste.
    static func kind(_ k: TokenKind, _ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        return switch k {
        case .cacheRead: Color(hex: dark ? 0xE24D8B : 0xEE7FAC)
        case .cacheWrite: Color(hex: dark ? 0xD28E05 : 0xF2A600)
        case .input: Color(hex: dark ? 0x8E8E93 : 0x8A8A8E)
        case .output: Color(hex: dark ? 0x0AAC23 : 0x008A17)
        }
    }

    static func sorted(_ families: [String]) -> [String] {
        families.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: Formats

/// Formats de la locale courante (séparateurs, %), textes via le catalogue. Les coûts restent en dollars :
/// c'est l'équivalent au tarif de l'API, quelle que soit la monnaie de l'utilisateur.
enum Fmt {
    static func calls(_ n: Int) -> String { String(localized: "\(n) appels") }
    static func sessions(_ n: Int) -> String { String(localized: "\(n) sessions") }
    static func projects(_ n: Int) -> String { String(localized: "\(n) projets") }

    static func money(_ x: Double) -> String {
        let a = abs(x)
        return money(x, digits: a == 0 || a >= 100 ? 0 : a >= 10 ? 1 : 2)
    }

    /// Graduation d'axe : pas de décimale inutile (« 50 $ », pas « 50,0 $ »).
    static func axisMoney(_ x: Double) -> String {
        x == x.rounded() ? money(x, digits: 0) : money(x)
    }

    private static func money(_ x: Double, digits: Int) -> String {
        if x < 0 { return "−" + money(-x, digits: digits) }
        let amount = x.formatted(.number.precision(.fractionLength(digits)))
        return String(localized: "\(amount)\u{202F}$", comment: "Montant en dollars US ; la place du symbole suit la langue")
    }

    static func tokens(_ x: Double) -> String {
        switch x {
        case 1e9...: (x / 1e9).formatted(.number.precision(.fractionLength(1))) + "\u{202F}G"
        case 1e6...: (x / 1e6).formatted(.number.precision(.fractionLength(x >= 1e8 ? 0 : 1))) + "\u{202F}M"
        case 1e3...: (x / 1e3).formatted(.number.precision(.fractionLength(0))) + "k"
        default: x.formatted(.number.precision(.fractionLength(0)))
        }
    }

    static func percent(_ x: Double) -> String {
        x.formatted(.percent.precision(.fractionLength(0)))
    }

    /// Petites parts lisibles : « 23 % », « 7,3 % », « < 0,1 % », « – » à zéro.
    static func finePercent(_ x: Double) -> String {
        if x <= 0 { return "–" }
        if x < 0.0005 { return "< " + 0.001.formatted(.percent.precision(.fractionLength(1))) }
        return x.formatted(.percent.precision(.fractionLength(x >= 0.0995 ? 0 : 1)))
    }

    /// Part du quota hebdomadaire d'un projet, pour une infobulle ; rien sans relevé.
    static func quotaLine(_ x: Double) -> [String] {
        x > 0 ? [String(localized: "\(finePercent(x)) du quota hebdo")] : []
    }

    /// Variation vers la période précédente : flèche + pourcentage (jamais la couleur seule).
    static func delta(_ now: Double, _ before: Double?) -> String {
        guard let before else { return String(localized: "historique court") }
        guard before > 0.005 else { return now > 0 ? String(localized: "nouveau") : "–" }
        let r = now / before - 1
        let arrow = r > 0.02 ? "↑" : r < -0.02 ? "↓" : "→"
        return arrow + " " + percent(abs(r))
    }

    static func age(_ date: Date?, now: Date) -> String {
        guard let date else { return String(localized: "jamais scanné") }
        return age(now.timeIntervalSince(date))
    }

    static func age(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        if m < 1 { return String(localized: "à l'instant") }
        if m < 60 { return String(localized: "il y a \(m) min") }
        return m < 48 * 60 ? String(localized: "il y a \(m / 60) h") : String(localized: "il y a \(m / 1440) j")
    }

    /// Jours de la semaine du lundi au dimanche (ordre des tableaux du rapport), dans la langue de l'app.
    static func weekdays(_ style: KeyPath<Calendar, [String]>) -> [String] {
        let symbols = Calendar.current[keyPath: style] // dimanche en premier
        return Array(symbols[1...] + symbols[..<1])
    }
}

// MARK: Module

extension View {
    /// Carte d'un module de graphe : fond ghost au radius interne.
    func usageModule() -> some View {
        padding(7).background(.primary.opacity(0.05), in: .rect(cornerRadius: Theme.inner))
    }
}

// MARK: Briques

struct ModuleTitle: View {
    let text: LocalizedStringKey
    var trailing: String = ""
    var body: some View {
        HStack {
            Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            Spacer()
            if !trailing.isEmpty { Text(trailing).font(.system(size: 10)).foregroundStyle(.tertiary) }
        }
    }
}

/// En-tête : titre, fraîcheur des données, période et périmètre (boutons du widget).
struct UsageHeader: View {
    let report: UsageReport
    var showControls = true

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chart.bar.xaxis").foregroundStyle(.secondary).font(.system(size: 11, weight: .semibold))
            Text("Usage").font(.system(size: 12, weight: .semibold))
            Text(Fmt.age(report.lastScan, now: report.now)).font(.system(size: 10)).foregroundStyle(.tertiary)
                .lineLimit(1).layoutPriority(-1)
            Spacer(minLength: 4)
            if showControls {
                HStack(spacing: 1) {
                    ForEach(UsagePeriod.allCases, id: \.self) { p in
                        Button(intent: SetUsagePeriodIntent(p)) {
                            Text(p.label.replacingOccurrences(of: " ", with: "\u{2009}"))
                                .font(.system(size: 10, weight: p == report.period ? .semibold : .regular))
                                .foregroundStyle(p == report.period ? AnyShapeStyle(UsagePalette.ink) : AnyShapeStyle(.secondary))
                                .fixedSize()
                                .padding(.horizontal, 4).padding(.vertical, 2)
                                .background(p == report.period ? UsagePalette.ink.opacity(0.14) : .clear, in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button(intent: ToggleUsageScopeIntent()) {
                    HStack(spacing: 3) {
                        Image(systemName: report.scope == .human ? "person.fill" : "person.2.fill")
                        Text(report.scope.label)
                    }
                    .fixedSize()
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(report.scope == .human ? AnyShapeStyle(UsagePalette.ink) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.primary.opacity(0.06), in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct KPI: View {
    let label: LocalizedStringKey
    let value: String
    var detail: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            if !detail.isEmpty {
                Text(detail).font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct KPIRow: View {
    let report: UsageReport
    var body: some View {
        HStack(spacing: 8) {
            KPI(label: "Coût \(report.period.label)", value: Fmt.money(report.cost), detail: Fmt.delta(report.cost, report.previousCost))
            KPI(label: "Contexte / appel", value: Fmt.tokens(report.avgContext), detail: String(localized: "pic \(Fmt.tokens(report.peakContext))"))
            KPI(label: "Cache lu", value: Fmt.percent(report.cacheShare), detail: String(localized: "\(Fmt.tokens(report.totalTokens)) tokens"))
            KPI(label: "Appels", value: report.calls.formatted(.number),
                detail: String(localized: "\((report.calls - report.mainCalls).formatted(.number)) agents"))
        }
    }
}

struct ModelLegend: View {
    let report: UsageReport
    var compact = false
    var onSelect: ((String) -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let total = max(report.cost, 0.0001)
        HStack(spacing: 10) {
            ForEach(UsagePalette.sorted(report.models).filter { share($0) >= 0.005 }, id: \.self) { m in
                let c = share(m) * total
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(UsagePalette.color(m, scheme)).frame(width: 8, height: 8)
                    Text(m).foregroundStyle(.primary).fixedSize()
                    if !compact { Text(Fmt.percent(c / total)).foregroundStyle(.secondary).monospacedDigit().fixedSize() }
                }
                .contentShape(.rect)
                .onTapGesture { onSelect?(m) }
                .help(onSelect == nil ? "" : String(localized: "Filtrer sur \(m)"))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10))
    }

    private func share(_ m: String) -> Double {
        report.projects.reduce(0) { $0 + ($1.costByModel[m] ?? 0) } / max(report.cost, 0.0001)
    }
}

// MARK: Graphes

/// Coût empilé par famille de modèle, une barre par tranche : l'usage vient par rafales, une aire lissée mentirait.
struct ModelAreaChart: View {
    let report: UsageReport
    var hover = ChartHover.none
    var xLabels = 5
    /// Commencer au premier jour d'historique plutôt qu'au début de la période (popover : pas de largeur vide).
    var fromHistory = false
    @Environment(\.colorScheme) private var scheme

    private var buckets: [UsageBucket] {
        guard fromHistory, let h = report.historyStart else { return report.buckets }
        let kept = report.buckets.filter { $0.end > h }
        return kept.isEmpty ? report.buckets : kept
    }

    var body: some View {
        let models = UsagePalette.sorted(report.models)
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        let shown = buckets
        Chart {
            ForEach(stackSegments(shown, keys: models) { $0.costByModel[$1] ?? 0 }) { s in
                RectangleMark(xStart: .value("Début", s.start), xEnd: .value("Fin", s.end),
                              yStart: .value("Bas", s.low), yEnd: .value("Haut", s.high))
                    .foregroundStyle(by: .value("Modèle", s.key))
                    .cornerRadius(1.5)
                    .opacity(hovered == nil || hovered?.start == s.bucket ? 1 : 0.4)
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(.clear)
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { BucketTooltip(bucket: b) }
                    }
            }
        }
        .chartForegroundStyleScale(domain: models, range: models.map { UsagePalette.color($0, scheme) })
        .chartXScale(domain: (shown.first?.start ?? report.seriesStart)...report.seriesEnd)
        .chartLegend(.hidden)
        .modifier(TimeAxes(report: report, xLabels: xLabels))
        .modifier(SelectionModifier(selection: hover.date))
    }
}

struct BucketTooltip: View {
    let bucket: UsageBucket
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let b = bucket
        ChartTooltip(
            title: Fmt.span(b.start, b.end),
            rows: UsagePalette.sorted(Array(b.costByModel.keys)).filter { (b.costByModel[$0] ?? 0) > 0.005 }.map { m in
                .init(color: UsagePalette.color(m, scheme), label: m, value: Fmt.money(b.costByModel[m] ?? 0))
            },
            footer: b.calls == 0 ? [String(localized: "Aucun appel")]
                : [String(localized: "\(Fmt.calls(b.calls)) · ctx moyen \(Fmt.tokens(b.avgContext))"),
                   String(localized: "Cache : \(Fmt.signedMoney(b.cacheNet)) évités")],
            width: 190
        )
    }
}

/// Contexte relu par appel du thread principal, avec les seuils du harnais (220k orange, 250k handoff).
struct ContextLineChart: View {
    let report: UsageReport
    var hover = ChartHover.none

    var body: some View {
        let points = segments
        let top = max(270_000, (points.map(\.bucket.avgContext).max() ?? 0) * 1.1)
        let hovered = hover.date?.wrappedValue.flatMap(report.bucket(at:))
        Chart {
            // Une tranche sans appel coupe la ligne : on ne relie pas deux sessions séparées par du vide.
            ForEach(points, id: \.bucket.start) { p in
                LineMark(x: .value("Date", p.bucket.mid), y: .value("Contexte", p.bucket.avgContext), series: .value("Segment", p.segment))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                PointMark(x: .value("Date", p.bucket.mid), y: .value("Contexte", p.bucket.avgContext))
                    .foregroundStyle(p.bucket.avgContext > 220_000 ? UsagePalette.warning : UsagePalette.ink)
                    .symbolSize(hovered?.start == p.bucket.start ? 34 : 10)
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.mid))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip {
                            ChartTooltip(title: Fmt.span(b.start, b.end), rows: b.mainCalls == 0 ? [.init(label: String(localized: "Aucun appel principal"), value: "")] : [
                                .init(color: UsagePalette.ink, label: String(localized: "Moyenne / appel"), value: Fmt.tokens(b.avgContext)),
                                .init(label: String(localized: "Pic"), value: Fmt.tokens(b.contextMax)),
                                .init(color: UsagePalette.warning, label: String(localized: "Appels > 220k"), value: "\(b.contextOver) / \(b.mainCalls)"),
                            ], footer: [String(localized: "Thread principal seulement ; handoff à 250k")])
                        }
                    }
            }
            RuleMark(y: .value("Seuil", 220_000))
                .foregroundStyle(UsagePalette.warning.opacity(0.8))
                .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            RuleMark(y: .value("Handoff", 250_000))
                .foregroundStyle(UsagePalette.critical.opacity(0.8))
                .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
        }
        .chartYScale(domain: 0...top)
        .chartXScale(domain: report.seriesStart...report.seriesEnd)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [100_000, 200_000]) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                if hover.date != nil, let d = v.as(Double.self) { AxisValueLabel { Text(Fmt.tokens(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis(.hidden)
        .modifier(SelectionModifier(selection: hover.date))
    }

    private var segments: [(bucket: UsageBucket, segment: Int)] {
        var out: [(UsageBucket, Int)] = []
        var seg = 0
        var previousEmpty = true
        for b in report.buckets {
            if b.mainCalls > 0 {
                if previousEmpty { seg += 1 }
                out.append((b, seg))
                previousEmpty = false
            } else {
                previousEmpty = true
            }
        }
        return out
    }
}

/// Quand : coût par jour × heure sur 7 jours, rampe d'une seule teinte (accent).
struct HeatmapView: View {
    let report: UsageReport
    var interactive = false
    @State private var hoverPoint: CGPoint?
    private let days = Fmt.weekdays(\.veryShortStandaloneWeekdaySymbols)
    private let dayNames = Fmt.weekdays(\.standaloneWeekdaySymbols)

    private static func cell(at p: CGPoint?, labelW: CGFloat, cw: CGFloat, ch: CGFloat) -> (d: Int, h: Int)? {
        guard let p, p.x >= labelW else { return nil }
        let h = Int((p.x - labelW) / cw), d = Int(p.y / ch)
        return (0..<24).contains(h) && (0..<7).contains(d) ? (d, h) : nil
    }

    var body: some View {
        let peak = max(report.heatmap.flatMap { $0 }.max() ?? 0, 0.0001)
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geo in
                let labelW: CGFloat = 9
                let gap: CGFloat = 1.5
                let cw = (geo.size.width - labelW - gap * 23) / 24
                let ch = (geo.size.height - gap * 6) / 7
                let cell = Self.cell(at: hoverPoint, labelW: labelW, cw: cw + gap, ch: ch + gap)
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, _ in
                        for d in 0..<7 {
                            for h in 0..<24 {
                                let v = report.heatmap[d][h]
                                let rect = CGRect(x: labelW + CGFloat(h) * (cw + gap), y: CGFloat(d) * (ch + gap), width: cw, height: ch)
                                let o: Double = v <= 0 ? 0.05 : 0.14 + 0.86 * (v / peak).squareRoot()
                                let crossed = cell.map { $0.d == d || $0.h == h } ?? true
                                let fill: Color = v <= 0 ? .primary.opacity(o) : UsagePalette.ink.opacity(crossed ? o : o * 0.55)
                                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(fill))
                                if let c = cell, c.d == d, c.h == h {
                                    ctx.stroke(Path(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), cornerRadius: 2), with: .color(.primary.opacity(0.85)), lineWidth: 1)
                                }
                            }
                            ctx.draw(Text(days[d]).font(.system(size: 7)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 3, y: CGFloat(d) * (ch + gap) + ch / 2))
                        }
                    }
                    if interactive {
                        HoverTooltipOverlay(location: cell == nil ? nil : hoverPoint, size: geo.size, width: 170) {
                            if let c = cell {
                                let v = report.heatmap[c.d][c.h]
                                let dayTotal = report.heatmap[c.d].reduce(0, +)
                                ChartTooltip(title: String(localized: "\(dayNames[c.d]) · \(c.h) h – \(c.h + 1) h"),
                                             rows: [.init(color: UsagePalette.ink, label: String(localized: "Coût"), value: Fmt.money(v)),
                                                    .init(label: String(localized: "Journée entière"), value: Fmt.money(dayTotal))],
                                             footer: v > 0 ? [String(localized: "Projet principal : \(report.heatmapTop[c.d][c.h])")]
                                                 : [String(localized: "Aucun appel")],
                                             width: 170)
                            }
                        }
                    }
                }
                .contentShape(.rect)
                .onContinuousHover { phase in
                    guard interactive else { return }
                    if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil }
                }
            }
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    Text(verbatim: "\(h)h").font(.system(size: 7.5)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.leading, 9)
        }
    }
}

/// Où : coût par projet, barres empilées par modèle, valeur en bout de barre.
struct ProjectBars: View {
    let report: UsageReport
    var limit = 5
    var interactive = false
    var onSelectProject: ((String) -> Void)?
    @State private var hovered: String?
    @State private var hoverPoint: CGPoint?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let projects = Array(report.projects.prefix(limit))
        let peak = max(projects.map(\.cost).max() ?? 0, 0.0001)
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(projects) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(p.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                if interactive, p.quota > 0 {
                                    Text("\(Fmt.finePercent(p.quota)) hebdo").foregroundStyle(.tertiary).monospacedDigit()
                                }
                                Text(Fmt.money(p.cost)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .font(.system(size: 9.5))
                            GeometryReader { bar in
                                HStack(spacing: 1) {
                                    ForEach(UsagePalette.sorted(Array(p.costByModel.keys)), id: \.self) { m in
                                        let w = bar.size.width * (p.costByModel[m] ?? 0) / peak
                                        if w >= 1 {
                                            RoundedRectangle(cornerRadius: 1.5).fill(UsagePalette.color(m, scheme)).frame(width: max(w - 1, 1))
                                        }
                                    }
                                }
                            }
                            .frame(height: 4)
                        }
                        .opacity(hovered == nil || hovered == p.name ? 1 : 0.4)
                        .contentShape(.rect)
                        .onHover { inside in
                            guard interactive else { return }
                            hovered = inside ? p.name : (hovered == p.name ? nil : hovered)
                        }
                        .onTapGesture { if interactive, p.name != UsageStore.otherProjects { onSelectProject?(p.name) } }
                    }
                    Spacer(minLength: 0)
                }
                if interactive {
                    HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 200) {
                        if let p = projects.first(where: { $0.name == hovered }) { tooltip(p) }
                    }
                }
            }
            .onContinuousHover { phase in
                guard interactive else { return }
                if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil; hovered = nil }
            }
        }
    }

    private func tooltip(_ p: ProjectCost) -> some View {
        ChartTooltip(
            title: String(localized: "\(p.name) · \(Fmt.percent(p.cost / max(report.cost, 0.0001))) du total"),
            rows: UsagePalette.sorted(Array(p.costByModel.keys)).filter { (p.costByModel[$0] ?? 0) > 0.005 }.map { m in
                .init(color: UsagePalette.color(m, scheme), label: m, value: Fmt.money(p.costByModel[m] ?? 0))
            },
            footer: [String(localized: "\(Fmt.sessions(p.sessions)) · \(Fmt.calls(p.mainCalls + p.subCalls)) · \(Fmt.percent(p.cost > 0 ? p.subCost / p.cost : 0)) subagents")]
                + Fmt.quotaLine(p.quota)
                + (p.name == UsageStore.otherProjects ? [] : [String(localized: "Clic : filtrer sur ce projet")]),
            width: 200
        )
    }
}

/// Pourquoi : flux projets → modèles → types de tokens, en dollars.
/// Survol : le chemin du nœud survolé reste plein, le reste s'efface. Clic sur un projet ou un modèle : filtre.
struct FlowView: View {
    let report: UsageReport
    var interactive = false
    var onSelectProject: ((String) -> Void)?
    var onSelectModel: ((String) -> Void)?
    @State private var hoverPoint: CGPoint?
    @Environment(\.colorScheme) private var scheme

    private enum Column { case project, model, kind }

    private struct Node {
        let key: String
        let column: Column
        let value: Double
        let rect: CGRect
    }

    private struct Layout {
        var nodes: [Node] = []
        func node(at p: CGPoint) -> Node? { nodes.first { $0.rect.insetBy(dx: -8, dy: -2).contains(p) } }
        func rect(_ key: String, _ c: Column) -> CGRect? { nodes.first { $0.key == key && $0.column == c }?.rect }
        func value(_ key: String, _ c: Column) -> Double { nodes.first { $0.key == key && $0.column == c }?.value ?? 0 }
    }

    private let nodeW: CGFloat = 6
    private let gap: CGFloat = 5
    private let labelW: CGFloat = 104

    private var projects: [String] { report.projects.map(\.name) }
    private var models: [String] { UsagePalette.sorted(Array(Set(report.flows.map(\.model)))) }
    private var total: Double { max(report.flows.reduce(0) { $0 + $1.cost }, 0.0001) }

    private func xs(_ size: CGSize) -> [CGFloat] { [labelW, (size.width - nodeW) / 2, size.width - labelW - nodeW] }

    private func layout(_ size: CGSize) -> Layout {
        var out = Layout()
        let x = xs(size)
        func column(_ keys: [String], _ c: Column, _ value: (String) -> Double) {
            let present = keys.filter { value($0) > 0 }
            let usable = size.height - gap * CGFloat(max(present.count - 1, 0))
            var y: CGFloat = 0
            for k in present {
                let h = max(usable * value(k) / total, 1.5)
                out.nodes.append(Node(key: k, column: c, value: value(k),
                                      rect: CGRect(x: x[c == .project ? 0 : c == .model ? 1 : 2], y: y, width: nodeW, height: h)))
                y += h + gap
            }
        }
        column(projects, .project) { p in report.flows.filter { $0.project == p }.reduce(0) { $0 + $1.cost } }
        column(models, .model) { m in report.flows.filter { $0.model == m }.reduce(0) { $0 + $1.cost } }
        column(TokenKind.allCases.map(\.rawValue), .kind) { k in report.flows.filter { $0.kind.rawValue == k }.reduce(0) { $0 + $1.cost } }
        return out
    }

    /// Le flux passe-t-il par le nœud survolé ?
    private func touches(_ f: UsageFlow, _ n: Node?) -> Bool {
        guard let n else { return true }
        return switch n.column {
        case .project: f.project == n.key
        case .model: f.model == n.key
        case .kind: f.kind.rawValue == n.key
        }
    }

    var body: some View {
        GeometryReader { geo in
            let l = layout(geo.size)
            let hovered = interactive ? hoverPoint.flatMap(l.node(at:)) : nil
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in draw(ctx, size, l, hovered) }
                if interactive {
                    HoverTooltipOverlay(location: hovered == nil ? nil : hoverPoint, size: geo.size, width: 200) {
                        if let n = hovered { tooltip(n) }
                    }
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                guard interactive else { return }
                if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil }
            }
            .onTapGesture { p in
                guard interactive, let n = l.node(at: p) else { return }
                if n.column == .project, n.key != UsageStore.otherProjects { onSelectProject?(n.key) }
                if n.column == .model { onSelectModel?(n.key) }
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ l: Layout, _ hovered: Node?) {
        let x = xs(size)
        func ribbon(x0: CGFloat, y0: CGFloat, x1: CGFloat, y1: CGFloat, h0: CGFloat, h1: CGFloat) -> Path {
            var p = Path()
            let mx = (x0 + x1) / 2
            p.move(to: CGPoint(x: x0, y: y0))
            p.addCurve(to: CGPoint(x: x1, y: y1), control1: CGPoint(x: mx, y: y0), control2: CGPoint(x: mx, y: y1))
            p.addLine(to: CGPoint(x: x1, y: y1 + h1))
            p.addCurve(to: CGPoint(x: x0, y: y0 + h0), control1: CGPoint(x: mx, y: y1 + h1), control2: CGPoint(x: mx, y: y0 + h0))
            p.closeSubpath()
            return p
        }
        func flows(_ match: (UsageFlow) -> Bool) -> (Double, Bool) {
            let fs = report.flows.filter(match)
            return (fs.reduce(0) { $0 + $1.cost }, fs.contains { touches($0, hovered) })
        }
        // Projets → modèles : rubans à la couleur du modèle.
        var outP: [String: CGFloat] = [:], inM: [String: CGFloat] = [:]
        for p in projects { for m in models {
            let (v, lit) = flows { $0.project == p && $0.model == m }
            guard v > 0, let pr = l.rect(p, .project), let mr = l.rect(m, .model) else { continue }
            let h0 = pr.height * v / l.value(p, .project), h1 = mr.height * v / l.value(m, .model)
            let path = ribbon(x0: x[0] + nodeW, y0: pr.minY + outP[p, default: 0], x1: x[1], y1: mr.minY + inM[m, default: 0], h0: h0, h1: h1)
            ctx.fill(path, with: .color(UsagePalette.color(m, scheme).opacity(hovered == nil ? 0.32 : lit ? 0.6 : 0.06)))
            outP[p, default: 0] += h0
            inM[m, default: 0] += h1
        } }
        // Modèles → types de tokens.
        var outM: [String: CGFloat] = [:], inK: [String: CGFloat] = [:]
        for m in models { for k in TokenKind.allCases {
            let (v, lit) = flows { $0.model == m && $0.kind == k }
            guard v > 0, let mr = l.rect(m, .model), let kr = l.rect(k.rawValue, .kind) else { continue }
            let h0 = mr.height * v / l.value(m, .model), h1 = kr.height * v / l.value(k.rawValue, .kind)
            let path = ribbon(x0: x[1] + nodeW, y0: mr.minY + outM[m, default: 0], x1: x[2], y1: kr.minY + inK[k.rawValue, default: 0], h0: h0, h1: h1)
            ctx.fill(path, with: .color(UsagePalette.color(m, scheme).opacity(hovered == nil ? 0.22 : lit ? 0.5 : 0.05)))
            outM[m, default: 0] += h0
            inK[k.rawValue, default: 0] += h1
        } }
        // Nœuds et étiquettes (texte en encre de texte, jamais à la couleur de la série).
        for n in l.nodes {
            let color: Color = switch n.column {
            case .project: .primary.opacity(0.45)
            case .model: UsagePalette.color(n.key, scheme)
            case .kind: UsagePalette.kind(TokenKind(rawValue: n.key)!, scheme)
            }
            let lit = hovered == nil || hovered?.key == n.key || report.flows.contains { touches($0, hovered) && touches($0, n) }
            ctx.fill(Path(roundedRect: n.rect, cornerRadius: 2), with: .color(color.opacity(lit ? 1 : 0.3)))
            guard n.rect.height >= 7 else { continue }
            let label = n.column == .model ? Text(verbatim: n.key).font(.system(size: 9, weight: .semibold))
                : Text(verbatim: "\(name(n))  \(Fmt.money(n.value))").font(.system(size: 9))
            let at: (CGPoint, UnitPoint) = switch n.column {
            case .project: (CGPoint(x: n.rect.minX - 4, y: n.rect.midY), .trailing)
            case .model, .kind: (CGPoint(x: n.rect.maxX + 4, y: n.rect.midY), .leading)
            }
            ctx.draw(label.foregroundStyle(.primary.opacity(lit ? 1 : 0.35)), at: at.0, anchor: at.1)
        }
    }

    private func tooltip(_ n: Node) -> some View {
        let fs = report.flows.filter { touches($0, n) }
        let rows: [ChartTooltip.Row]
        switch n.column {
        case .project, .kind:
            rows = UsagePalette.sorted(Array(Set(fs.map(\.model)))).map { m in
                .init(color: UsagePalette.color(m, scheme), label: m, value: Fmt.money(fs.filter { $0.model == m }.reduce(0) { $0 + $1.cost }))
            }
        case .model:
            rows = TokenKind.allCases.reversed().map { k in
                .init(color: UsagePalette.kind(k, scheme), label: k.label, value: Fmt.money(fs.filter { $0.kind == k }.reduce(0) { $0 + $1.cost }))
            }
        }
        let hint = n.column == .kind || n.key == UsageStore.otherProjects ? [] : [String(localized: "Clic : filtrer sur \(n.key)")]
        return ChartTooltip(title: "\(name(n)) · \(Fmt.money(n.value)) · \(Fmt.percent(n.value / total))", rows: rows, footer: hint, width: 200)
    }

    /// Texte d'un nœud : les types de tokens ont une clé interne et un libellé traduit.
    private func name(_ n: Node) -> String {
        n.column == .kind ? TokenKind(rawValue: n.key)!.label : n.key
    }
}

/// Coût du jour face à la moyenne des 7 jours précédents : un tour = la moyenne.
struct TodayRing: View {
    let today: Double
    let average: Double

    var body: some View {
        let ratio = average > 0 ? today / average : (today > 0 ? 1 : 0)
        ZStack {
            Circle().stroke(.primary.opacity(0.08), lineWidth: 5)
            Circle().trim(from: 0, to: min(ratio, 1))
                .stroke(UsagePalette.ink, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if ratio > 1 {
                Circle().trim(from: 0, to: min(ratio - 1, 1))
                    .stroke(UsagePalette.warning, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(7)
            }
            Text(verbatim: ratio.formatted(.number.precision(.fractionLength(ratio < 10 ? 1 : 0))) + "×")
                .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }
}

struct Sparkline: View {
    let values: [Double]

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                AreaMark(x: .value("h", i), y: .value("$", v))
                    .foregroundStyle(LinearGradient(colors: [UsagePalette.ink.opacity(0.35), UsagePalette.ink.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("h", i), y: .value("$", v))
                    .foregroundStyle(UsagePalette.ink).lineStyle(StrokeStyle(lineWidth: 1.5)).interpolationMethod(.monotone)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXScale(domain: 0...max(values.count - 1, 1))
    }
}

extension UsageQuota.Gauge {
    var label: String { span == .fiveHour ? String(localized: "5 h") : String(localized: "7 j") }

    var color: Color {
        switch level {
        case .normal: UsagePalette.ink
        case .warning: UsagePalette.warning
        case .critical: UsagePalette.critical
        }
    }

    /// Heure du prochain reset ; la fenêtre de 7 j donne le jour, et l'heure si `short` est faux.
    func reset(short: Bool) -> String? {
        guard let r = resetsAt else { return nil }
        let when = switch span {
        case .fiveHour: r.formatted(.dateTime.hour().minute())
        case .sevenDay: short ? r.formatted(.dateTime.weekday(.abbreviated)) : r.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return String(localized: "↻ \(when)")
    }
}

/// Part consommée, et un trait au temps écoulé de la fenêtre : la barre qui dépasse le trait
/// consomme plus vite que le temps ne passe.
struct QuotaLinear: View {
    let gauge: UsageQuota.Gauge

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.16)).frame(height: 4)
                Capsule().fill(gauge.color).frame(width: max(g.size.width * gauge.used, 4), height: 4)
                if let e = gauge.elapsed {
                    Rectangle().fill(.primary.opacity(0.75)).frame(width: 1.5, height: 9)
                        .offset(x: g.size.width * e - 0.75)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 9)
    }
}

struct QuotaRow: View {
    enum Reset { case none, short, full }

    let gauge: UsageQuota.Gauge
    var prefixed = false
    var reset = Reset.full
    var size: CGFloat = 9.5

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: prefixed ? String(localized: "Quota \(gauge.label)") : gauge.label).foregroundStyle(.secondary).fixedSize()
            QuotaLinear(gauge: gauge)
            // Le pourcentage prend la couleur d'alerte : le niveau ne repose pas sur la barre seule.
            Text(verbatim: Fmt.percent(gauge.used)).fontWeight(.semibold).monospacedDigit().fixedSize()
                .foregroundStyle(gauge.level == .normal ? AnyShapeStyle(.primary) : AnyShapeStyle(gauge.color))
            if gauge.isStale {
                Text(verbatim: Fmt.age(gauge.age)).foregroundStyle(.tertiary).fixedSize()
            } else if reset != .none, let r = gauge.reset(short: reset == .short) {
                Text(verbatim: r).foregroundStyle(.tertiary).fixedSize()
            }
        }
        .font(.system(size: size))
        .accessibilityElement(children: .combine)
    }
}

/// Quota 5 h / 7 j : `line` tient sur une ligne sans reset (moyen), `stacked` une ligne par fenêtre
/// (grand), `full` une ligne avec reset et légende du trait (très grand).
struct QuotaStrip: View {
    enum Style { case line, stacked, full }

    let gauges: [UsageQuota.Gauge]
    var style = Style.line

    var body: some View {
        switch style {
        case .line:
            HStack(spacing: 14) { ForEach(gauges) { QuotaRow(gauge: $0, prefixed: true, reset: .none) } }
        case .stacked:
            VStack(spacing: 2) { ForEach(gauges) { QuotaRow(gauge: $0, prefixed: true) } }
        case .full:
            HStack(spacing: 14) {
                Text("Quota").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase).fixedSize()
                ForEach(gauges) { QuotaRow(gauge: $0) }
                HStack(spacing: 3) {
                    Rectangle().fill(.primary.opacity(0.75)).frame(width: 1.5, height: 8)
                    Text("temps écoulé de la fenêtre")
                }
                .font(.system(size: 9)).foregroundStyle(.tertiary).fixedSize()
                .accessibilityHidden(true)
            }
        }
    }
}

/// Erreurs visibles : modèle sans tarif, base vide.
struct UsageNotice: View {
    let report: UsageReport
    var body: some View {
        if !report.unpriced.isEmpty {
            Label("Sans tarif : \(report.unpriced.joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// MARK: Tailles du widget

struct UsageSmallView: View {
    let report: UsageReport

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Aujourd'hui").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(Fmt.money(report.todayCost)).font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text("moy. 7 j \(Fmt.money(report.dailyAverage))").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 2)
                TodayRing(today: report.todayCost, average: report.dailyAverage).frame(width: 42, height: 42)
            }
            Spacer(minLength: 2)
            let gauges = report.quota?.gauges(now: report.now) ?? []
            if gauges.isEmpty {
                Sparkline(values: report.lastDay).frame(height: 40)
                HStack {
                    Text("24 h").font(.system(size: 8.5)).foregroundStyle(.tertiary)
                    Spacer()
                    Text("ctx \(Fmt.tokens(report.avgContext))").font(.system(size: 8.5)).foregroundStyle(.secondary).monospacedDigit()
                }
            } else {
                Sparkline(values: report.lastDay).frame(height: 26)
                VStack(spacing: 3) { ForEach(gauges) { QuotaRow(gauge: $0, reset: .short, size: 9) } }
            }
        }
    }
}

struct UsageMediumView: View {
    let report: UsageReport
    var showControls = true

    var body: some View {
        let gauges = report.quota?.gauges(now: report.now) ?? []
        VStack(alignment: .leading, spacing: 6) {
            UsageHeader(report: report, showControls: showControls)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    KPI(label: "Coût \(report.period.label)", value: Fmt.money(report.cost), detail: Fmt.delta(report.cost, report.previousCost))
                    KPI(label: "Contexte / appel", value: Fmt.tokens(report.avgContext))
                    // Le quota prend la place du cache lu, qui reste dans les grands formats.
                    if gauges.isEmpty { KPI(label: "Cache lu", value: Fmt.percent(report.cacheShare)) }
                }
                .frame(width: 92)
                VStack(alignment: .leading, spacing: 4) {
                    ModelAreaChart(report: report, xLabels: 3)
                    ModelLegend(report: report, compact: true)
                }
                .usageModule()
            }
            if !gauges.isEmpty { QuotaStrip(gauges: gauges, style: .line) }
        }
    }
}

struct UsageLargeView: View {
    let report: UsageReport
    var showControls = true

    var body: some View {
        let gauges = report.quota?.gauges(now: report.now) ?? []
        // Les deux lignes de quota se paient sur la hauteur des graphes, pas sur les KPI.
        let tight = !gauges.isEmpty
        VStack(alignment: .leading, spacing: 7) {
            UsageHeader(report: report, showControls: showControls)
            if tight { QuotaStrip(gauges: gauges, style: .stacked) }
            KPIRow(report: report)
            VStack(alignment: .leading, spacing: 3) {
                ModelAreaChart(report: report).frame(minHeight: tight ? 54 : 74, maxHeight: .infinity)
                ModelLegend(report: report)
            }
            .usageModule()
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    ModuleTitle(text: "Quand", trailing: String(localized: "7 j"))
                    HeatmapView(report: report).frame(height: tight ? 58 : 62)
                }
                .usageModule()
                VStack(alignment: .leading, spacing: 3) {
                    ModuleTitle(text: "Où")
                    ProjectBars(report: report, limit: 3).frame(height: tight ? 58 : 62)
                }
                .usageModule()
            }
            VStack(alignment: .leading, spacing: 2) {
                ModuleTitle(text: "Contexte relu par appel", trailing: String(localized: "seuils 220k · 250k handoff"))
                ContextLineChart(report: report).frame(height: 34)
            }
            .usageModule()
            UsageNotice(report: report)
        }
    }
}

struct UsageXLView: View {
    let report: UsageReport
    var showControls = true

    var body: some View {
        let gauges = report.quota?.gauges(now: report.now) ?? []
        VStack(alignment: .leading, spacing: 8) {
            UsageHeader(report: report, showControls: showControls)
            if !gauges.isEmpty { QuotaStrip(gauges: gauges, style: .full) }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    KPIRow(report: report)
                    VStack(alignment: .leading, spacing: 4) {
                        ModelAreaChart(report: report)
                        ModelLegend(report: report)
                    }
                    .usageModule()
                    VStack(alignment: .leading, spacing: 2) {
                        ModuleTitle(text: "Cumul et projection", trailing: CumulativeChart.caption(report))
                        CumulativeChart(report: report)
                    }
                    .frame(height: 96)
                    .usageModule()
                }
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        ModuleTitle(text: "Pourquoi ça coûte", trailing: String(localized: "projet → modèle → tokens"))
                        FlowView(report: report)
                    }
                    .usageModule()
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            ModuleTitle(text: "Quand", trailing: String(localized: "7 j"))
                            HeatmapView(report: report)
                        }
                        .usageModule()
                        VStack(alignment: .leading, spacing: 4) {
                            ModuleTitle(text: "Où")
                            ProjectBars(report: report, limit: 3)
                        }
                        .usageModule()
                    }
                    .frame(height: 96)
                }
            }
            UsageNotice(report: report)
        }
    }
}

/// Rendu commun widget ↔ démo pour une taille donnée.
struct UsageWidgetContent: View {
    let report: UsageReport
    let family: WidgetFamily
    var showControls = true

    var body: some View {
        switch family {
        case .systemSmall: UsageSmallView(report: report)
        case .systemMedium: UsageMediumView(report: report, showControls: showControls)
        case .systemLarge: UsageLargeView(report: report, showControls: showControls)
        default: UsageXLView(report: report, showControls: showControls)
        }
    }
}
