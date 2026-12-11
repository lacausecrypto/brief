import AppKit
import SwiftUI

// MARK: Fenêtre Analyse

/// Fenêtre de verre redimensionnable : quatre onglets, survol synchronisé, filtre croisé.
@MainActor
final class AnalysisWindowController: NSObject {
    let window: NSWindow

    init(model: UsageModel) {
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
    }

    func show(at origin: CGPoint? = nil) {
        if let origin {
            let h = NSScreen.screens[0].frame.height
            window.setFrameTopLeftPoint(CGPoint(x: origin.x, y: h - origin.y))
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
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
        VStack(alignment: .leading, spacing: 12) {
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
                Text(verbatim: "⌘1 – ⌘4").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                if let r = model.report { Text(r.rangeLabel).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            if let r = model.report {
                if r.lastScan == nil {
                    Text("Premier scan des transcripts en cours…").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    AnalysisKPIs(report: r)
                    ScrollView {
                        tabContent(r).padding(.trailing, 8).padding(.bottom, 8)
                    }
                    .scrollIndicators(.automatic)
                }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
    }

    @ViewBuilder
    private func tabContent(_ r: UsageReport) -> some View {
        switch model.tab {
        case .overview: overview(r)
        case .sessions: sessions(r)
        case .cache: cache(r)
        case .projects: projects(r)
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

    // MARK: Onglets

    private func overview(_ r: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                module("cumul", "Cumul et projection", CumulativeChart.caption(r), height: 170) {
                    CumulativeChart(report: r, hover: hover("cumul"))
                }
                module("mix", "Mix des modèles", String(localized: "part du coût · opacité = volume"), height: 170) {
                    ModelMixChart(report: r, hover: hover("mix"))
                }
                .frame(width: 330)
            }
            .zIndex(["cumul", "mix"].contains(model.activeChart) ? 1 : 0)
            module("models", "Coût par modèle", String(localized: "clic sur la légende : filtrer"), height: 168) {
                VStack(alignment: .leading, spacing: 5) {
                    ModelAreaChart(report: r, hover: hover("models"))
                    ModelLegend(report: r, onSelect: model.selectModel)
                }
            }
            .zIndex(model.activeChart == "models" ? 1 : 0)
            HStack(alignment: .top, spacing: 10) {
                module("calendar", "Calendrier", String(localized: "26 semaines · clic : filtrer le jour"), height: 124) {
                    CalendarHeatmap(report: r, interactive: true, onSelectDay: model.selectDay)
                }
                module("heat", "Quand", String(localized: "7 derniers jours"), height: 124) {
                    HeatmapView(report: r, interactive: true)
                }
                .frame(width: 330)
            }
            .zIndex(["calendar", "heat"].contains(model.activeChart) ? 1 : 0)
            module("context", "Contexte relu par appel",
                   String(localized: "seuils 220k · 250k handoff · \(Fmt.calls(r.contextOver)) > 220k sur \(r.mainCalls)"), height: 96) {
                ContextLineChart(report: r, hover: hover("context"))
            }
        }
    }

    private func sessions(_ r: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            module("scatter", "Nuage des sessions",
                   String(localized: "\(Fmt.sessions(r.allSessions.count)) · appels × coût, échelles log · taille = pic de contexte · clic : copie la reprise"),
                   height: 300) {
                VStack(alignment: .leading, spacing: 5) {
                    SessionScatter(report: r) { model.copy("claude --resume \($0.id)") }
                    ModelLegend(report: r, onSelect: model.selectModel)
                }
            }
            .zIndex(model.activeChart == "scatter" ? 1 : 0)
            module("cpc", "Coût par appel", String(localized: "trait : médiane des sessions · pointillé : 90e centile"), height: 140) {
                CostPerCallChart(report: r, hover: hover("cpc"))
            }
            .zIndex(model.activeChart == "cpc" ? 1 : 0)
            VStack(alignment: .leading, spacing: 2) {
                ModuleTitle(text: "Sessions les plus coûteuses", trailing: String(localized: "clic : copie la commande de reprise"))
                ForEach(r.sessions) { s in SessionRow(session: s) { model.copy("claude --resume \(s.id)") } }
            }
            .usageModule()
        }
    }

    private func cache(_ r: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            module("kinds", "Coût par type de token", String(localized: "\(Fmt.tokens(r.totalTokens)) tokens"), height: 170) {
                VStack(alignment: .leading, spacing: 5) {
                    TokenKindChart(report: r, hover: hover("kinds"))
                    TokenKindLegend(report: r)
                }
            }
            .zIndex(model.activeChart == "kinds" ? 1 : 0)
            HStack(alignment: .top, spacing: 10) {
                module("savings", "Économie du cache", String(localized: "net \(Fmt.signedMoney(r.cacheNet)) sur la période"), height: 150) {
                    CacheSavingsChart(report: r, hover: hover("savings"))
                }
                module("share", "Taux de cache", String(localized: "cache lu / tokens d'entrée"), height: 150) {
                    CacheShareChart(report: r, hover: hover("share"))
                }
            }
            .zIndex(["savings", "share"].contains(model.activeChart) ? 1 : 0)
            HStack(alignment: .top, spacing: 14) {
                KPI(label: "Évité par le cache lu", value: Fmt.money(r.cacheSaved), detail: String(localized: "au prix d'entrée de chaque modèle"))
                KPI(label: "Surcoût des écritures", value: Fmt.money(r.cachePremium), detail: String(localized: "×1,25 (5 min) · ×2 (1 h)"))
                KPI(label: "Sans cache", value: Fmt.money(r.cost + r.cacheNet), detail: String(localized: "même travail, zéro cache"))
                KPI(label: "Taux de cache", value: Fmt.percent(r.cacheShare), detail: String(localized: "\(Fmt.tokens(r.tokensByKind[.cacheRead] ?? 0)) lus"))
            }
            .usageModule()
        }
    }

    private func projects(_ r: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                module("projects", "Où", String(localized: "\(Fmt.projects(r.projects.count)) · clic : filtrer"), height: 190) {
                    ProjectBars(report: r, limit: 6, interactive: true, onSelectProject: model.selectProject)
                }
                module("mainsub", "Thread principal vs subagents", String(localized: "même échelle de part et d'autre"), height: 190) {
                    MainSubChart(report: r, onSelectProject: model.selectProject)
                }
            }
            .zIndex(["projects", "mainsub"].contains(model.activeChart) ? 1 : 0)
            module("flow", "Pourquoi ça coûte", String(localized: "projet → modèle → tokens · survol : chemin · clic : filtrer"), height: 240) {
                FlowView(report: r, interactive: true, onSelectProject: model.selectProject, onSelectModel: model.selectModel)
            }
        }
    }
}

