import AppKit
import SwiftUI

// MARK: Fenêtre Analyse

/// Fenêtre de verre redimensionnable : six onglets, survol synchronisé, filtre croisé.
@MainActor
final class AnalysisWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let model: UsageModel
    /// Fenêtre ouverte : un scan dès qu'un transcript change (délai 10 s), en plus de la boucle de 5 min.
    private lazy var watcher = TranscriptWatcher { [weak self] in
        guard let model = self?.model else { return }
        Task { await model.scan(widget: false) }
    }

    init(model: UsageModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 780),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = String(localized: "Usage Claude · Analyse")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.minSize = NSSize(width: 920, height: 620)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnalysisView(model: model))
        host.sizingOptions = [] // la fenêtre fixe la taille, pas le contenu
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("UsageAnalysis")
        window.delegate = self
    }

    func show(at origin: CGPoint? = nil) {
        if let origin {
            let h = NSScreen.screens[0].frame.height
            window.setFrameTopLeftPoint(CGPoint(x: origin.x, y: h - origin.y))
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // La démo des captures ne scanne pas : le rendu ne doit pas changer pendant la capture.
        guard model.persists, !watcher.isRunning else { return }
        do { try watcher.start(TranscriptImporter.defaultRoot) } catch { model.flash(error.localizedDescription) }
        Task { await model.scan(widget: false) }
    }

    func windowWillClose(_ notification: Notification) { watcher.stop() }
}

struct AnalysisView: View {
    @Bindable var model: UsageModel

    var body: some View {
        GeometryReader { geo in
            content.frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background {
            Rectangle().fill(.clear)
                .glassEffect(.regular.tint(.black.opacity(0.42)), in: .rect(cornerRadius: 26))
                .ignoresSafeArea()
        }
        .overlay(alignment: .bottom) { Toast(text: model.toast) }
        .background { AnalysisKeys(model: model) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text(verbatim: "Usage Claude").font(.system(size: 15, weight: .semibold))
                if let r = model.report {
                    Text(Fmt.age(r.lastScan, now: r.now)).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                FilterPills(model: model)
                Spacer()
                Segmented(options: UsagePeriod.allCases, label: \.label, selection: $model.period)
                Segmented(options: UsageScope.allCases, label: \.label, selection: $model.scope)
            }
            .padding(.leading, 64) // boutons de la fenêtre
            HStack(spacing: 6) {
                Segmented(options: AnalysisTab.allCases, label: \.label, selection: $model.tab, size: 12)
                Text(verbatim: "⌘1 – ⌘\(AnalysisTab.allCases.count)").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                if let r = model.report {
                    QuotaInline(report: r)
                    Text(r.rangeLabel).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 6)
                }
            }
            if let r = model.report {
                if r.lastScan == nil {
                    Text("Premier scan des transcripts en cours…").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    AnalysisKPIBand(report: r)
                    GeometryReader { geo in
                        ScrollView {
                            tabContent(r, stretch: model.tab.stretch(available: geo.size.height))
                                .padding(.trailing, 8).padding(.bottom, 8)
                        }
                        .scrollIndicators(.automatic)
                    }
                }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
    }

    @ViewBuilder
    private func tabContent(_ r: UsageReport, stretch: CGFloat) -> some View {
        let h = model.tab.rows.map { $0 * stretch }
        switch model.tab {
        case .overview: overview(r, h)
        case .forecast: forecast(r, h)
        case .sessions: sessions(r, h)
        case .cache: cache(r, h)
        case .projects: projects(r, h)
        case .quota: quota(r, h)
        }
    }

    private func hover(_ id: String) -> ChartHover { ChartHover(date: $model.hoverDate, showsTooltip: model.activeChart == id) }

    private func module<C: View>(_ id: String, _ title: LocalizedStringKey, _ trailing: String = "", height: CGFloat,
                                 @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ModuleTitle(text: title, trailing: trailing)
            content().frame(height: height)
        }
        .usageModule()
        .onHover { model.setActive(id, $0) }
        .zIndex(model.activeChart == id ? 1 : 0)
    }

    /// Rangée de modules : celui sous le curseur passe devant (son infobulle déborde sur le voisin).
    private func row<C: View>(_ ids: [String], @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 8) { content() }
            .zIndex(model.activeChart.map(ids.contains) == true ? 1 : 0)
    }

