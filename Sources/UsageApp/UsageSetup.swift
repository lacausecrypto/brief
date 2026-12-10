import AppKit
import Observation
import ServiceManagement
import SwiftUI

/// Assistant d'Usage Claude : rien à installer ni à connecter. Il sort l'app de l'image disque, dit si
/// Claude Code a déjà un historique, propose le quota (statusline) et guide le dépôt du widget.
@MainActor @Observable
final class UsageSetupModel {
    var needsMove = false
    var location = SetupStep.pending(String(localized: "\(AppName.current) tourne depuis l'image disque : il doit être copié dans Applications pour que le widget apparaisse."))
    var history = SetupStep.running(String(localized: "Recherche…"))
    var quota = SetupStep.running(String(localized: "Recherche…"))
    /// `nil` tant que l'état du quota n'a pas pu être lu.
    var quotaFeed: QuotaStatusline.Feed?
    /// Un quota est déjà lisible (cache de Claude Code ou statusline) : rien à brancher.
    var quotaReceived = false
    var loginItem = SetupStep.running("")
    let widgetWatch = WidgetWatch(kind: UsageSettings.widgetKind)
    var isRunning = false

    var widget: SetupStep {
        get { widgetWatch.step }
        set { widgetWatch.step = newValue }
    }

    @ObservationIgnored var onFinish: () -> Void = {}
    /// Le quota vient d'être branché ou retiré : un scan relit `rate-limits.json`.
    @ObservationIgnored var onQuotaChanged: () -> Void = {}
    @ObservationIgnored private var quotaPoller: Task<Void, Never>?
    @ObservationIgnored private let paths = QuotaStatusline.Paths.current

    // MARK: Fenêtre

    func appear() {
        refresh()
        widgetWatch.start()
        // Une fois branché, le quota arrive au prochain message de Claude Code : on le guette.
        quotaPoller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                self?.refreshQuota()
            }
        }
    }

    func disappear() {
        widgetWatch.stop()
        quotaPoller?.cancel()
        quotaPoller = nil
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: "setup.completed")
        onFinish()
    }

    func refresh() {
        needsMove = AppLocation.check(Bundle.main.bundleURL) == .needsMove
        history = Self.hasTranscripts()
            ? .done(String(localized: "Historique de Claude Code trouvé : tout est lu sur ce Mac, rien n'est envoyé."))
            : .pending(String(localized: "Aucune session Claude Code sur ce Mac pour l'instant. Usage Claude se remplit dès la première."))
        refreshQuota()
        switch SMAppService.mainApp.status {
        case .enabled: loginItem = .done(String(localized: "Ouverture à la session"))
        case .requiresApproval: loginItem = .failed(String(localized: "Ouverture à la session à approuver"))
        default: loginItem = .pending(String(localized: "Ouverture à la session désactivée"))
        }
    }

    // MARK: Emplacement

    func move() async {
        isRunning = true
        defer { isRunning = false }
        location = .running(String(localized: "Copie dans Applications…"))
        do {
            let moved = try await AppMover.move(Bundle.main.bundleURL, to: SetupPaths.applications)
            AppRelauncher.relaunch(moved)
        } catch {
            location = .failed(error.localizedDescription)
        }
    }

    // MARK: Quota

    func refreshQuota() {
        do {
            let feed = try QuotaStatusline.feed(paths)
            quotaFeed = feed
            let latest = UsageScanner.latestQuota([.statusline(paths.quota), .claudeCache(AppIdentity.claudeGlobalConfig)])
            quotaReceived = latest != nil
            if let pct = latest?.fiveHour?.usedPercentage {
                quota = .done(String(localized: "Quota reçu · 5 h : \(Int(pct.rounded())) %"))
                return
            }
            switch feed {
            case .absent:
                quota = .pending(String(localized: "Pas encore de quota : Claude Code le garde en cache après une session, ou le transmet à sa statusline. Activer y branche Usage Claude ; ta statusline actuelle reste affichée."))
            case .existing, .ours:
                if feed == .ours {
                    quota = .done(String(localized: "Activé. Le quota arrive avec ton prochain message dans Claude Code."))
                } else {
                    quota = .done(String(localized: "Ta statusline écrit déjà le quota."))
                }
            }
        } catch {
            quotaFeed = nil
            quota = .failed(error.localizedDescription)
        }
    }

    func enableQuota() {
        do {
            try QuotaStatusline.install(paths)
        } catch {
            quota = .failed(error.localizedDescription)
            return
        }
        refreshQuota()
        onQuotaChanged()
    }

    func disableQuota() {
        do {
            try QuotaStatusline.remove(paths)
        } catch {
            quota = .failed(error.localizedDescription)
            return
        }
        refreshQuota()
        onQuotaChanged()
    }

    func fixLoginItem() {
        if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        do { try LoginItem.set(true) } catch { loginItem = .failed(error.localizedDescription) }
        refresh()
    }

    /// Un transcript suffit : Claude Code a déjà servi sur ce Mac. Dossier absent = aucun historique.
    static func hasTranscripts(root: URL = TranscriptImporter.defaultRoot) -> Bool {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return false }
        for case let url as URL in walker where url.pathExtension == "jsonl" { return true }
        return false
    }
}

