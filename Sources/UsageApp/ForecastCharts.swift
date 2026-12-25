import Charts
import SwiftUI

// Onglet Prévision et module compact de la Vue d'ensemble.

extension UsageForecast {
    /// « décembre », « cette semaine », « T4 2026 ».
    var label: String { horizon.label(interval, calendar: .current) }

    func when(_ d: Date) -> String {
        horizon.hourly ? d.formatted(.dateTime.hour().minute()) : d.formatted(.dateTime.day().month(.abbreviated))
    }

    /// Fourchette interpolée à une date du cône.
    func band(at t: Date) -> (low: Double, median: Double, high: Double) {
        func v(_ k: KeyPath<Band, Double>) -> Double { Self.value(cone.map { Point(date: $0.date, value: $0[keyPath: k]) }, at: t) }
        return (v(\.low), v(\.median), v(\.high))
    }

    /// Légende courte : fin prévue et fourchette.
    var caption: String {
        String(localized: "≈ \(Fmt.money(end.median)) fin \(label) · 80 % : \(Fmt.money(end.low)) – \(Fmt.money(end.high))")
    }

    var gapText: String { gap.map(Fmt.signedMoney) ?? "–" }

    /// Le sens de l'écart en mots : la couleur seule ne dit rien.
    var gapDetail: String {
        guard let gap, let plan = planNow else { return String(localized: "pas d'historique avant") }
        guard plan > 0.005 else { return "" }
        let r = gap / plan
        if abs(r) < 0.03 { return String(localized: "dans le plan") }
        return r > 0 ? String(localized: "↑ \(Fmt.percent(r)) au-dessus") : String(localized: "↓ \(Fmt.percent(-r)) en dessous")
    }

    /// Budget ramené à l'horizon affiché.
    func budgetAmount(monthly: Double?) -> Double? {
        monthly.map { horizon.budget(monthly: $0, interval: interval) }
    }

    /// État du budget en une phrase : dépassé, dépassement prévu, ou ce qui reste.
    func statusText(_ s: BudgetStatus) -> String {
        let risk = Fmt.percent(s.probability)
        switch s.crossing {
        case .already(let d):
            return String(localized: "Dépassé le \(when(d)) de \(Fmt.money(-s.remaining))")
        case .projected(let d):
            return String(localized: "Dépassement prévu vers le \(when(d)) · probabilité \(risk)")
        case .none:
            let perDay = s.perDay.map { String(localized: "\(Fmt.money($0)) / j possibles") } ?? ""
            return String(localized: "Reste \(Fmt.money(s.remaining)) · \(perDay) · risque \(risk)")
        }
    }
}

extension UsageQuota.Gauge.Level {
    /// Pastille d'état : neutre, jaune, rouge.
    var dot: Color {
        switch self {
        case .normal: Color.primary.opacity(0.35)
        case .warning: UsagePalette.warning
        case .critical: UsagePalette.critical
        }
    }
}

// MARK: Graphe principal

/// Réel (plein), attendu au début de la période (pointillé fin), cône p10–p90 et médiane jusqu'à la fin de l'horizon,
/// période précédente (trait pâle), budget ramené à l'horizon.
struct ForecastChart: View {
    let forecast: UsageForecast
    var budget: Double?
    var compact = false
    var hover = ChartHover.none

