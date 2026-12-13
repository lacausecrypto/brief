import AppKit
import SwiftUI

struct SetupView: View {
    @Bindable var model: SetupModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var codeFocused: Bool

    private enum Current { case location, cli, account, trial, widget, none }

    /// La première étape non faite : la seule dépliée.
    private var current: Current {
        if model.needsMove { return .location }
        if !model.cli.isDone { return .cli }
        if !model.account.isDone { return .account }
        if !model.trial.isDone { return .trial }
        if !model.widget.isDone { return .widget }
        return .none
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            VStack(spacing: 4) {
                if model.needsMove {
                    StepRow(number: 0, title: "Copier dans Applications", step: model.location, expanded: false) { EmptyView() }
                }
                StepRow(number: 1, title: "Claude Code", step: model.cli, expanded: false) { EmptyView() }
                StepRow(number: 2, title: "Compte Claude", step: model.account, expanded: current == .account) { accountExtra }
                StepRow(number: 3, title: "Premier essai", step: model.trial, expanded: current == .trial || showTrialResult) { trialExtra }
                StepRow(number: 4, title: "Widget sur le bureau", step: model.widget, expanded: current == .widget) { widgetExtra }
            }
            optionalRow
            automaticRow
            footer
        }
        .padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 18)
        .frame(width: 520)
        .animation(reduceMotion ? nil : .snappy, value: model.cli)
        .animation(reduceMotion ? nil : .snappy, value: model.account)
        .animation(reduceMotion ? nil : .snappy, value: model.trial)
        .animation(reduceMotion ? nil : .snappy, value: model.widget)
        .animation(reduceMotion ? nil : .snappy, value: model.manualLoginURL)
    }

    private var showTrialResult: Bool { model.trial.phase != .pending && !model.trialOutput.prompt.isEmpty }

    // MARK: En-tête

    private var header: some View {
        SetupHeader(
            title: String(localized: "Configurer Brief"),
            subtitle: String(localized: "Un clic installe et règle tout ce qui peut l'être. Il ne te restera que deux gestes : te connecter et poser le widget.")
        )
    }

    // MARK: Étapes

    @ViewBuilder private var accountExtra: some View {
        if model.account.phase == .running {
            if let _ = model.manualLoginURL {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Le navigateur ne s'est pas ouvert, ou la page affiche un code ?")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Button("Ouvrir la page") { model.openLoginPage() }
                        // Champ nu : l'anneau de focus système est bleu, le contour neutre le remplace.
                        TextField("Code affiché", text: $model.loginCode)
                            .textFieldStyle(.plain)
                            .focused($codeFocused)
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.ink.opacity(codeFocused ? 0.35 : 0), lineWidth: 1)
                            }
                            .onSubmit { model.submitLoginCode() }
                        Button("Valider") { model.submitLoginCode() }
                            .disabled(model.loginCode.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .controlSize(.small)
                }
            }
        } else {
            Toggle("J'utilise la facturation API (compte Console)", isOn: $model.useConsole)
                .toggleStyle(.checkbox)
                .tint(Theme.ink)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .disabled(model.isRunning)
        }
    }

    @ViewBuilder private var trialExtra: some View {
        if showTrialResult {
            Text(model.trialOutput.prompt)
                .font(.system(size: 12))
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
                .contentTransition(.opacity)
        } else if model.trial.phase != .running {
            TextField("Une idée à réécrire", text: $model.trialIdea, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .lineLimit(1...3)
                .padding(8)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
                .disabled(model.isRunning)
        }
    }

    private var widgetExtra: some View { WidgetGuide(watch: model.widgetWatch) }

    // MARK: Facultatif et automatique

    private var optionalRow: some View {
        OptionalRow(symbol: "arrow.turn.down.left", title: "Collage direct", detail: model.paste.detail, failed: false) {
            if model.paste.isDone {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ink)
            } else {
                Button("Autoriser…") { model.requestPaste() }.controlSize(.small)
            }
        }
    }

    private var automaticRow: some View {
        AutoChips(chips: [
            AutoChip(step: model.loginItem) { model.fixLoginItem() },
            AutoChip(step: model.hotKey),
            AutoChip(step: model.history) { Task { await model.importHistory() } },
        ])
    }

    // MARK: Pied

    private var footer: some View {
        HStack(spacing: 8) {
            if model.requiredDone, let label = model.shortcut {
                Text("Ouvre Brief avec \(label)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isRunning {
                Button("Annuler") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            } else if !model.requiredDone {
                Button("Plus tard") { NSApp.keyWindow?.close() }
                    .keyboardShortcut(.cancelAction)
            }
            primary
        }
        .padding(.top, 2)
    }

    @ViewBuilder private var primary: some View {
        if model.requiredDone {
            Button(model.widget.isDone ? "Terminer" : "Terminer sans widget") { model.finish() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Theme.ink)
        } else {
            Button {
                model.configure()
            } label: {
                if model.isRunning {
                    Text("Configuration…")
                } else if [model.location, model.cli, model.account, model.trial].contains(where: { $0.phase == .failed }) {
                    Text("Réessayer")
                } else {
                    Text("Configurer")
                }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .tint(Theme.ink)
            .disabled(model.isRunning)
        }
    }
}

// MARK: Démo

/// `--demo-setup <état> [--at x,y]` : l'assistant figé dans un état, pour les captures.
struct SetupDemo {
    enum State: String { case start, install, login, trial, widget, done }
    let state: State
    let origin: CGPoint

    static func fromArguments() -> SetupDemo? {
        guard let args = SetupDemoArgs.parse(), let state = State(rawValue: args.state) else { return nil }
        return SetupDemo(state: state, origin: args.origin)
    }

    @MainActor
    func apply(to m: SetupModel) {
        let fr = PromptLanguage.current == .fr
        m.needsMove = false
        m.loginItem = .done(String(localized: "Ouverture à la session"))
        m.shortcut = HotKey.presets[0].label
        m.hotKey = .done(String(localized: "Raccourci \(HotKey.presets[0].label)"))
        m.history = .done(String(localized: "\(312) prompts importés"))
        m.paste = .pending(String(localized: "⌥↩ colle le résultat directement dans l'app d'où tu viens."))
        m.cli = .pending(String(localized: "Pas encore installé. Brief l'installe pour toi (environ 1 min)."))
        m.account = .pending(String(localized: "Ton compte Claude (Pro, Max ou facturation API)."))
        m.trial = .pending(String(localized: "Brief réécrit une idée pour vérifier que tout fonctionne."))
        m.widget = .pending(String(localized: "Clic droit sur le bureau, puis « Modifier les widgets… »."))
        let installed = SetupModel.versionLabel("2.1.341")
        let connected = SetupModel.accountLabel(AuthStatus(loggedIn: true, authMethod: "claude.ai", subscriptionType: "max"))
        let result = fr
            ? "Ajoute un mode sombre au site, propre et sans régression :\n- bascule clair/sombre qui suit le réglage du système ;\n- couleurs passées en variables, contrastes AA vérifiés ;\n- aucune page existante ne change en mode clair."
            : "Add a dark mode to the website, clean and without regressions:\n- a light/dark switch that follows the system setting;\n- colors moved to variables, AA contrast checked;\n- no existing page changes in light mode."
        switch state {
        case .start:
            break
        case .install:
            m.isRunning = true
            m.cli = .running(String(localized: "Téléchargement de Claude Code…"))
        case .login:
            m.isRunning = true
            m.cli = .done(installed)
            m.account = .running(String(localized: "Connecte-toi dans la page qui vient de s'ouvrir. Brief continue tout seul ensuite."))
            m.manualLoginURL = URL(string: "https://claude.com/cai/oauth/authorize")
        case .trial:
            m.isRunning = true
            m.cli = .done(installed)
            m.account = .done(connected)
            m.trial = .running(String(localized: "Brief réécrit ton idée avec Haiku…"))
            m.trialOutput = BriefOutput(prompt: String(result.prefix(90)))
        case .widget, .done:
            m.cli = .done(installed)
            m.account = .done(connected)
            m.trial = .done(String(localized: "Ça marche. Ce prompt est dans ta bibliothèque et dans le widget."))
            m.trialOutput = BriefOutput(prompt: result)
            if state == .done {
                m.widget = .done(String(localized: "Le widget est en place."))
                m.paste = .done(String(localized: "Autorisé"))
            }
        }
    }
}
