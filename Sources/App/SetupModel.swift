import AppKit
import Observation
import ServiceManagement
import WidgetKit

/// Assistant de configuration : du premier lancement à un widget qui affiche un vrai prompt.
/// Un clic sur « Configurer » enchaîne tout ce qui s'automatise ; restent à l'utilisateur la connexion
/// dans son navigateur et le dépôt du widget, tous deux détectés sans qu'il ait à le signaler.
@MainActor @Observable
final class SetupModel {
    struct Step: Equatable {
        enum Phase: Equatable { case pending, running, done, failed }
        var phase: Phase
        var detail: String

        static func pending(_ d: String) -> Step { Step(phase: .pending, detail: d) }
        static func running(_ d: String) -> Step { Step(phase: .running, detail: d) }
        static func done(_ d: String) -> Step { Step(phase: .done, detail: d) }
        static func failed(_ d: String) -> Step { Step(phase: .failed, detail: d) }
        var isDone: Bool { phase == .done }
    }

    // Étapes guidées
    var needsMove = false
    var location = Step.pending(String(localized: "Brief tourne depuis l'image disque : il doit être copié dans Applications pour que le widget apparaisse."))
    var cli = Step.running(String(localized: "Recherche…"))
    var account = Step.pending(String(localized: "Ton compte Claude (Pro, Max ou facturation API)."))
    var trial = Step.pending(String(localized: "Brief réécrit une idée pour vérifier que tout fonctionne."))
    var widget = Step.pending(String(localized: "Clic droit sur le bureau, puis « Modifier les widgets… »."))
    // Réglé automatiquement
    var loginItem = Step.running("")
    var hotKey = Step.running("")
    var history = Step.running(String(localized: "Import…"))
    // Facultatif
    var paste = Step.pending("")

    var trialIdea = PromptLanguage.current == .fr
        ? "ajoute un mode sombre à mon site, propre, sans rien casser"
        : "add a dark mode to my website, clean, without breaking anything"
    var trialOutput = BriefOutput()
    var useConsole = false
    var manualLoginURL: URL?
    var loginCode = ""
    var widgetsHidden = false
    var widgetDetection = true
    var isRunning = false
    var shortcut: String?

    var requiredDone: Bool { !needsMove && cli.isDone && account.isDone && trial.isDone }
    var allDone: Bool { requiredDone && widget.isDone }

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored var hotKeyLabel: () -> String? = { nil }
    @ObservationIgnored var onFinish: () -> Void = {}
    @ObservationIgnored private var resolved: ClaudeCLI?
    @ObservationIgnored private var chain: Task<Void, Never>?
    @ObservationIgnored private var pollers: [Task<Void, Never>] = []
    @ObservationIgnored private var login: LoginSession?
    @ObservationIgnored private var importing = false

    init(app: AppModel) {
        self.app = app
    }

    // MARK: Cycle de vie de la fenêtre

    /// Vérifications en lecture seule, puis détection continue du widget et de l'Accessibilité.
    func appear() {
        refreshAutomatic()
        Task { await refreshClaude() }
        pollers = [
            Task { [weak self] in
                while !Task.isCancelled {
                    await self?.checkWidget()
                    try? await Task.sleep(for: .seconds(2))
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    self?.checkPaste()
                    try? await Task.sleep(for: .seconds(1.5))
                }
            },
        ]
        // Relance après le déplacement dans Applications : on reprend là où le clic s'était arrêté.
        if UserDefaults.standard.bool(forKey: "setup.autoContinue") {
            UserDefaults.standard.removeObject(forKey: "setup.autoContinue")
            configure()
        }
    }

