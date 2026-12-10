import AppKit
import Observation
import SwiftUI
import WidgetKit

// Briques d'interface des assistants de Brief et d'Usage Claude : étape, fenêtre, widget sur le bureau.

/// Nom affiché de l'app en cours (« Brief », « Usage Claude »), pour les libellés partagés.
enum AppName {
    static var current: String {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String else {
            fatalError("CFBundleName absent de l'Info.plist")
        }
        return name
    }
}

struct SetupStep: Equatable {
    enum Phase: Equatable { case pending, running, done, failed }
    var phase: Phase
    var detail: String

    static func pending(_ d: String) -> SetupStep { SetupStep(phase: .pending, detail: d) }
    static func running(_ d: String) -> SetupStep { SetupStep(phase: .running, detail: d) }
    static func done(_ d: String) -> SetupStep { SetupStep(phase: .done, detail: d) }
    static func failed(_ d: String) -> SetupStep { SetupStep(phase: .failed, detail: d) }
    var isDone: Bool { phase == .done }
}

// MARK: Système

enum AppRelauncher {
    /// Relance `app` une fois ce process terminé (sinon un raccourci global ou l'icône de barre des menus
    /// seraient encore pris), puis quitte.
    @MainActor
    static func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let waiter = Process()
        waiter.executableURL = URL(filePath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", app.path]
        do {
            try waiter.run()
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        NSApp.terminate(nil)
    }
}

enum DesktopWidgets {
    /// Réglages Système → Bureau et Dock → « Afficher les widgets » : sans « Sur le bureau », ils n'y apparaissent pas.
    static var hiddenOnDesktop: Bool {
        let domain = "com.apple.WindowManager" as CFString
        let stageManager = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, domain) as? Bool ?? false
        let key = (stageManager ? "StageManagerHideWidgets" : "StandardHideWidgets") as CFString
        return CFPreferencesCopyAppValue(key, domain) as? Bool ?? false
    }

    static func count(kind: String) async throws -> Int {
        try await WidgetCenter.shared.currentConfigurations().filter { $0.kind == kind }.count
    }

    static func openDesktopSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
    }
}

/// Étape « Widget sur le bureau » : sondée toutes les 2 s tant que la fenêtre est ouverte.
@MainActor @Observable
final class WidgetWatch {
    var step = SetupStep.pending(String(localized: "Clic droit sur le bureau, puis « Modifier les widgets… »."))
    var hidden = false
    /// `false` quand WidgetKit ne répond pas : l'utilisateur confirme lui-même.
    var detection = true

    @ObservationIgnored private let kind: String
    @ObservationIgnored private var poller: Task<Void, Never>?

    init(kind: String) {
        self.kind = kind
    }

    func start() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        poller?.cancel()
        poller = nil
    }

    func check() async {
        hidden = DesktopWidgets.hiddenOnDesktop
        do {
            let placed = try await DesktopWidgets.count(kind: kind) > 0
            detection = true
            if placed {
                step = .done(String(localized: "Le widget est en place."))
            } else if step.isDone {
                step = .pending(String(localized: "Le widget a été retiré."))
            }
        } catch {
            detection = false
        }
    }

    func confirmManually() {
        step = .done(String(localized: "Le widget est en place."))
    }
}

// MARK: Fenêtre

/// Fenêtre d'assistant : barre de titre transparente, taille dictée par le contenu.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    private let title: String
    private let content: () -> AnyView
    /// Ouverture hors démo : vérifications et sondages.
    var onShow: () -> Void = {}
    var onClose: () -> Void = {}
    private(set) var window: NSWindow?

    init<Content: View>(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = { AnyView(content()) }
    }

    var isVisible: Bool { window?.isVisible == true }

    /// `origin` (haut-gauche, repère Cocoa) et `demo` : captures, sans vérification ni sondage.
    func show(at origin: CGPoint? = nil, demo: Bool = false) {
        let window = window ?? makeWindow()
        if !window.isVisible {
            if let origin { window.setFrameTopLeftPoint(origin) } else { window.center() }
            if !demo { onShow() }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: content())
        controller.sizingOptions = .preferredContentSize
        let w = NSWindow(contentViewController: controller)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        window = w
        return w
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) { onClose() }
}

// MARK: Composants

struct SetupHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct StepRow<Extra: View>: View {
    let number: Int
    let title: LocalizedStringKey
    let step: SetupStep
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
    let phase: SetupStep.Phase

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

/// Ligne facultative : symbole, titre avec la pastille « Facultatif », détail, action à droite.
struct OptionalRow<Trailing: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: String
    let failed: Bool
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 12.5, weight: .medium))
                    Text("Facultatif")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                        .foregroundStyle(.secondary)
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 10)
    }
}

/// Réglage fait sans clic ; un clic le répare quand il a échoué.
struct AutoChip: View {
    let step: SetupStep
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

struct AutoChips: View {
    let chips: [AutoChip]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Réglé automatiquement").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.tertiary)
            HStack(spacing: 6) { ForEach(chips.indices, id: \.self) { chips[$0] } }
        }
        .padding(.horizontal, 10)
    }
}

/// Contenu déplié de l'étape widget : les trois gestes, l'alerte « masqués », la détection.
struct WidgetGuide: View {
    let watch: WidgetWatch

    var body: some View {
        let app = AppName.current
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                GestureChip(symbol: "cursorarrow.click.2", text: String(localized: "Clic droit"))
                chevron
                GestureChip(symbol: "square.grid.2x2", text: String(localized: "Modifier les widgets…"))
                chevron
                GestureChip(symbol: "magnifyingglass", text: String(localized: "\(app), puis glisser"))
            }
            if watch.hidden {
                HStack(spacing: 6) {
                    Label("Les widgets sont masqués sur le bureau.", systemImage: "eye.slash")
                        .foregroundStyle(.orange)
                    Button("Ouvrir Bureau et Dock") { DesktopWidgets.openDesktopSettings() }
                        .controlSize(.small)
                }
                .font(.system(size: 11))
            }
            HStack(spacing: 6) {
                if watch.detection {
                    ProgressView().controlSize(.mini)
                    Text("\(app) détecte le widget dès qu'il est posé.")
                } else {
                    Text("\(app) ne peut pas le détecter sur ce Mac.")
                    Button("C'est fait") { watch.confirmManually() }.controlSize(.small)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
    }
}

private struct GestureChip: View {
    let symbol: String
    let text: String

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

/// `--demo-setup <état> [--at x,y]` : lecture commune des arguments de démo des assistants.
struct SetupDemoArgs {
    let state: String
    let origin: CGPoint

    static func parse() -> SetupDemoArgs? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-setup"), i + 1 < args.count else { return nil }
        let at = args.firstIndex(of: "--at").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }?
            .split(separator: ",").compactMap { Double($0) } ?? [200, 900]
        return SetupDemoArgs(state: args[i + 1], origin: CGPoint(x: at[0], y: at[1]))
    }
}