struct UsageSetupView: View {
    @Bindable var model: UsageSetupModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetupHeader(
                title: String(localized: "Configurer Usage Claude"),
                subtitle: String(localized: "Rien à installer ni à connecter : Usage Claude lit l'historique de Claude Code. Il ne te reste qu'à poser le widget.")
            )
            VStack(spacing: 4) {
                if model.needsMove {
                    StepRow(number: 0, title: "Copier dans Applications", step: model.location, expanded: false) { EmptyView() }
                }
                StepRow(number: 1, title: "Historique de Claude Code", step: model.history, expanded: false) { EmptyView() }
                StepRow(number: 2, title: "Widget sur le bureau", step: model.widget, expanded: !model.needsMove && !model.widget.isDone) {
                    WidgetGuide(watch: model.widgetWatch)
                }
            }
            OptionalRow(symbol: "gauge.with.dots.needle.50percent", title: "Quota 5 h / 7 j", detail: model.quota.detail, failed: model.quota.phase == .failed) {
                quotaAction
            }
            AutoChips(chips: [AutoChip(step: model.loginItem) { model.fixLoginItem() }])
            footer
        }
        .padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 18)
        .frame(width: 520)
        .animation(reduceMotion ? nil : .snappy, value: model.widget)
        .animation(reduceMotion ? nil : .snappy, value: model.quota)
        .animation(reduceMotion ? nil : .snappy, value: model.location)
    }

    @ViewBuilder private var quotaAction: some View {
        switch model.quotaFeed {
        case .absent?:
            if model.quotaReceived {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            } else {
                Button("Activer") { model.enableQuota() }.controlSize(.small)
            }
        case .ours?:
            Button("Retirer") { model.disableQuota() }.controlSize(.small)
        case .existing?:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        case nil:
            Button("Réessayer") { model.refreshQuota() }.controlSize(.small)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()
            if model.needsMove {
                Button("Plus tard") { NSApp.keyWindow?.close() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isRunning)
                Button(model.isRunning ? "Copie dans Applications…" : "Copier dans Applications") { Task { await model.move() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(model.isRunning)
            } else {
                Button(model.widget.isDone ? "Terminer" : "Terminer sans widget") { model.finish() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
        .padding(.top, 2)
    }
}

/// `--demo-setup move|start|empty|done [--at x,y]` : l'assistant figé, pour les captures.
struct UsageSetupDemo {
    enum State: String { case move, start, empty, done }
    let state: State
    let origin: CGPoint

    static func fromArguments() -> UsageSetupDemo? {
        guard let args = SetupDemoArgs.parse(), let state = State(rawValue: args.state) else { return nil }
        return UsageSetupDemo(state: state, origin: args.origin)
    }

    @MainActor
    func apply(to m: UsageSetupModel) {
        m.needsMove = state == .move
        m.loginItem = .done(String(localized: "Ouverture à la session"))
        m.history = state == .empty
            ? .pending(String(localized: "Aucune session Claude Code sur ce Mac pour l'instant. Usage Claude se remplit dès la première."))
            : .done(String(localized: "Historique de Claude Code trouvé : tout est lu sur ce Mac, rien n'est envoyé."))
        m.quotaFeed = .absent
        m.quota = .pending(String(localized: "Pas encore de quota : Claude Code le garde en cache après une session, ou le transmet à sa statusline. Activer y branche Usage Claude ; ta statusline actuelle reste affichée."))
        if state == .done {
            m.quotaFeed = .ours
            m.quota = .done(String(localized: "Quota reçu · 5 h : \(42) %"))
            m.widget = .done(String(localized: "Le widget est en place."))
        }
    }
}