    func disappear() {
        pollers.forEach { $0.cancel() }
        pollers = []
        cancel()
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: "setup.completed")
        onFinish()
    }

    // MARK: Le clic

    func configure() {
        guard chain == nil else { return }
        chain = Task { [weak self] in
            await self?.runChain()
            self?.chain = nil
        }
    }

    func cancel() {
        login?.cancel()
        chain?.cancel()
    }

    private func runChain() async {
        isRunning = true
        defer { isRunning = false }
        if needsMove {
            await move()
            return
        }
        guard let cli = await ensureCLI(), await ensureAccount(cli) else { return }
        if !trial.isDone { await runTrial(cli) }
    }

    // MARK: Emplacement

    private func move() async {
        location = .running(String(localized: "Copie dans Applications…"))
        do {
            let moved = try await AppMover.move(Bundle.main.bundleURL, to: SetupPaths.applications)
            UserDefaults.standard.set(true, forKey: "setup.autoContinue")
            Self.relaunch(moved)
        } catch {
            location = .failed(error.localizedDescription)
        }
    }

    /// Relance depuis la copie, une fois ce process terminé (sinon le raccourci global serait encore pris).
    static func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let waiter = Process()
        waiter.executableURL = URL(filePath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", app.path]
        do {
            try waiter.run()
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return
        }
        NSApp.terminate(nil)
    }

    // MARK: Claude Code

    /// État actuel sans rien modifier : CLI trouvé ? version ? connecté ?
    func refreshClaude() async {
        needsMove = AppLocation.check(Bundle.main.bundleURL) == .needsMove
        guard let found = try? await ClaudeCLI.resolve() else {
            cli = .pending(String(localized: "Pas encore installé. Brief l'installe pour toi (environ 1 min)."))
            return
        }
        resolved = found
        let version = await found.version()
        do {
            let status = try await found.authStatus()
            cli = .done(Self.versionLabel(version))
            account = status.loggedIn ? .done(Self.accountLabel(status)) : .pending(String(localized: "Pas encore connecté. Brief ouvre la page de connexion dans ton navigateur."))
        } catch SetupError.cliTooOld {
            cli = .pending(String(localized: "Version trop ancienne. Brief la met à jour."))
        } catch {
            cli = .failed(error.localizedDescription)
        }
        if !trial.isDone, (try? app.store.count(filter: .brief)) ?? 0 > 0 {
            trial = .done(String(localized: "Tu as déjà des prompts passés par Brief."))
        }
    }

    private func ensureCLI() async -> ClaudeCLI? {
        do {
            var found = try? await ClaudeCLI.resolve()
            if found == nil {
                cli = .running(String(localized: "Téléchargement de Claude Code…"))
                try await ClaudeInstaller.install(home: SetupPaths.home) { [weak self] stage in
                    guard stage == .settingUp else { return }
                    Task { @MainActor in self?.cli = .running(String(localized: "Installation…")) }
                }
                found = try await ClaudeCLI.resolve()
            }
            guard let found else { throw OptimizerError.cliNotFound }
            do {
                _ = try await found.authStatus()
            } catch SetupError.cliTooOld {
                cli = .running(String(localized: "Mise à jour de Claude Code…"))
                try await found.update()
                _ = try await found.authStatus()
            }
            cli = .done(Self.versionLabel(await found.version()))
            resolved = found
            return found
        } catch is CancellationError {
            cli = .pending(String(localized: "Installation interrompue."))
        } catch {
            cli = .failed(error.localizedDescription)
        }
        return nil
    }

    private func ensureAccount(_ cli: ClaudeCLI) async -> Bool {
        do {
            let before = try await cli.authStatus()
            if before.loggedIn {
                account = .done(Self.accountLabel(before))
                return true
            }
            account = .running(String(localized: "Connecte-toi dans la page qui vient de s'ouvrir. Brief continue tout seul ensuite."))
            let session = LoginSession()
            login = session
            defer {
                login = nil
                manualLoginURL = nil
                loginCode = ""
            }
            try await session.run(cli, console: useConsole) { [weak self] url in
                Task { @MainActor in self?.manualLoginURL = url }
            }
            let after = try await cli.authStatus()
            guard after.loggedIn else { throw SetupError.loginFailed(String(localized: "Claude Code ne voit toujours aucun compte.")) }
            account = .done(Self.accountLabel(after))
            NSApp.activate()
            return true
        } catch is CancellationError {
            account = .pending(String(localized: "Connexion interrompue."))
        } catch {
            account = .failed(error.localizedDescription)
        }
        return false
    }

    func openLoginPage() {
        guard let manualLoginURL else { return }
        NSWorkspace.shared.open(manualLoginURL)
    }

    func submitLoginCode() {
        guard !loginCode.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        login?.submit(code: loginCode)
        loginCode = ""
    }

    // MARK: Premier essai

    private func runTrial(_ cli: ClaudeCLI) async {
        trial = .running(String(localized: "Brief réécrit ton idée avec Haiku…"))
        trialOutput = BriefOutput()
        do {
            try await trialOnce(cli) { [weak self] in self?.trialOutput = $0 }
            trial = .done(String(localized: "Ça marche. Ce prompt est dans ta bibliothèque et dans le widget."))
        } catch is CancellationError {
            trial = .pending(String(localized: "Essai interrompu."))
        } catch {
            trial = .failed(error.localizedDescription)
            if (error as? OptimizerError) == .notLoggedIn {
                account = .pending(String(localized: "La connexion a expiré. Brief la relance."))
            }
        }
    }

    /// Une vraie optimisation, enregistrée comme celles du panneau : c'est elle qui remplit le widget.
    /// Sans fragment pendant 60 s, l'appel est annulé.
    func trialOnce(_ cli: ClaudeCLI, onUpdate: @escaping @MainActor @Sendable (BriefOutput) -> Void = { _ in }) async throws {
        let idea = trialIdea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty else { throw OptimizerError.noResult }
        let id = try app.store.insert(raw: idea, tags: Tags.extract(from: idea), model: BriefModel.haiku.rawValue)
        do {
            let progress = TrialProgress()
            let stream = cli.stream(idea: idea, system: SystemPrompt.build(), model: .haiku, workDir: try AppModel.workDir())
            let reader = Task { @MainActor in
                for try await chunk in stream {
                    progress.last = .now
                    progress.text += chunk
                    onUpdate(BriefOutput.parse(progress.text))
                }
            }
            let watchdog = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    if Date.now.timeIntervalSince(progress.last) > 60 {
                        progress.timedOut = true
                        reader.cancel()
                        return
                    }
                }
            }
            defer { watchdog.cancel() }
            do {
                try await withTaskCancellationHandler {
                    try await reader.value
                } onCancel: {
                    reader.cancel()
                }
            } catch {
                throw progress.timedOut ? OptimizerError.timeout : error
            }
            if progress.timedOut { throw OptimizerError.timeout }
            try Task.checkCancellation()
            let final = BriefOutput.parse(progress.text)
            guard !final.prompt.isEmpty else { throw OptimizerError.noResult }
            try app.store.saveResult(
                id: id, optimized: final.prompt,
                criteria: final.criteria.map { "- \($0)" }.joined(separator: "\n"),
                questions: final.questions.map { "- \($0)" }.joined(separator: "\n"),
                model: BriefModel.haiku.rawValue
            )
            onUpdate(final)
            app.refreshLibrary()
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // Un essai raté ne laisse pas d'idée orpheline dans la bibliothèque.
            try? app.store.delete(id: id)
            throw error
        }
    }

    // MARK: Widget

    private func checkWidget() async {
        widgetsHidden = Self.widgetsHiddenOnDesktop
        do {
            let configs = try await WidgetCenter.shared.currentConfigurations()
            widgetDetection = true
            if configs.contains(where: { $0.kind == "BriefWidget" }) {
                widget = .done(String(localized: "Le widget est en place."))
            } else if widget.isDone {
                widget = .pending(String(localized: "Le widget a été retiré."))
            }
        } catch {
            // Sans détection, l'utilisateur confirme lui-même (bouton « C'est fait »).
            widgetDetection = false
        }
    }

    func confirmWidgetManually() {
        widget = .done(String(localized: "Le widget est en place."))
    }

    /// Réglages Système → Bureau et Dock → « Afficher les widgets » : sans « Sur le bureau », ils n'y apparaissent pas.
    static var widgetsHiddenOnDesktop: Bool {
        let domain = "com.apple.WindowManager" as CFString
        let stageManager = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, domain) as? Bool ?? false
        let key = (stageManager ? "StageManagerHideWidgets" : "StandardHideWidgets") as CFString
        return CFPreferencesCopyAppValue(key, domain) as? Bool ?? false
    }

    func openDesktopSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
    }

    // MARK: Réglé automatiquement

    func refreshAutomatic() {
        needsMove = AppLocation.check(Bundle.main.bundleURL) == .needsMove
        switch SMAppService.mainApp.status {
        case .enabled: loginItem = .done(String(localized: "Ouverture à la session"))
        case .requiresApproval: loginItem = .failed(String(localized: "Ouverture à la session à approuver"))
        default: loginItem = .pending(String(localized: "Ouverture à la session désactivée"))
        }
        shortcut = hotKeyLabel()
        if let label = shortcut {
            hotKey = .done(String(localized: "Raccourci \(label)"))
        } else {
            hotKey = .failed(String(localized: "Aucun raccourci libre"))
        }
        if !importing { refreshHistory() }
        checkPaste()
    }

    private func refreshHistory() {
        do {
            history = .done(String(localized: "\(try app.store.count(filter: .imported)) prompts importés"))
        } catch {
            history = .failed(error.localizedDescription)
        }
    }

    func importHistory() async {
        importing = true
        defer { importing = false }
        history = .running(String(localized: "Import de l'historique…"))
        do {
            _ = try await app.importPrompts()
            refreshHistory()
        } catch {
            history = .failed(String(localized: "Import impossible : \(error.localizedDescription)"))
        }
    }

    func fixLoginItem() {
        if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        do { try LoginItem.set(true) } catch { loginItem = .failed(error.localizedDescription) }
        refreshAutomatic()
    }

    // MARK: Facultatif

    private func checkPaste() {
        paste = Paster.isTrusted
            ? .done(String(localized: "Autorisé"))
            : .pending(String(localized: "⌥↩ colle le résultat directement dans l'app d'où tu viens."))
    }

    func requestPaste() { Paster.requestTrust() }

    // MARK: Libellés

    static func versionLabel(_ version: String?) -> String {
        version.map { String(localized: "Installé · version \($0)") } ?? String(localized: "Installé")
    }

    static func accountLabel(_ status: AuthStatus) -> String {
        status.plan.map { String(localized: "Connecté · \($0)") } ?? String(localized: "Connecté")
    }

    /// Lancement : CLI trouvé et compte connecté. Tout échec (y compris un délai dépassé) dit « non ».
    static func claudeReady() async -> Bool {
        guard let cli = try? await ClaudeCLI.resolve(), let status = try? await cli.authStatus() else { return false }
        return status.loggedIn
    }
}

/// Texte reçu et dernier signe de vie de l'essai, partagés entre le flux et son chien de garde.
@MainActor
private final class TrialProgress {
    var text = ""
    var last = Date.now
    var timedOut = false
}
