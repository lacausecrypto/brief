import AppKit
import Observation
import ServiceManagement
import SwiftUI
import UserNotifications
import WidgetKit

enum AnalysisTab: CaseIterable, Sendable {
    case overview, forecast, sessions, cache, projects, quota

    var label: String {
        switch self {
        case .overview: String(localized: "Vue d'ensemble")
        case .forecast: String(localized: "Prévision")
        case .sessions: String(localized: "Sessions")
        case .cache: String(localized: "Cache et tokens")
        case .projects: String(localized: "Projets")
        case .quota: String(localized: "Quota")
        }
    }
}

@MainActor @Observable
final class UsageModel {
    var report: UsageReport?
    /// L'onglet Prévision demande le rejeu et la convergence, calculés à la demande.
    var tab: AnalysisTab = .overview { didSet { if tab == .forecast, oldValue != .forecast, let report { computeForecast(report) } } }
    /// Prévision de l'horizon calendaire de la période ; `nil` sur un jour filtré ou avec moins de 3 jours d'historique.
    var forecast: UsageForecast?
    /// Quotas projetés jusqu'à leur reset : périmètre « Tout » sans filtre seulement (le quota compte tout).
    var quotaForecasts: [QuotaForecast] = []
    var computedAt: Date?
    var scanning = false
    var monthlyBudget: Double? = UsageSettings.monthlyBudget {
        didSet {
            guard oldValue != monthlyBudget, persists else { return }
            UsageSettings.monthlyBudget = monthlyBudget
            WidgetCenter.shared.reloadTimelines(ofKind: UsageSettings.widgetKind)
            evaluateAlerts()
        }
    }
    var forecastAlerts: Bool = UsageSettings.forecastAlerts {
        didSet {
            guard oldValue != forecastAlerts, persists else { return }
            UsageSettings.forecastAlerts = forecastAlerts
            if forecastAlerts { requestNotifications() }
            evaluateAlerts()
        }
    }
    /// Niveau le plus haut des dépassements projetés (teinte de la barre des menus) ; `.normal` sans alertes.
    var alertLevel = UsageQuota.Gauge.Level.normal
    var alerts: [ForecastAlert] = []
    /// Filtre croisé : un clic sur un projet, un modèle ou un jour filtre toute la fenêtre.
    var filter = UsageFilter() { didSet { if oldValue != filter { refresh() } } }
    /// Date survolée, partagée par tous les graphes temporels ; l'infobulle ne s'affiche que dans `activeChart`.
    var hoverDate: Date?
    var activeChart: String?
    /// Onglet Projets : tous les projets, même minimes.
    var showsAllProjects = false
    var period: UsagePeriod = UsageSettings.period { didSet { settingsChanged(oldValue != period) } }
    var scope: UsageScope = UsageSettings.scope { didSet { settingsChanged(oldValue != scope) } }
    var toast: String?

