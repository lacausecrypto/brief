import AppKit
import SwiftUI
import WidgetKit

final class BriefPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

/// Panneau flottant façon Spotlight : ne vole pas le focus de l'app au premier plan,
/// grandit vers le bas depuis un bord haut fixe, se ferme quand il perd le clavier.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private let panel: BriefPanel
    private let model: AppModel
    private var previousApp: NSRunningApplication?
    private var shrinkTask: Task<Void, Never>?
    private var pinnedForDemo = false

    var windowNumber: Int { panel.windowNumber }
    var frame: NSRect { panel.frame }

    init(model: AppModel) {
        self.model = model
        panel = BriefPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 120),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false // l'ombre vient du verre SwiftUI
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onEscape = { [weak model] in model?.escape() }
        panel.contentView = NSHostingView(rootView: RootView(model: model) { [weak self] size in self?.fit(size) })

        model.onClose = { [weak self] in self?.hide() }
        model.onPaste = { [weak self] text in self?.paste(text) }
    }

    func toggle() { panel.isVisible ? hide() : show() }

    func show(at origin: CGPoint? = nil) {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        pinnedForDemo = origin != nil
        if !panel.isVisible { place(origin) }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 1
        }
        model.focusToken += 1
        model.refreshLibrary()
    }

    func hide() {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in self?.panel.orderOut(nil) }
        })
    }

    func windowDidResignKey(_ notification: Notification) {
        if !pinnedForDemo { hide() }
    }

    private func paste(_ text: String) {
        model.copy(text)
        guard Paster.isTrusted else {
            Paster.requestTrust()
            model.flash(String(localized: "Copié. Autorise Brief dans Accessibilité pour coller directement."))
            return
        }
        hide()
        Paster.paste(into: previousApp)
    }

    /// Haut du panneau au tiers supérieur de l'écran qui porte la souris.
    private func place(_ origin: CGPoint?) {
        if let origin {
            panel.setFrameTopLeftPoint(origin)
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameTopLeftPoint(CGPoint(x: area.midX - size.width / 2, y: area.maxY - area.height * 0.2))
    }

    /// Suit la taille du contenu en gardant le bord haut fixe. Grandir est immédiat ;
    /// rétrécir attend la fin de l'animation SwiftUI pour ne pas la rogner.
    private func fit(_ size: CGSize) {
        let target = CGSize(width: ceil(size.width), height: ceil(size.height))
        guard target != panel.frame.size, target.width > 0, target.height > 0 else { return }
        shrinkTask?.cancel()
        let apply = { [panel] in
            var f = panel.frame
            let top = f.maxY
            let centerX = f.midX
            f.size = target
            f.origin = CGPoint(x: centerX - target.width / 2, y: top - target.height)
            panel.setFrame(f, display: true)
        }
        if target.height >= panel.frame.height && target.width >= panel.frame.width {
            apply()
        } else {
            shrinkTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                apply()
            }
        }
    }
}

/// `--demo <état> [--at x,y]` : panneau rempli de données fictives pour les captures.
struct DemoMode {
    enum State: String { case idle, thinking, result, library }
    let state: State
    let origin: CGPoint

    static func fromArguments() -> DemoMode? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo"), i + 1 < args.count, let state = State(rawValue: args[i + 1]) else { return nil }
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let at = value("--at")?.split(separator: ",").compactMap { Double($0) } ?? [200, 900]
        return DemoMode(state: state, origin: CGPoint(x: at[0], y: at[1]))
    }

    @MainActor
    func apply(to model: AppModel) {
        let sample = Sample.current
        model.input = sample.idea
        switch state {
        case .idle:
            model.input = ""
        case .thinking:
            model.phase = .thinking
        case .result:
            model.resultInput = model.input
            model.currentID = 1
            model.output = sample.output
            model.phase = .done
        case .library:
            model.showLibrary = true
        }
    }

    /// Idée et résultat fictifs, dans la langue de l'app (le résultat d'une vraie idée suit la langue de l'idée).
    struct Sample {
        let idea: String
        let output: BriefOutput

        static var current: Sample { PromptLanguage.current == .fr ? fr : en }

        static let fr = Sample(
            idea: "refais la page réglages d'atlas, trop longue, sections pliables, soit rigoureux",
            output: BriefOutput(
                prompt: "Refonds la page Réglages d'Atlas, soit rigoureux :\n- regroupe les options en 4 sections pliables (Compte, Apparence, Notifications, Avancé) ;\n- une seule action principale par section, valeurs par défaut explicites ;\n- garde le design system existant, rendu vérifié sur mobile, tablette et desktop avant validation.",
                criteria: ["Chaque réglage se trouve en 2 clics au plus", "Rendu vérifié à 390, 768 et 1440 px"],
                questions: ["La section « Avancé » reste-t-elle repliée par défaut ?"]
            )
        )

        static let en = Sample(
            idea: "redo atlas settings page, way too long, collapsible sections, be rigorous",
            output: BriefOutput(
                prompt: "Redesign the Atlas Settings page, be rigorous:\n- group the options into 4 collapsible sections (Account, Appearance, Notifications, Advanced);\n- one primary action per section, explicit default values;\n- keep the existing design system, rendering checked on mobile, tablet and desktop before sign-off.",
                criteria: ["Every setting is reachable in 2 clicks or fewer", "Rendering checked at 390, 768 and 1440 px"],
                questions: ["Should the Advanced section stay collapsed by default?"]
            )
        )
    }
}
