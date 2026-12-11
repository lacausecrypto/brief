import AppKit
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static var shared: AppDelegate?

    private var model: AppModel!
    private var panel: PanelController!
    private var hotKey: HotKey!
    private var statusItem: NSStatusItem!
    private let promptWindow = SystemPromptWindow()
    private var setup: SetupModel!
    private var setupWindow: SetupWindow!
    private var widgetDemo: WidgetDemoWindow?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    /// Une connexion en cours laisserait `claude auth login` orphelin, à l'écoute sur localhost.
    func applicationWillTerminate(_ notification: Notification) {
        setup?.cancel()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        EditMenu.install()
        do {
            model = AppModel(store: try PromptStore(url: try BriefShared.databaseURL()))
        } catch {
            fatalAlert(String(localized: "Base de prompts inaccessible"), error)
        }
        panel = PanelController(model: model)
        hotKey = HotKey { [weak self] in self?.panel.toggle() }
        setup = SetupModel(app: model)
        setup.hotKeyLabel = { [weak self] in self?.hotKey.combo?.label }
        setup.onFinish = { [weak self] in
            self?.setupWindow.close()
            self?.panel.show()
        }
        setupWindow = SetupWindow(title: String(localized: "Configurer Brief")) { [setup = setup!] in SetupView(model: setup) }
        setupWindow.onShow = { [weak self] in self?.setup.appear() }
        setupWindow.onClose = { [weak self] in self?.setup.disappear() }
        model.onSetup = { [weak self] in
            self?.panel.hide()
            self?.setupWindow.show()
        }
        let args = CommandLine.arguments
        let cliMode = ["--import", "--optimize", "--demo", "--demo-prompt", "--setup", "--demo-setup", "--demo-widget"].contains(where: args.contains)
        if !cliMode {
            // Les modes CLI tournent à côté de l'app installée : ni raccourci ni icône en double.
            registerInitialHotKey()
            buildStatusItem()
        }

        if let i = args.firstIndex(of: "--setup"), i + 1 < args.count {
            let action = args[i + 1]
            Task { await runSetupCommand(action) }
            return
        }
        if let demo = WidgetDemoWindow.fromArguments() {
            widgetDemo = WidgetDemoWindow(family: demo.family, origin: demo.origin)
            return
        }
        if let demo = SetupDemo.fromArguments() {
            demo.apply(to: setup)
            setupWindow.show(at: demo.origin, demo: true)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                guard let window = self.setupWindow.window else { fatalError("--demo-setup : fenêtre non créée") }
                let f = window.frame
                let h = NSScreen.screens[0].frame.height
                print("BRIEF_WINDOW_ID=\(window.windowNumber)")
                print("BRIEF_RECT=\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),\(Int(f.height))")
                fflush(stdout)
            }
            return
        }

        if CommandLine.arguments.contains("--import") {
            // Import en ligne de commande : affiche les compteurs et quitte (vérification, scripts).
            do {
                let prompts = try TranscriptImporter.scan()
                let added = try model.store.importPrompts(prompts)
                print("BRIEF_IMPORT found=\(prompts.count) added=\(added) total=\(try model.store.count(filter: .imported))")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Import impossible : \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--optimize"), i + 1 < CommandLine.arguments.count {
            // Même moteur que le panneau, en ligne de commande : flux brut sur stderr, sections sur stdout.
            let idea = CommandLine.arguments[i + 1]
            let fast = CommandLine.arguments.contains("--fast")
            Task {
                do {
                    let cli = try await ClaudeCLI.resolve()
                    var text = ""
                    let start = Date.now
                    var first: TimeInterval?
                    for try await chunk in cli.stream(idea: idea, system: SystemPrompt.build(), model: fast ? .haiku : .sonnet, workDir: try AppModel.workDir()) {
                        if first == nil { first = Date.now.timeIntervalSince(start) }
                        text += chunk
                        FileHandle.standardError.write(Data(chunk.utf8))
                    }
                    let o = BriefOutput.parse(text)
                    print("\n--- premier fragment \(String(format: "%.1f", first ?? -1)) s · total \(String(format: "%.1f", Date.now.timeIntervalSince(start))) s")
                    print("PROMPT:\n\(o.prompt)\nCRITERES: \(o.criteria)\nQUESTIONS: \(o.questions)")
                    exit(0)
                } catch {
                    print("ERREUR: \(error.localizedDescription)")
                    exit(1)
                }
            }
            return
        }
        if args.contains("--demo-prompt") {
            // Éditeur du prompt système, pour les captures (n'enregistre rien tant qu'on ne clique pas).
            promptWindow.show()
            return
        }
        if let demo = DemoMode.fromArguments() {
            demo.apply(to: model)
            panel.show(at: demo.origin)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                // Cadre en coordonnées écran haut-gauche, pour `screencapture -R`.
                let f = self.panel.frame
                let h = NSScreen.screens[0].frame.height
                print("BRIEF_WINDOW_ID=\(panel.windowNumber)")
                print("BRIEF_RECT=\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),\(Int(f.height))")
                fflush(stdout)
            }
            return
        }
        launchSetup()
    }

    /// Premier lancement : import et ouverture à la session sans clic, puis l'assistant. Ensuite, l'assistant
    /// ne revient que s'il n'a pas été terminé ou si Claude Code ne répond plus (désinstallé, déconnecté).
    private func launchSetup() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "didFirstLaunch") {
            defaults.set(true, forKey: "didFirstLaunch")
            defaults.set(false, forKey: "setup.completed")
            defaults.set(true, forKey: "setup.pendingLoginItem")
            Task { await setup.importHistory() }
        } else if defaults.object(forKey: "setup.completed") == nil {
            // Installé avant l'assistant : déjà configuré à la main.
            defaults.set(true, forKey: "setup.completed")
        }
        // Depuis une image disque, l'ouverture à la session pointerait vers un volume qui va disparaître :
        // elle attend la copie dans Applications (la relance repasse ici).
        if defaults.bool(forKey: "setup.pendingLoginItem"), AppLocation.check(Bundle.main.bundleURL) == .ok {
            defaults.removeObject(forKey: "setup.pendingLoginItem")
            do { try LoginItem.set(true) } catch { model.flash(String(localized: "Ouverture à la connexion : \(error.localizedDescription)")) }
        }
        if !defaults.bool(forKey: "setup.completed") {
            setupWindow.show()
        } else {
            Task {
                if await !SetupModel.claudeReady() { setupWindow.show() }
            }
        }
    }

    /// `--setup check|install|login|trial|move` : les étapes de l'assistant sans fenêtre (vérification, scripts).
    private func runSetupCommand(_ action: String) async {
        func emit(_ line: String) {
            print(line)
            fflush(stdout)
        }
        do {
            switch action {
            case "check":
                var line = "BRIEF_SETUP"
                if let cli = try? await ClaudeCLI.resolve() {
                    line += " cli=\(cli.executable.path) version=\(await cli.version() ?? "?")"
                    do {
                        let status = try await cli.authStatus()
                        line += " loggedIn=\(status.loggedIn) plan=\(status.plan ?? "-")"
                    } catch { line += " auth=\"\(error.localizedDescription)\"" }
                } else {
                    line += " cli=none"
                }
                line += " location=\(AppLocation.check(Bundle.main.bundleURL) == .ok ? "ok" : "move")"
                do {
                    line += " widgets=\(try await DesktopWidgets.count(kind: "BriefWidget"))"
                } catch { line += " widgets=\"\(error.localizedDescription)\"" }
                line += " hiddenOnDesktop=\(DesktopWidgets.hiddenOnDesktop)"
                emit(line)
            case "install":
                try await ClaudeInstaller.install(home: SetupPaths.home) { stage in
                    print("BRIEF_SETUP_STAGE=\(stage)")
                    fflush(stdout)
                }
                let cli = try await ClaudeCLI.resolve()
                emit("BRIEF_SETUP installed=\(cli.executable.path) version=\(await cli.version() ?? "?")")
            case "login":
                let cli = try await ClaudeCLI.resolve()
                try await LoginSession().run(cli, console: CommandLine.arguments.contains("--console")) { url in
                    print("BRIEF_SETUP_LOGIN_URL=\(url.host() ?? "?")\(url.path())")
                    fflush(stdout)
                }
                emit("BRIEF_SETUP loggedIn=\(try await cli.authStatus().loggedIn)")
            case "trial":
                let cli = try await ClaudeCLI.resolve()
                if let i = CommandLine.arguments.firstIndex(of: "--idea"), i + 1 < CommandLine.arguments.count {
                    setup.trialIdea = CommandLine.arguments[i + 1]
                }
                try await setup.trialOnce(cli)
                guard let saved = try model.store.list(filter: .brief, limit: 1).first else { throw OptimizerError.noResult }
                emit("BRIEF_SETUP trial=ok id=\(saved.id)\n\(saved.optimized)")
            case "move":
                let moved = try await AppMover.move(Bundle.main.bundleURL, to: SetupPaths.applications)
                emit("BRIEF_SETUP moved=\(moved.path)")
            default:
                FileHandle.standardError.write(Data("Usage : --setup check|install|login|trial|move\n".utf8))
                exit(2)
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("BRIEF_SETUP_ERROR \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    // widget → brief://copy?id=N | brief://open
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == BriefShared.urlScheme {
            switch url.host() {
            case "copy":
                let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == "id" }?.value.flatMap(Int64.init)
                guard let id, let record = try? model.store.record(id: id) else {
                    model.flash(String(localized: "Prompt introuvable"))
                    panel.show()
                    continue
                }
                model.load(record)
                model.copy(record.text)
                panel.show()
            case "open":
                panel.show()
            default:
                model.flash(String(localized: "Lien inconnu : \(url.absoluteString)"))
                panel.show()
            }
        }
    }

    // MARK: Barre des menus

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Brief")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = item(String(localized: "Ouvrir Brief"), #selector(openPanel))
        open.toolTip = hotKey.combo?.label
        menu.addItem(open)
        menu.addItem(item(String(localized: "Bibliothèque"), #selector(openLibrary)))
        menu.addItem(.separator())

        menu.addItem(submenu(String(localized: "Modèle"), BriefModel.allCases.map { m in
            let i = item(m.label, #selector(pickModel(_:)))
            i.representedObject = m.rawValue
            i.state = model.model == m ? .on : .off
            return i
        }))
        menu.addItem(submenu(String(localized: "Raccourci"), HotKey.presets.map { c in
            let i = item(c.label, #selector(pickHotKey(_:)))
            i.representedObject = c.id
            i.state = hotKey.combo == c ? .on : .off
            return i
        }))
        let prompt = item(String(localized: "Prompt système…"), #selector(openSystemPrompt))
        if SystemPrompt.isCustomized(.current) { prompt.state = .mixed }
        menu.addItem(prompt)
        let login = item(String(localized: "Lancer à l'ouverture de session"), #selector(toggleLogin))
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)
        let paste = item(Paster.isTrusted ? String(localized: "Collage direct autorisé") : String(localized: "Autoriser le collage direct (⌥↩)…"),
                         #selector(requestPaste))
        paste.isEnabled = !Paster.isTrusted
        menu.addItem(paste)
        menu.addItem(item(String(localized: "Importer l'historique Claude Code"), #selector(importHistory)))
        menu.addItem(item(String(localized: "Assistant de configuration…"), #selector(openSetup)))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Quitter Brief"), #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        items.forEach(sub.addItem)
        parent.submenu = sub
        return parent
    }

    @objc private func openPanel() { panel.show() }
    @objc private func openSystemPrompt() { promptWindow.show() }
    @objc private func openSetup() { setupWindow.show() }
    @objc private func openLibrary() {
        panel.show()
        if !model.showLibrary { model.toggleLibrary() }
    }
    @objc private func pickModel(_ sender: NSMenuItem) {
        model.model = BriefModel(rawValue: sender.representedObject as! String)!
    }
    @objc private func pickHotKey(_ sender: NSMenuItem) { registerHotKey(id: sender.representedObject as! String) }
    @objc private func toggleLogin() {
        do { try LoginItem.set(!LoginItem.isEnabled) } catch { alert(String(localized: "Lancement à l'ouverture de session"), error) }
    }
    @objc private func requestPaste() { Paster.requestTrust() }
    @objc private func importHistory() {
        panel.show()
        Task { await model.importHistory() }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Le raccourci choisi ; sans choix (premier lancement), le premier libre, sans alerte.
    private func registerInitialHotKey() {
        if let stored = UserDefaults.standard.string(forKey: "hotkey") {
            registerHotKey(id: stored)
            return
        }
        for combo in HotKey.presets where (try? hotKey.register(combo)) != nil {
            UserDefaults.standard.set(combo.id, forKey: "hotkey")
            return
        }
    }

    private func registerHotKey(id: String) {
        guard let combo = HotKey.presets.first(where: { $0.id == id }) else { return }
        do {
            try hotKey.register(combo)
            UserDefaults.standard.set(combo.id, forKey: "hotkey")
        } catch { alert(String(localized: "Raccourci indisponible"), error) }
    }

    private func alert(_ title: String, _ error: Error) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = error.localizedDescription
        a.runModal()
    }

    private func fatalAlert(_ title: String, _ error: Error) -> Never {
        alert(title, error)
        exit(1)
    }
}