    /// La démo ne touche pas aux réglages partagés avec le widget.
    @ObservationIgnored var persists = true
    @ObservationIgnored var onReport: (UsageReport) -> Void = { _ in }
    @ObservationIgnored var onOpenAnalysis: () -> Void = {}
    @ObservationIgnored var onAlertLevel: (UsageQuota.Gauge.Level) -> Void = { _ in }
    @ObservationIgnored private var store: UsageStore?
    @ObservationIgnored private var cli: ClaudeCLI?
    @ObservationIgnored private var quotaAttempt: Date?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func refresh() {
        do {
            if store == nil { store = try UsageStore.openDefault() }
            let r = try store!.report(period: period, scope: scope, filter: filter)
            if report != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                withAnimation(.snappy(duration: 0.28)) { report = r; computeForecast(r) }
            } else {
                report = r
                computeForecast(r)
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

    /// Scan incrémental hors du thread principal, puis rafraîchit la vue et, sauf pour la surveillance
    /// de la fenêtre Analyse (toutes les 10 s au plus), le widget.
    /// `quota` : demander aussi un relevé neuf à Claude Code (3 s environ), une fois les coûts affichés.
    func scan(widget: Bool = true, quota: QuotaRefresh.Policy = .never) async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        do {
            try await Task.detached(priority: .utility) {
                let store = try UsageStore.openDefault()
                try UsageScanner.scan(store: store)
            }.value
            refresh()
            evaluateAlerts()
        } catch { return flash(String(localized: "Scan : \(error.localizedDescription)")) }
        // La démo ne lance pas le CLI.
        if persists, QuotaRefresh.isDue(quota, capturedAt: report?.quota?.capturedAt, lastAttempt: quotaAttempt) {
            await refreshQuota()
        }
        if widget { WidgetCenter.shared.reloadTimelines(ofKind: UsageSettings.widgetKind) }
    }

    private func refreshQuota() async {
        quotaAttempt = .now
        do {
            if cli == nil { cli = await ClaudeCLI.locate() }
            guard let cli else { throw QuotaRefresh.Failure.cliNotFound }
            try await QuotaRefresh.run(cli)
            try await Task.detached(priority: .utility) {
                try UsageScanner.updateQuota(store: UsageStore.openDefault())
            }.value
            refresh()
            evaluateAlerts()
        } catch {
            cli = nil // déplacé ou réinstallé entre-temps : le prochain essai le cherche à nouveau
            flash(String(localized: "Quota : \(error.localizedDescription)"))
        }
    }

    private func computeForecast(_ r: UsageReport) {
        let input = r.forecastInput
        forecast = r.filter.day == nil ? UsageForecast.make(input, horizon: ForecastHorizon(r.period), detail: tab == .forecast) : nil
        let gauges = r.scope == .all && r.filter.isEmpty ? r.quota?.gauges(now: r.now) ?? [] : []
        quotaForecasts = gauges.compactMap { QuotaForecast.make($0, input: input) }
        computedAt = r.now
    }

    // MARK: Alertes

    /// Budget sur le mois calendaire et quotas, toujours sur tout l'usage sans filtre : ni la période ni le
    /// périmètre affichés ne changent ce qui est notifié.
    func evaluateAlerts() {
        guard persists else { return }
        guard forecastAlerts else {
            alerts = []
            return setAlertLevel(.normal)
        }
        do {
            if store == nil { store = try UsageStore.openDefault() }
            let r = try store!.report(period: .month, scope: .all)
            let input = r.forecastInput
            let quotas = (r.quota?.gauges(now: r.now) ?? []).compactMap { QuotaForecast.make($0, input: input) }
            let alerts = ForecastAlert.evaluate(month: UsageForecast.make(input, horizon: .month, detail: false),
                                                monthlyBudget: monthlyBudget, quotas: quotas, calendar: r.calendar)
            self.alerts = alerts
            setAlertLevel(alerts.contains { $0.level == .critical } ? .critical : alerts.isEmpty ? .normal : .warning)
            notify(alerts)
        } catch { flash(String(localized: "Prévision : \(error.localizedDescription)")) }
    }

    private func setAlertLevel(_ level: UsageQuota.Gauge.Level) {
        alertLevel = level
        onAlertLevel(level)
    }

    /// Une notification par clé (mois budgétaire, fenêtre de quota) : un rafraîchissement ne la répète pas.
    private func notify(_ alerts: [ForecastAlert]) {
        let defaults = UserDefaults.standard
        let (fresh, sent) = ForecastAlert.unsent(alerts, sent: defaults.stringArray(forKey: "forecast.notified") ?? [])
        guard !fresh.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for a in fresh {
            let content = UNMutableNotificationContent()
            content.title = a.title
            content.body = a.body
            center.add(UNNotificationRequest(identifier: a.key, content: content, trigger: nil)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.flash(String(localized: "Notification : \(error.localizedDescription)")) }
            }
        }
        defaults.set(sent, forKey: "forecast.notified")
    }

    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            Task { @MainActor in
                if let error { self?.flash(String(localized: "Notifications : \(error.localizedDescription)")) }
                else if !granted { self?.flash(String(localized: "Notifications refusées : seule la barre des menus change de couleur")) }
            }
        }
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
            .padding(16)
            .frame(width: 640)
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
