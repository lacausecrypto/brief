import AppKit
import Observation
import ServiceManagement
import SwiftUI
import WidgetKit

enum AnalysisTab: CaseIterable, Sendable {
    case overview, sessions, cache, projects

    var label: String {
        switch self {
        case .overview: String(localized: "Vue d'ensemble")
        case .sessions: String(localized: "Sessions")
        case .cache: String(localized: "Cache et tokens")
        case .projects: String(localized: "Projets")
        }
    }
}

@MainActor @Observable
final class UsageModel {
    var report: UsageReport?
    var tab: AnalysisTab = .overview
    /// Filtre croisé : un clic sur un projet, un modèle ou un jour filtre toute la fenêtre.
    var filter = UsageFilter() { didSet { if oldValue != filter { refresh() } } }
    /// Date survolée, partagée par tous les graphes temporels ; l'infobulle ne s'affiche que dans `activeChart`.
    var hoverDate: Date?
    var activeChart: String?
    var period: UsagePeriod = UsageSettings.period { didSet { settingsChanged(oldValue != period) } }
    var scope: UsageScope = UsageSettings.scope { didSet { settingsChanged(oldValue != scope) } }
    var toast: String?

    /// La démo ne touche pas aux réglages partagés avec le widget.
    @ObservationIgnored var persists = true
    @ObservationIgnored var onReport: (UsageReport) -> Void = { _ in }
    @ObservationIgnored var onOpenAnalysis: () -> Void = {}
    @ObservationIgnored private var store: UsageStore?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func refresh() {
        do {
            if store == nil { store = try UsageStore.openDefault() }
            let r = try store!.report(period: period, scope: scope, filter: filter)
            if report != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                withAnimation(.snappy(duration: 0.28)) { report = r }
            } else {
                report = r
            }
            // La barre des menus montre le coût du jour, jamais un coût filtré.
            if filter.isEmpty { onReport(r) }
        } catch { flash(String(localized: "Usage : \(error.localizedDescription)")) }
    }

    /// Les boutons du widget écrivent la période et le périmètre : on les reprend à l'ouverture.
    func syncFromWidget() {
        if period != UsageSettings.period { period = UsageSettings.period }
        if scope != UsageSettings.scope { scope = UsageSettings.scope }
        refresh()
    }

    /// Scan incrémental hors du thread principal, puis rafraîchit la vue et le widget.
    func scan() async {
        do {
            try await Task.detached(priority: .utility) {
                let store = try UsageStore.openDefault()
                try UsageScanner.scan(store: store)
            }.value
            refresh()
            WidgetCenter.shared.reloadTimelines(ofKind: UsageSettings.widgetKind)
        } catch { flash(String(localized: "Scan : \(error.localizedDescription)")) }
    }

    private func settingsChanged(_ changed: Bool) {
        guard changed else { return }
        refresh()
        guard persists else { return }
        UsageSettings.period = period
        UsageSettings.scope = scope
        WidgetCenter.shared.reloadTimelines(ofKind: UsageSettings.widgetKind)
    }

    func setActive(_ id: String, _ inside: Bool) {
        if inside { activeChart = id } else if activeChart == id { activeChart = nil }
    }

    func selectProject(_ p: String) { filter.project = filter.project == p ? nil : p }
    func selectModel(_ m: String) { filter.model = filter.model == m ? nil : m }
    func selectDay(_ d: Date) {
        filter.day = filter.day.map { Calendar.current.isDate($0, inSameDayAs: d) } == true ? nil : d
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash(String(localized: "Copié : \(text)"))
    }

    func flash(_ message: String) {
        toastTask?.cancel()
        withAnimation(.snappy) { toast = message }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self?.toast = nil }
        }
    }
}

/// Contenu du popover de la barre des menus : encre neutre, comme le widget (la fenêtre Analyse garde l'accent).
struct UsageRootView: View {
    @Bindable var model: UsageModel

    var body: some View {
        PopoverSummary(model: model)
            .environment(\.neutralInk, true)
            .padding(16)
            .frame(width: 600)
            .overlay(alignment: .bottom) {
                if let toast = model.toast {
                    Text(toast)
                        .font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