private struct AnalysisKPIs: View {
    let report: UsageReport
    var body: some View {
        HStack(spacing: 8) {
            KPIRow(report: report)
            KPI(label: "Cache évité (net)", value: Fmt.money(report.cacheNet), detail: String(localized: "\(Fmt.money(report.cacheSaved)) lus − écritures"))
                .frame(maxWidth: 150)
            KPI(label: "Rythme récent", value: String(localized: "\(Fmt.money(report.recentDailyRate)) / j"),
                detail: String(localized: "≈ \(Fmt.money(report.recentDailyRate * 30)) sur 30 j"))
                .frame(maxWidth: 150)
        }
    }
}

/// Filtres actifs : une pastille par dimension, ✕ pour la retirer ; Échap les retire toutes.
private struct FilterPills: View {
    @Bindable var model: UsageModel
    @Environment(\.neutralInk) private var neutral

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
            .foregroundStyle(UsagePalette.accent(neutral))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(UsagePalette.accent(neutral).opacity(neutral ? 0.1 : 0.14), in: .capsule)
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

struct PopoverSummary: View {
    @Bindable var model: UsageModel
    @Environment(\.neutralInk) private var neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: "Usage Claude").font(.system(size: 13, weight: .semibold))
                if let r = model.report {
                    Text(Fmt.age(r.lastScan, now: r.now)).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
                Spacer()
                Segmented(options: UsagePeriod.allCases, label: \.label, selection: $model.period)
                Segmented(options: UsageScope.allCases, label: \.label, selection: $model.scope)
            }
            FilterPills(model: model)
            if let r = model.report {
                if r.lastScan == nil {
                    Text("Premier scan des transcripts en cours…").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    KPIRow(report: r)
                    block("p-cumul", "Cumul et projection", CumulativeChart.caption(r), height: 112) {
                        CumulativeChart(report: r, hover: hover("p-cumul"))
                    }
                    block("p-models", "Coût par modèle", "", height: 120) {
                        VStack(alignment: .leading, spacing: 4) {
                            ModelAreaChart(report: r, hover: hover("p-models"))
                            ModelLegend(report: r, onSelect: model.selectModel)
                        }
                    }
                    HStack(alignment: .top, spacing: 8) {
                        block("p-where", "Où", "", height: 84) {
                            ProjectBars(report: r, limit: 4, interactive: true, onSelectProject: model.selectProject)
                        }
                        block("p-when", "Quand", String(localized: "7 j"), height: 84) { HeatmapView(report: r, interactive: true) }
                    }
                    .zIndex(["p-where", "p-when"].contains(model.activeChart) ? 1 : 0)
                    Button { model.onOpenAnalysis() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chart.xyaxis.line")
                            Text("Analyse complète")
                            Spacer()
                            Text("sessions, cache, flux, calendrier").foregroundStyle(.secondary)
                            Image(systemName: "arrow.up.forward.app")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(UsagePalette.accent(neutral).opacity(neutral ? 0.08 : 0.12), in: .rect(cornerRadius: Theme.inner))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)
                    UsageNotice(report: r)
                }
            }
        }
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
                        Text(session.project).foregroundStyle(Theme.accent)
                        Text(session.started, format: .relative(presentation: .named))
                        Text(Fmt.calls(session.calls))
                        Text("\(Fmt.money(session.costPerCall)) / appel")
                        Text("pic \(Fmt.tokens(session.peakContext))")
                        Text(Fmt.duration(session.duration))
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
    @Environment(\.neutralInk) private var neutral

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { o in
                Button { withAnimation(Theme.spring) { selection = o } } label: {
                    Text(o[keyPath: label])
                        .font(.system(size: size, weight: selection == o ? .semibold : .regular))
                        .foregroundStyle(selection == o ? AnyShapeStyle(UsagePalette.accent(neutral)) : AnyShapeStyle(.secondary))
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background {
                            if selection == o {
                                Capsule().fill(UsagePalette.accent(neutral).opacity(neutral ? 0.12 : 0.16)).matchedGeometryEffect(id: "seg", in: ns)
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