    // MARK: Onglets

    private func overview(_ r: UsageReport, _ h: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            row(["cumul", "rings"]) {
                if let f = model.forecast {
                    module("cumul", "Prévision · \(f.label)", f.caption + String(localized: " · clic : détail"), height: h[0]) {
                        ForecastChart(forecast: f, budget: budgetAmount(f), compact: true, hover: hover("cumul"))
                            .contentShape(.rect)
                            .onTapGesture { withAnimation(Theme.spring) { model.tab = .forecast } }
                    }
                } else {
                    module("cumul", "Cumul et projection", CumulativeChart.caption(r), height: h[0]) {
                        CumulativeChart(report: r, hover: hover("cumul"))
                    }
                }
                module("rings", "Répartition du coût", String(localized: "modèles · types de tokens"), height: h[0]) {
                    ShareRings(report: r)
                }
                .frame(width: 320)
            }
            row(["models", "mix"]) {
                module("models", "Coût par modèle", String(localized: "clic sur la légende : filtrer"), height: h[1]) {
                    VStack(alignment: .leading, spacing: 5) {
                        ModelAreaChart(report: r, hover: hover("models"))
                        ModelLegend(report: r, onSelect: model.selectModel)
                    }
                }
                module("mix", "Mix des modèles", String(localized: "part du coût · opacité = volume"), height: h[1]) {
                    ModelMixChart(report: r, hover: hover("mix"))
                }
                .frame(width: 320)
            }
            row(["calendar", "heat"]) {
                module("calendar", "Calendrier", calendarCaption(r), height: h[2]) {
                    CalendarHeatmap(report: r, interactive: true, onSelectDay: model.selectDay)
                }
                module("heat", "Quand", String(localized: "7 derniers jours"), height: h[2]) {
                    HeatmapView(report: r, interactive: true)
                }
                .frame(width: 320)
            }
            row(["weeks", "rhythm"]) {
                module("weeks", "Tendance", String(localized: "\(r.trendWeeks().count) semaines · trait : moyenne sur 4 semaines · pâle : hors période"), height: h[3]) {
                    WeeklyTrend(report: r)
                }
                module("rhythm", "Rythme", String(localized: "par heure et par jour · \(r.rangeLabel)"), height: h[3]) {
                    RhythmView(report: r)
                }
                .frame(width: 320)
            }
        }
    }

    private func budgetAmount(_ f: UsageForecast) -> Double? { f.budgetAmount(monthly: model.monthlyBudget) }

    @ViewBuilder
    private func forecast(_ r: UsageReport, _ h: [CGFloat]) -> some View {
        if let f = model.forecast {
            VStack(alignment: .leading, spacing: 8) {
                row(["fc", "fc-panel"]) {
                    module("fc", "Prévision · \(f.label)", f.caption, height: h[0]) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForecastChart(forecast: f, budget: budgetAmount(f), hover: hover("fc"))
                            ForecastLegend(forecast: f, showsBudget: model.monthlyBudget != nil)
                        }
                    }
                    module("fc-panel", "Indicateurs", "", height: h[0]) {
                        ForecastPanel(model: model, forecast: f)
                    }
                    .frame(width: 320)
                }
                row(["backtest", "convergence"]) {
                    module("backtest", "Rejeu à 7 jours", BacktestChart.caption(f), height: h[1]) {
                        BacktestChart(forecast: f)
                    }
                    module("convergence", "Convergence", String(localized: "fin prévue à chaque pas écoulé"), height: h[1]) {
                        ConvergenceChart(forecast: f, budget: budgetAmount(f))
                    }
                    .frame(width: 320)
                }
                quotaRow(r, height: h[2])
            }
        } else {
            Text(r.filter.day != nil ? "Pas de prévision sur un jour filtré." : "Pas encore de prévision : il faut au moins 3 jours d'historique.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    @ViewBuilder
    private func quotaRow(_ r: UsageReport, height: CGFloat) -> some View {
        if !model.quotaForecasts.isEmpty {
            row(model.quotaForecasts.map { "q-\($0.span)" }) {
                ForEach(model.quotaForecasts) { q in
                    module("q-\(q.span)", q.span == .fiveHour ? "Quota 5 h projeté" : "Quota 7 j projeté", QuotaForecastChart.caption(q), height: height) {
                        QuotaForecastChart(quota: q)
                    }
                }
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.33percent").foregroundStyle(.secondary)
                Text(r.scope != .all || !r.filter.isEmpty
                     ? "Quota projeté : le quota compte tout l'usage, passez en « Tout » sans filtre."
                     : "Quota projeté : pas de relevé de quota en cours (assistant de configuration).")
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .usageModule()
        }
    }

    private func calendarCaption(_ r: UsageReport) -> String {
        var parts = [String(localized: "\(r.activeDays) j actifs sur 26 semaines"), String(localized: "série max \(r.longestStreak) j")]
        if let d = r.peakDay {
            parts.append(String(localized: "record \(Fmt.money(d.cost)) le \(d.date.formatted(.dateTime.day().month()))"))
        }
        return parts.joined(separator: " · ")
    }

    private func sessions(_ r: UsageReport, _ h: [CGFloat]) -> some View {
        // La colonne de droite empile deux modules : leur hauteur cumulée égale celle du nuage.
        let side = h[0] - 33 - 8
        return VStack(alignment: .leading, spacing: 8) {
            row(["scatter", "hist", "lorenz"]) {
                module("scatter", "Nuage des sessions",
                       String(localized: "\(Fmt.sessions(r.countedSessions.count)) · appels × coût, échelles log · taille = pic de contexte · clic : copie la reprise"),
                       height: h[0]) {
                    VStack(alignment: .leading, spacing: 5) {
                        SessionScatter(report: r) { model.copy("claude --resume \($0.id)") }
                        ModelLegend(report: r, onSelect: model.selectModel)
                    }
                }
                VStack(spacing: 8) {
                    module("hist", "Distribution", String(localized: "sessions par coût · chiffre : part du coût"), height: side * 0.54) {
                        SessionHistogram(report: r)
                    }
                    module("lorenz", "Concentration", ConcentrationCurve.caption(r), height: side * 0.46) {
                        ConcentrationCurve(report: r)
                    }
                }
                .frame(width: 320)
            }
            module("timeline", "Chronologie", SessionTimeline.caption(r), height: h[1]) {
                SessionTimeline(report: r) { model.copy("claude --resume \($0.id)") }
            }
            .zIndex(model.activeChart == "timeline" ? 1 : 0)
            row(["cpc", "context"]) {
                module("cpc", "Coût par appel", String(localized: "trait : médiane des sessions · pointillé : 90e centile"), height: h[2]) {
                    CostPerCallChart(report: r, hover: hover("cpc"))
                }
                module("context", "Contexte relu par appel",
                       String(localized: "seuils 220k · 250k handoff · \(Fmt.calls(r.contextOver)) > 220k sur \(r.mainCalls)"), height: h[2]) {
                    ContextLineChart(report: r, hover: hover("context"))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ModuleTitle(text: "Sessions les plus coûteuses", trailing: String(localized: "clic : copie la commande de reprise"))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 0) {
                    ForEach(r.allSessions.prefix(10)) { s in SessionRow(session: s) { model.copy("claude --resume \(s.id)") } }
                }
            }
            .usageModule()
        }
    }

    private func cache(_ r: UsageReport, _ h: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            row(["kinds", "waterfall"]) {
                module("kinds", "Coût par type de token", String(localized: "\(Fmt.tokens(r.totalTokens)) tokens"), height: h[0]) {
                    VStack(alignment: .leading, spacing: 5) {
                        TokenKindChart(report: r, hover: hover("kinds"))
                        TokenKindLegend(report: r)
                    }
                }
                module("waterfall", "Effet du cache", CacheWaterfall.caption(r), height: h[0]) {
                    CacheWaterfall(report: r)
                }
                .frame(width: 320)
            }
            row(["savings", "share", "volume"]) {
                module("savings", "Économie du cache", String(localized: "net \(Fmt.signedMoney(r.cacheNet)) sur la période"), height: h[1]) {
                    CacheSavingsChart(report: r, hover: hover("savings"))
                }
                module("share", "Taux de cache", String(localized: "cache lu / tokens d'entrée"), height: h[1]) {
                    CacheShareChart(report: r, hover: hover("share"))
                }
                module("volume", "Volume et prix", String(localized: "part des tokens vs part du coût"), height: h[1]) {
                    VolumePriceView(report: r)
                }
                .frame(width: 320)
            }
        }
    }

    private func projects(_ r: UsageReport, _ h: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            row(["treemap", "mainsub"]) {
                module("treemap", "Où", String(localized: "\(Fmt.projects(r.allProjects.count)) · aire = coût · bandes = modèles · clic : filtrer"), height: h[0]) {
                    ProjectTreemap(report: r, all: model.showsAllProjects, onSelectProject: model.selectProject)
                }
                module("mainsub", "Thread principal vs subagents", String(localized: "même échelle de part et d'autre"), height: h[0]) {
                    VStack(alignment: .leading, spacing: 6) {
                        MainSubChart(report: r, onSelectProject: model.selectProject)
                        MainSubTotals(report: r)
                    }
                }
                .frame(width: 400)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ModuleTitle(text: "Projets en chiffres", trailing: String(localized: "clic : filtrer"))
                    if r.allProjects.count > r.projects.count {
                        Button { withAnimation(Theme.spring) { model.showsAllProjects.toggle() } } label: {
                            Text(model.showsAllProjects ? "Réduire" : "Voir les \(r.allProjects.count) projets")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(UsagePalette.ink.opacity(0.1), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                ProjectTable(report: r, all: model.showsAllProjects, onSelectProject: model.selectProject)
            }
            .usageModule()
            module("flow", "Pourquoi ça coûte", String(localized: "projet → modèle → tokens · survol : chemin · clic : filtrer"), height: h[1]) {
                FlowView(report: r, interactive: true, onSelectProject: model.selectProject, onSelectModel: model.selectModel)
            }
        }
    }

    @ViewBuilder private func quota(_ r: UsageReport, _ h: [CGFloat]) -> some View {
        if let w = r.weekly {
            VStack(alignment: .leading, spacing: 8) {
                module("quota-weeks", "Quota hebdomadaire", WeeklyQuotaChart.caption(w), height: h[0]) {
                    VStack(alignment: .leading, spacing: 5) {
                        WeeklyQuotaChart(usage: w, period: r.period, now: r.now, hover: hover("quota-weeks"))
                        ModelLegend(report: r, onSelect: model.selectModel)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ModuleTitle(text: "Quota par projet et par semaine",
                                trailing: String(localized: "\(Fmt.projects(w.projects.count)) · clic : filtrer, en-tête : trier"))
                    QuotaMatrix(usage: w, selected: model.filter.project, onSelectProject: model.selectProject)
                }
                .usageModule()
            }
        } else {
            Text("Aucun relevé du quota hebdomadaire. ↻ dans la barre des menus en demande un à Claude Code.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 240)
        }
    }
}

private extension AnalysisTab {
    /// Hauteurs de base des graphes de chaque rangée étirable, de haut en bas (seule source de ces valeurs).
    var rows: [CGFloat] {
        switch self {
        case .overview: [120, 100, 100, 90]
        case .forecast: [230, 118, 92]
        case .sessions: [210, 140, 96]
        case .cache: [150, 130]
        case .projects: [160, 200]
        case .quota: [230]
        }
    }

    /// Hauteur hors graphes : titres et marges des modules étirables, écarts, et les blocs à hauteur fixe (listes, tableau).
    private var fixed: CGFloat {
        let modules: CGFloat = switch self {
        case .overview: 4
        case .forecast: 3
        case .sessions: 3
        case .cache: 2
        case .projects: 2
        case .quota: 1
        }
        let blocks: CGFloat = switch self {
        case .sessions: 180 + 8
        case .projects: 165 + 8
        case .quota: 260 + 8 // le haut du tableau reste visible sous le graphe
        default: 0
        }
        return modules * 33 + (modules - 1) * 8 + blocks + 8
    }

    /// Facteur d'étirement : la fenêtre agrandie donne sa hauteur aux graphes au lieu de laisser du vide.
    func stretch(available: CGFloat) -> CGFloat {
        min(max((available - fixed) / rows.reduce(0, +), 1), 2.4)
    }
}

/// Filtres actifs : une pastille par dimension, ✕ pour la retirer ; Échap les retire toutes.
private struct FilterPills: View {
    @Bindable var model: UsageModel

    var body: some View {
        HStack(spacing: 5) {
            if let p = model.filter.project { pill("folder", p) { model.filter.project = nil } }
            if let m = model.filter.model { pill("cpu", m) { model.filter.model = nil } }
            if let d = model.filter.day { pill("calendar", d.formatted(.dateTime.weekday().day().month())) { model.filter.day = nil } }
        }
    }

    private func pill(_ icon: String, _ text: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(text).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(UsagePalette.ink)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(UsagePalette.ink.opacity(0.1), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Retirer ce filtre (Échap : tous)")
    }
}

private struct AnalysisKeys: View {
    @Bindable var model: UsageModel

    var body: some View {
        Group {
            ForEach(Array(AnalysisTab.allCases.enumerated()), id: \.offset) { i, tab in
                Button { withAnimation(Theme.spring) { model.tab = tab } } label: { Text(verbatim: "") }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            Button { model.filter = UsageFilter() } label: { Text(verbatim: "") }.keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

// MARK: Popover (résumé)

/// Le popover de la barre des menus : la période lue d'un coup d'œil, prévision comprise, sans ouvrir l'Analyse.
struct PopoverSummary: View {
    @Bindable var model: UsageModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: "Usage Claude").font(.system(size: 13, weight: .semibold))
                if let r = model.report {
                    Text(Fmt.age(r.lastScan, now: r.now)).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
                Spacer()
                Segmented(options: UsagePeriod.allCases, label: \.label, selection: $model.period)
                Segmented(options: UsageScope.allCases, label: \.label, selection: $model.scope)
            }
            if let r = model.report {
                if r.lastScan == nil {
                    Text("Premier scan des transcripts en cours…").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    HStack(spacing: 10) {
                        FilterPills(model: model)
                        Spacer(minLength: 0)
                        QuotaInline(report: r)
                        RefreshButton(model: model)
                    }
                    .frame(minHeight: 18)
                    PopoverKPIBand(report: r)
                    forecastRow(r)
                    HStack(alignment: .top, spacing: 8) {
                        block("p-models", "Coût par modèle", "", height: 100) {
                            VStack(alignment: .leading, spacing: 4) {
                                ModelAreaChart(report: r, hover: hover("p-models"), xLabels: 4, fromHistory: true)
                                ModelLegend(report: r, onSelect: model.selectModel)
                            }
                        }
                        block("p-rings", "Répartition", "", height: 100) { ShareRings(report: r, compact: true) }
                            .frame(width: 256)
                    }
                    .zIndex(model.activeChart == "p-models" ? 1 : 0)
                    HStack(alignment: .top, spacing: 8) {
                        block("p-where", "Où", Fmt.projects(r.allProjects.count), height: 96) {
                            ProjectBars(report: r, limit: 5, interactive: true, onSelectProject: model.selectProject)
                        }
                        block("p-when", "Quand", String(localized: "7 j"), height: 96) { HeatmapView(report: r, interactive: true) }
                    }
                    .zIndex(["p-where", "p-when"].contains(model.activeChart) ? 1 : 0)
                    if !r.allSessions.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ModuleTitle(text: "Sessions les plus coûteuses", trailing: String(localized: "clic : copie la commande de reprise"))
                            ForEach(r.allSessions.prefix(3)) { s in SessionRow(session: s) { model.copy("claude --resume \(s.id)") } }
                        }
                        .usageModule()
                    }
                    footer
                    UsageNotice(report: r)
                }
            }
        }
    }

    /// Prévision et indicateurs quand l'historique suffit, sinon le cumul de la période.
    @ViewBuilder private func forecastRow(_ r: UsageReport) -> some View {
        if let f = model.forecast {
            HStack(alignment: .top, spacing: 8) {
                block("p-fc", "Prévision · \(f.label)", String(localized: "clic : détail"), height: 124) {
                    ForecastChart(forecast: f, budget: f.budgetAmount(monthly: model.monthlyBudget), compact: true, hover: hover("p-fc"))
                        .contentShape(.rect)
                        .onTapGesture(perform: openForecast)
                }
                ForecastDigest(forecast: f, monthlyBudget: model.monthlyBudget)
                    .frame(width: 256)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .usageModule()
            }
            .fixedSize(horizontal: false, vertical: true)
            .zIndex(model.activeChart == "p-fc" ? 1 : 0)
        } else {
            block("p-cumul", "Cumul et projection", CumulativeChart.caption(r, forecast: nil, monthlyBudget: model.monthlyBudget), height: 112) {
                CumulativeChart(report: r, hover: hover("p-cumul"))
            }
        }
    }

    private var footer: some View {
        Button { model.onOpenAnalysis() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chart.xyaxis.line")
                Text("Analyse complète")
                Spacer()
                Text("prévision, sessions, cache, projets, quota").foregroundStyle(.secondary)
                Text(verbatim: "⌘↩").foregroundStyle(.tertiary)
            }
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(UsagePalette.ink.opacity(0.08), in: .rect(cornerRadius: Theme.inner))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: .command)
    }

    private func openForecast() {
        model.tab = .forecast
        model.onOpenAnalysis()
    }

    private func hover(_ id: String) -> ChartHover { ChartHover(date: $model.hoverDate, showsTooltip: model.activeChart == id) }

    private func block<C: View>(_ id: String, _ title: LocalizedStringKey, _ trailing: String, height: CGFloat,
                                @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ModuleTitle(text: title, trailing: trailing)
            content().frame(height: height)
        }
        .usageModule()
        .onHover { model.setActive(id, $0) }
        .zIndex(model.activeChart == id ? 1 : 0)
    }
}

/// Six chiffres sur une ligne : la version courte du bandeau de l'Analyse.
private struct PopoverKPIBand: View {
    let report: UsageReport

    var body: some View {
        let r = report
        HStack(spacing: 0) {
            KPI(label: "Coût \(r.period.label)", value: Fmt.money(r.cost), detail: Fmt.delta(r.cost, r.previousCost))
            rule
            KPI(label: "Aujourd'hui", value: Fmt.money(r.todayCost), detail: String(localized: "moy. 7 j \(Fmt.money(r.dailyAverage))"))
            rule
            KPI(label: "Rythme récent", value: String(localized: "\(Fmt.money(r.recentDailyRate)) / j"),
                detail: String(localized: "\(Fmt.money(r.recentDailyRate * 30)) / 30 j"))
            rule
            KPI(label: "Sessions", value: r.countedSessions.count.formatted(), detail: String(localized: "médiane \(Fmt.money(r.medianSessionCost))"))
            rule
            KPI(label: "Cache lu", value: Fmt.percent(r.cacheShare), detail: String(localized: "\(Fmt.signedMoney(r.cacheNet)) évités"))
            rule
            KPI(label: "Contexte / appel", value: Fmt.tokens(r.avgContext), detail: String(localized: "pic \(Fmt.tokens(r.peakContext))"))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: Theme.inner))
    }

    private var rule: some View {
        Rectangle().fill(.primary.opacity(0.1)).frame(width: 0.5, height: 30).padding(.horizontal, 7)
    }
}

// MARK: Briques

private struct Toast: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text)
                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct SessionRow: View {
    let session: SessionCost
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.prompt(session.firstPrompt, limit: 140)).font(.system(size: 11.5)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(session.project).foregroundStyle(.primary)
                        Text(session.started, format: .relative(presentation: .named))
                        Text(Fmt.calls(session.calls))
                        Text("\(Fmt.money(session.costPerCall)) / appel")
                        Text("pic \(Fmt.tokens(session.peakContext))")
                        Text(Fmt.duration(session.duration))
                        if session.quota > 0 { Text("\(Fmt.finePercent(session.quota)) du quota hebdo") }
                        if !session.human { Text("auto") }
                    }
                    .font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text(Fmt.money(session.cost)).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .background(hover ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Sélecteur compact à indicateur de verre.
private struct Segmented<T: Hashable>: View {
    let options: [T]
    let label: KeyPath<T, String>
    @Binding var selection: T
    var size: CGFloat = 11
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { o in
                Button { withAnimation(Theme.spring) { selection = o } } label: {
                    Text(o[keyPath: label])
                        .font(.system(size: size, weight: selection == o ? .semibold : .regular))
                        .foregroundStyle(selection == o ? AnyShapeStyle(UsagePalette.ink) : AnyShapeStyle(.secondary))
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background {
                            if selection == o {
                                Capsule().fill(UsagePalette.ink.opacity(0.12)).matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(.capsule)
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(.primary.opacity(0.05), in: .capsule)
    }
}