    var body: some View {
        let f = forecast
        let hovered = hover.date?.wrappedValue.flatMap { f.interval.contains($0) ? $0 : nil }
        Chart {
            if !compact, let prev = f.previous { previousMarks(prev) }
            if let plan = f.plan { planMarks(plan) }
            coneMarks(f.cone)
            actualMarks(f.actual)
            RuleMark(x: .value("Date", f.now))
                .foregroundStyle(Color.primary.opacity(0.18))
                .lineStyle(StrokeStyle(lineWidth: 1))
            PointMark(x: .value("Date", f.end.date), y: .value("Cumul", f.end.median))
                .foregroundStyle(UsagePalette.ink)
                .symbolSize(compact ? 16 : 22)
            if let budget { budgetMarks(budget) }
            if let t = hovered {
                RuleMark(x: .value("Date", t))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if hover.showsTooltip { tooltip(t) }
                    }
            }
        }
        .chartXScale(domain: f.interval.start...f.interval.end)
        .chartYScale(domain: 0...yTop)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.axisMoney(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: compact ? 5 : 8)) { _ in
                AxisValueLabel(format: f.horizon.hourly ? .dateTime.hour() : .dateTime.day().month(.abbreviated)).font(.system(size: 8.5))
            }
        }
        .modifier(SelectionModifier(selection: hover.date))
    }

    private var yTop: Double {
        let f = forecast
        var values = f.cone.map(\.high) + f.actual.map(\.value) + (f.plan?.map(\.value) ?? [])
        if !compact { values += f.previous?.map(\.value) ?? [] }
        if let budget { values.append(budget) }
        return CumulativeChart.yTop(values)
    }

    @ChartContentBuilder
    private func previousMarks(_ points: [UsageForecast.Point]) -> some ChartContent {
        ForEach(points) { p in
            LineMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", "Précédente"))
                .foregroundStyle(Color.primary.opacity(0.22))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
    }

    @ChartContentBuilder
    private func planMarks(_ points: [UsageForecast.Point]) -> some ChartContent {
        ForEach(points) { p in
            LineMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", "Plan"))
                .foregroundStyle(Color.primary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [1, 3]))
        }
    }

    @ChartContentBuilder
    private func coneMarks(_ cone: [UsageForecast.Band]) -> some ChartContent {
        ForEach(cone) { b in
            AreaMark(x: .value("Date", b.date), yStart: .value("Bas", b.low), yEnd: .value("Haut", b.high), series: .value("Série", "Fourchette"))
                .foregroundStyle(UsagePalette.ink.opacity(0.13))
        }
        ForEach(cone) { b in
            LineMark(x: .value("Date", b.date), y: .value("Cumul", b.median), series: .value("Série", "Médiane"))
                .foregroundStyle(UsagePalette.ink.opacity(0.85))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }

    @ChartContentBuilder
    private func actualMarks(_ points: [UsageForecast.Point]) -> some ChartContent {
        ForEach(points) { p in
            AreaMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", "Réel"))
                .foregroundStyle(LinearGradient(colors: [UsagePalette.ink.opacity(0.24), UsagePalette.ink.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Date", p.date), y: .value("Cumul", p.value), series: .value("Série", "Réel"))
                .foregroundStyle(UsagePalette.ink)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }

    @ChartContentBuilder
    private func budgetMarks(_ amount: Double) -> some ChartContent {
        let crossing = forecast.crossing(amount)
        let color = crossing == .none ? Color.primary.opacity(0.45) : UsagePalette.critical
        RuleMark(y: .value("Budget", amount))
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            .annotation(position: .top, alignment: .leading, spacing: 2) {
                Text("budget \(Fmt.money(amount))").font(.system(size: 8.5, weight: .medium)).foregroundStyle(color)
            }
        if let d = crossing.date {
            PointMark(x: .value("Date", d), y: .value("Budget", amount))
                .foregroundStyle(UsagePalette.critical)
                .symbolSize(compact ? 22 : 34)
        }
    }

    private func tooltip(_ t: Date) -> some View {
        let f = forecast
        var rows: [ChartTooltip.Row] = []
        let plan = f.plan.map { UsageForecast.value($0, at: t) }
        if t <= f.now {
            let real = UsageForecast.value(f.actual, at: t)
            rows.append(.init(color: UsagePalette.ink, label: String(localized: "Réel"), value: Fmt.money(real)))
            if let plan {
                rows.append(.init(color: .secondary, label: String(localized: "Attendu"), value: Fmt.money(plan), dashed: true))
                rows.append(.init(label: String(localized: "Écart"), value: Fmt.signedMoney(real - plan)))
            }
        } else {
            let b = f.band(at: t)
            rows.append(.init(color: UsagePalette.ink, label: String(localized: "Prévu (médiane)"), value: Fmt.money(b.median), dashed: true))
            rows.append(.init(color: UsagePalette.ink.opacity(0.2), label: String(localized: "Fourchette 80 %"),
                              value: "\(Fmt.money(b.low)) – \(Fmt.money(b.high))"))
            if let plan { rows.append(.init(color: .secondary, label: String(localized: "Attendu au départ"), value: Fmt.money(plan), dashed: true)) }
        }
        if let prev = f.previous, t <= prev.last!.date {
            rows.append(.init(color: .secondary.opacity(0.5), label: String(localized: "Période précédente"), value: Fmt.money(UsageForecast.value(prev, at: t))))
        }
        var footer = [String(localized: "Rythme pondéré : \(Fmt.money(f.rate)) / j")]
        if let p = f.planRate { footer[0] += String(localized: " · au départ \(Fmt.money(p)) / j") }
        let title = f.horizon.hourly ? t.formatted(.dateTime.weekday().hour().minute()) : t.formatted(.dateTime.weekday(.wide).day().month())
        return ChartTooltip(title: title, rows: rows, footer: footer, width: 210)
    }
}

/// Clé du graphe principal : la forme de chaque trait, pas seulement sa couleur.
struct ForecastLegend: View {
    let forecast: UsageForecast
    var showsBudget = false

    var body: some View {
        HStack(spacing: 12) {
            item(Capsule().fill(UsagePalette.ink).frame(width: 12, height: 2), "Réel")
            if forecast.plan != nil {
                item(Capsule().stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 3])).frame(width: 12, height: 2),
                     "Attendu au départ")
            }
            item(Capsule().stroke(UsagePalette.ink, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(width: 12, height: 2), "Médiane prévue")
            item(RoundedRectangle(cornerRadius: 2).fill(UsagePalette.ink.opacity(0.18)).frame(width: 12, height: 8), "Fourchette 80 %")
            if forecast.previous != nil {
                item(Capsule().fill(Color.primary.opacity(0.3)).frame(width: 12, height: 1.5), "Période précédente")
            }
            if showsBudget {
                item(Capsule().stroke(UsagePalette.critical, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 12, height: 2), "Budget")
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 9.5)).foregroundStyle(.secondary)
    }

    private func item<S: View>(_ swatch: S, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 4) { swatch; Text(text).lineLimit(1).fixedSize() }
    }
}

// MARK: Indicateurs

/// Fin prévue, réel contre attendu, rythme, budget (modifiable), alertes et fraîcheur du calcul.
struct ForecastPanel: View {
    @Bindable var model: UsageModel
    let forecast: UsageForecast

    var body: some View {
        let f = forecast
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Fin \(f.label) prévue").font(.system(size: 9.5)).foregroundStyle(.secondary)
                Text("≈ \(Fmt.money(f.end.median))").font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("80 % de chances entre \(Fmt.money(f.end.low)) et \(Fmt.money(f.end.high))")
                    .font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                GridRow {
                    stat("Réel à ce jour", Fmt.money(f.actualNow))
                    stat("Attendu à ce jour", f.planNow.map(Fmt.money) ?? "–")
                }
                GridRow {
                    stat("Écart au plan", f.gapText, detail: f.gapDetail)
                    stat("Rythme actuel", String(localized: "\(Fmt.money(f.rate)) / j"),
                         detail: f.planRate.map { String(localized: "au départ \(Fmt.money($0)) / j") } ?? "")
                }
            }
            Divider().opacity(0.5)
            BudgetField(model: model, forecast: f)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                AlertToggle(model: model)
                Spacer(minLength: 4)
                RefreshButton(model: model)
            }
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String, detail: String = "") -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
            if !detail.isEmpty { Text(detail).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

/// Les indicateurs de la prévision en colonne étroite (popover) : fin prévue, écart, rythme, état du budget.
struct ForecastDigest: View {
    let forecast: UsageForecast
    let monthlyBudget: Double?

    var body: some View {
        let f = forecast
        VStack(alignment: .leading, spacing: 7) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Fin \(f.label) prévue").font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                Text("≈ \(Fmt.money(f.end.median))").font(.system(size: 21, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("80 % : \(Fmt.money(f.end.low)) – \(Fmt.money(f.end.high))").font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    stat("Réel à ce jour", Fmt.money(f.actualNow), detail: "")
                    stat("Attendu à ce jour", f.planNow.map(Fmt.money) ?? "–", detail: "")
                }
                GridRow {
                    stat("Écart au plan", f.gapText, detail: f.gapDetail)
                    stat("Rythme actuel", String(localized: "\(Fmt.money(f.rate)) / j"),
                         detail: f.planRate.map { String(localized: "au départ \(Fmt.money($0)) / j") } ?? "")
                }
            }
            Spacer(minLength: 0)
            if let b = monthlyBudget {
                let st = f.budget(monthly: b)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Circle().fill(st.level.dot).frame(width: 6, height: 6)
                    Text(f.statusText(st)).font(.system(size: 9.5)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Budget : à régler dans Analyse › Prévision").font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(2)
            }
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 12.5, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
                .contentTransition(.numericText())
            if !detail.isEmpty { Text(detail).font(.system(size: 8.5)).foregroundStyle(.tertiary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Budget mensuel : un champ, et ce qu'il devient sur l'horizon affiché.
private struct BudgetField: View {
    @Bindable var model: UsageModel
    let forecast: UsageForecast
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Budget mensuel").font(.system(size: 9.5)).foregroundStyle(.secondary)
                TextField("aucun", value: $model.monthlyBudget, format: .number.precision(.fractionLength(0)))
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .focusEffectDisabled()
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(width: 58)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.primary.opacity(focused ? 0.12 : 0.06), in: .rect(cornerRadius: 6))
                Text(verbatim: "$").font(.system(size: 10)).foregroundStyle(.secondary)
                if let b = model.monthlyBudget, forecast.horizon != .month {
                    Text("→ \(Fmt.money(forecast.horizon.budget(monthly: b, interval: forecast.interval))) \(forecast.label)")
                        .font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            status
        }
    }

    @ViewBuilder private var status: some View {
        if let b = model.monthlyBudget {
            let s = forecast.budget(monthly: b)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Circle().fill(s.level.dot).frame(width: 6, height: 6)
                Text(forecast.statusText(s)).font(.system(size: 10)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Sans budget, seul le quota sert de seuil.").font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }

}

/// Notification et barre des menus colorée en cas de dépassement projeté.
private struct AlertToggle: View {
    @Bindable var model: UsageModel

    var body: some View {
        Button { model.forecastAlerts.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: model.forecastAlerts ? "bell.fill" : "bell.slash")
                Text(model.forecastAlerts ? "Alertes activées" : "Alertes désactivées").lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(model.forecastAlerts ? AnyShapeStyle(UsagePalette.ink) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(UsagePalette.ink.opacity(model.forecastAlerts ? 0.12 : 0.06), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Notification au dépassement projeté du budget ou du quota, montant de la barre des menus en couleur")
    }
}

/// Heure du dernier calcul et rescan immédiat.
struct RefreshButton: View {
    @Bindable var model: UsageModel

    var body: some View {
        HStack(spacing: 5) {
            if let t = model.computedAt {
                Text("calculé à \(t.formatted(.dateTime.hour().minute()))").font(.system(size: 9.5)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Button { Task { await model.scan(quota: .always) } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(model.scanning ? 360 : 0))
                    .animation(model.scanning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: model.scanning)
                    .frame(width: 20, height: 18)
                    .background(.primary.opacity(0.06), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .disabled(model.scanning)
            .help("Rescanner les transcripts, relever le quota et recalculer (⌘R)")
            .keyboardShortcut("r", modifiers: .command)
        }
    }
}

// MARK: Rejeu

/// Prévisions à 7 jours rejouées sur les 8 dernières semaines : fourchette, prévu, réel.
struct BacktestChart: View {
    let forecast: UsageForecast
    @State private var selected: Date?

    static func caption(_ f: UsageForecast) -> String {
        guard let a = f.accuracy else { return String(localized: "historique trop court pour rejouer") }
        let bias = a.bias >= 0 ? "+" + Fmt.percent(a.bias) : "−" + Fmt.percent(-a.bias)
        return String(localized: "\(a.count) prévisions · erreur moy. \(Fmt.percent(a.error)) · \(Fmt.percent(a.coverage)) dans la fourchette (cible 80 %) · biais \(bias)")
    }

    var body: some View {
        let checks = forecast.checks
        let hovered = selected.flatMap { s in checks.min { abs($0.date.timeIntervalSince(s)) < abs($1.date.timeIntervalSince(s)) } }
        Chart {
            ForEach(checks) { c in
                AreaMark(x: .value("Date", c.date), yStart: .value("Bas", c.low), yEnd: .value("Haut", c.high), series: .value("Série", "Fourchette"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.13))
            }
            ForEach(checks) { c in
                LineMark(x: .value("Date", c.date), y: .value("Coût", c.predicted), series: .value("Série", "Prévu"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
            ForEach(checks) { c in
                LineMark(x: .value("Date", c.date), y: .value("Coût", c.actual), series: .value("Série", "Réel"))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
            ForEach(checks.filter { !$0.covered }) { c in
                PointMark(x: .value("Date", c.date), y: .value("Coût", c.actual))
                    .foregroundStyle(UsagePalette.warning)
                    .symbolSize(16)
            }
            if let c = hovered {
                RuleMark(x: .value("Date", c.date))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { tooltip(c) }
            }
        }
        .chartYScale(domain: 0...CumulativeChart.yTop(checks.map { max($0.high, $0.actual) }))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.axisMoney(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.system(size: 8.5))
            }
        }
        .chartXSelection(value: $selected)
    }

    private func tooltip(_ c: UsageForecast.Check) -> some View {
        let start = Calendar.current.date(byAdding: .day, value: -UsageForecast.checkDays, to: c.date)!
        let err = c.actual > 0 ? (c.predicted - c.actual) / c.actual : 0
        return ChartTooltip(title: Fmt.span(start, c.date), rows: [
            .init(color: UsagePalette.ink, label: String(localized: "Réel"), value: Fmt.money(c.actual)),
            .init(color: UsagePalette.ink, label: String(localized: "Prévu"), value: Fmt.money(c.predicted), dashed: true),
            .init(color: UsagePalette.ink.opacity(0.2), label: String(localized: "Fourchette 80 %"), value: "\(Fmt.money(c.low)) – \(Fmt.money(c.high))"),
        ], footer: [c.covered ? String(localized: "Dans la fourchette · écart \(Fmt.signedPercent(err))")
                              : String(localized: "Hors fourchette · écart \(Fmt.signedPercent(err))")])
    }
}

// MARK: Convergence

/// Fin d'horizon prévue à chaque pas écoulé : la fourchette se resserre à mesure que la période avance.
struct ConvergenceChart: View {
    let forecast: UsageForecast
    var budget: Double?
    @State private var selected: Date?

    var body: some View {
        let bands = forecast.convergence
        let hovered = selected.flatMap { s in bands.min { abs($0.date.timeIntervalSince(s)) < abs($1.date.timeIntervalSince(s)) } }
        Chart {
            ForEach(bands) { b in
                AreaMark(x: .value("Date", b.date), yStart: .value("Bas", b.low), yEnd: .value("Haut", b.high), series: .value("Série", "Fourchette"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.13))
            }
            ForEach(bands) { b in
                LineMark(x: .value("Date", b.date), y: .value("Fin", b.median), series: .value("Série", "Médiane"))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            if let budget {
                RuleMark(y: .value("Budget", budget))
                    .foregroundStyle(forecast.end.median >= budget ? UsagePalette.critical : Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
            if let b = hovered {
                RuleMark(x: .value("Date", b.date))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(title: forecast.horizon.hourly ? b.date.formatted(.dateTime.hour().minute()) : b.date.formatted(.dateTime.weekday(.wide).day().month()),
                                     rows: [.init(color: UsagePalette.ink, label: String(localized: "Fin prévue"), value: Fmt.money(b.median)),
                                            .init(color: UsagePalette.ink.opacity(0.2), label: String(localized: "Fourchette 80 %"),
                                                  value: "\(Fmt.money(b.low)) – \(Fmt.money(b.high))")])
                    }
            }
        }
        .chartXScale(domain: forecast.interval.start...max(forecast.now, forecast.interval.start.addingTimeInterval(3600)))
        .chartYScale(domain: 0...CumulativeChart.yTop(bands.map(\.high) + [budget ?? 0]))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.axisMoney(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: forecast.horizon.hourly ? .dateTime.hour() : .dateTime.day().month(.abbreviated)).font(.system(size: 8.5))
            }
        }
        .chartXSelection(value: $selected)
    }
}

// MARK: Quota projeté

/// Part du quota depuis le début de la fenêtre, puis cône jusqu'au reset ; 100 % en rouge.
struct QuotaForecastChart: View {
    let quota: QuotaForecast
    @State private var selected: Date?

    static func caption(_ q: QuotaForecast) -> String {
        let reset = q.resetsAt.formatted(.dateTime.weekday().hour().minute())
        var parts = [String(localized: "\(Fmt.percent(q.used)) → ≈ \(Fmt.percent(q.atReset.median)) au reset (\(reset))")]
        if let c = q.crossing { parts.append(String(localized: "100 % vers \(c.formatted(.dateTime.weekday().hour().minute()))")) }
        parts.append(q.calibrated ? String(localized: "risque \(Fmt.percent(q.probability))") : String(localized: "linéaire : peu de dépense dans la fenêtre"))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let q = quota
        let start = q.past.first!.date
        let hovered = selected.map { min(max($0, start), q.resetsAt) }
        Chart {
            ForEach(q.cone) { b in
                AreaMark(x: .value("Date", b.date), yStart: .value("Bas", b.low), yEnd: .value("Haut", b.high), series: .value("Série", "Fourchette"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.13))
            }
            ForEach(q.cone) { b in
                LineMark(x: .value("Date", b.date), y: .value("Part", b.median), series: .value("Série", "Médiane"))
                    .foregroundStyle(UsagePalette.ink.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
            }
            ForEach(q.past) { p in
                LineMark(x: .value("Date", p.date), y: .value("Part", p.value), series: .value("Série", "Réel"))
                    .foregroundStyle(UsagePalette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            RuleMark(y: .value("Plafond", 1.0))
                .foregroundStyle(UsagePalette.critical.opacity(0.8))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            if let c = q.crossing {
                PointMark(x: .value("Date", c), y: .value("Part", 1.0)).foregroundStyle(UsagePalette.critical).symbolSize(26)
            }
            RuleMark(x: .value("Date", q.cone[0].date)).foregroundStyle(Color.primary.opacity(0.18))
            if let t = hovered {
                RuleMark(x: .value("Date", t))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .annotation(position: .trailing, alignment: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { tooltip(t) }
            }
        }
        .chartXScale(domain: start...q.resetsAt)
        .chartYScale(domain: 0...max(1.08, (q.cone.map(\.high).max() ?? 0) * 1.05))
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 0.5, 1]) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.percent(d)).font(.system(size: 8.5)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: q.span == .fiveHour ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).day()).font(.system(size: 8.5))
            }
        }
        .chartXSelection(value: $selected)
    }

    private func tooltip(_ t: Date) -> some View {
        let q = quota
        let title = t.formatted(.dateTime.weekday().hour().minute())
        if t <= q.cone[0].date {
            return ChartTooltip(title: title, rows: [.init(color: UsagePalette.ink, label: String(localized: "Consommé"),
                                                          value: Fmt.percent(UsageForecast.value(q.past, at: t)))])
        }
        func v(_ k: KeyPath<UsageForecast.Band, Double>) -> Double { UsageForecast.value(q.cone.map { .init(date: $0.date, value: $0[keyPath: k]) }, at: t) }
        return ChartTooltip(title: title, rows: [
            .init(color: UsagePalette.ink, label: String(localized: "Prévu (médiane)"), value: Fmt.percent(v(\.median)), dashed: true),
            .init(color: UsagePalette.ink.opacity(0.2), label: String(localized: "Fourchette 80 %"), value: "\(Fmt.percent(v(\.low))) – \(Fmt.percent(v(\.high)))"),
        ])
    }
}

extension UsageForecast.Crossing {
    var date: Date? {
        switch self {
        case .already(let d), .projected(let d): d
        case .none: nil
        }
    }
}

extension Fmt {
    static func signedPercent(_ x: Double) -> String { (x >= 0 ? "+" : "−") + percent(abs(x)) }
}
