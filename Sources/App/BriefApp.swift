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

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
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
        let args = CommandLine.arguments
        let cliMode = ["--import", "--optimize", "--demo", "--demo-prompt"].contains(where: args.contains)
        if !cliMode {
            // Les modes CLI tournent à côté de l'app installée : ni raccourci ni icône en double.
            registerHotKey(id: UserDefaults.standard.string(forKey: "hotkey") ?? HotKey.presets[0].id)
            buildStatusItem()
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
        if !UserDefaults.standard.bool(forKey: "didFirstLaunch") {
            UserDefaults.standard.set(true, forKey: "didFirstLaunch")
            do { try LoginItem.set(true) } catch { model.flash(String(localized: "Ouverture à la connexion : \(error.localizedDescription)")) }
            Task { await model.importHistory() }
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
