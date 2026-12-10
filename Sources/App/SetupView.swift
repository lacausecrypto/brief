import AppKit
import SwiftUI

/// Fenêtre de l'assistant : ouverte au premier lancement, quand Claude Code ne répond plus, ou depuis le menu.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    private let model: SetupModel
    private(set) var window: NSWindow?

    init(model: SetupModel) {
        self.model = model
    }

    var isVisible: Bool { window?.isVisible == true }

    /// `origin` (haut-gauche) et `demo` : captures, sans vérification ni sondage.
    func show(at origin: CGPoint? = nil, demo: Bool = false) {
        if window == nil {
            let controller = NSHostingController(rootView: SetupView(model: model))
            controller.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: controller)
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.title = String(localized: "Configurer Brief")
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            window = w
        }
        guard let window else { return }
        if !window.isVisible {
            if let origin { window.setFrameTopLeftPoint(origin) } else { window.center() }
            if !demo { model.appear() }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) { model.disappear() }
}

struct SetupView: View {
    @Bindable var model: SetupModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Configurer Brief").font(.system(size: 17, weight: .semibold))
                Text("Un clic installe et règle tout ce qui peut l'être. Il ne te restera que deux gestes : te connecter et poser le widget.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
                        TextField("Code affiché", text: $model.loginCode)
                            .textFieldStyle(.roundedBorder)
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

    @ViewBuilder private var widgetExtra: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Gesture(symbol: "cursorarrow.click.2", text: "Clic droit")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                Gesture(symbol: "square.grid.2x2", text: "Modifier les widgets…")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                Gesture(symbol: "magnifyingglass", text: "Brief, puis glisser")
            }
            if model.widgetsHidden {
                HStack(spacing: 6) {
                    Label("Les widgets sont masqués sur le bureau.", systemImage: "eye.slash")
                        .foregroundStyle(.orange)
                    Button("Ouvrir Bureau et Dock") { model.openDesktopSettings() }
                        .controlSize(.small)
                }
                .font(.system(size: 11))
            }
            HStack(spacing: 6) {
                if model.widgetDetection {
                    ProgressView().controlSize(.mini)
                    Text("Brief détecte le widget dès qu'il est posé.")
                } else {
                    Text("Brief ne peut pas le détecter sur ce Mac.")
                    Button("C'est fait") { model.confirmWidgetManually() }.controlSize(.small)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Facultatif et automatique

    private var optionalRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "arrow.turn.down.left")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Collage direct").font(.system(size: 12.5, weight: .medium))
                    Text("Facultatif")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                        .foregroundStyle(.secondary)
                }
                Text(model.paste.detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if model.paste.isDone {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            } else {
                Button("Autoriser…") { model.requestPaste() }.controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
    }

    private var automaticRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Réglé automatiquement").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.tertiary)
            HStack(spacing: 6) {
                AutoChip(step: model.loginItem) { model.fixLoginItem() }
                AutoChip(step: model.hotKey)
                AutoChip(step: model.history) { Task { await model.importHistory() } }
            }
        }
        .padding(.horizontal, 10)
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
                .tint(Theme.accent)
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
            .tint(Theme.accent)
            .disabled(model.isRunning)
        }
    }
}

// MARK: Composants

struct StepRow<Extra: View>: View {
    let number: Int
    let title: LocalizedStringKey
    let step: SetupModel.Step
    let expanded: Bool
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                StepBadge(number: number, phase: step.phase).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(step.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(step.phase == .failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
            }
            if expanded {
                extra()
                    .padding(.leading, 32)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(expanded ? AnyShapeStyle(.quaternary.opacity(0.45)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Theme.inner))
    }
}

struct StepBadge: View {
    let number: Int
    let phase: SetupModel.Step.Phase

    var body: some View {
        ZStack {
            switch phase {
            case .pending:
                Circle().strokeBorder(.tertiary, lineWidth: 1.2)
                Text(verbatim: number == 0 ? "↓" : "\(number)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            case .running:
                ProgressView().controlSize(.small)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.accent)
                    .transition(.scale.combined(with: .opacity))
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.orange)
            }
        }
        .frame(width: 22, height: 22)
    }
}

private struct Gesture: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Text(text).lineLimit(1).fixedSize()
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 7))
    }
}

/// Réglage fait sans clic ; un clic le répare quand il a échoué.
private struct AutoChip: View {
    let step: SetupModel.Step
    var fix: (() -> Void)?

    var body: some View {
        let label = HStack(spacing: 4) {
            switch step.phase {
            case .done: Image(systemName: "checkmark").foregroundStyle(Theme.accent)
            case .running: ProgressView().controlSize(.mini)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .pending: Image(systemName: "minus").foregroundStyle(.tertiary)
            }
            Text(step.detail).lineLimit(1)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary.opacity(0.5), in: .capsule)

        if let fix, step.phase == .failed || step.phase == .pending {
            Button(action: fix) { label }.buttonStyle(.plain).help("Cliquer pour réparer")
        } else {
            label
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
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-setup"), i + 1 < args.count, let state = State(rawValue: args[i + 1]) else { return nil }
        let at = args.firstIndex(of: "--at").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }?
            .split(separator: ",").compactMap { Double($0) } ?? [200, 900]
        return SetupDemo(state: state, origin: CGPoint(x: at[0], y: at[1]))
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
