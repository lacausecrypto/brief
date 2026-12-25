import AppKit
import SwiftUI
import WidgetKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static var shared: AppDelegate?

    private let model = UsageModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var widgetDemo: WidgetDemoWindow?
    private var popoverDemo: PopoverDemoWindow?
    private var analysis: AnalysisWindowController?
    private let setup = UsageSetupModel()
    private var setupWindow: SetupWindow!
    private var todayCost: Double?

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
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--usage") { runDaily(args: args, index: i) }
        if let i = args.firstIndex(of: "--setup"), i + 1 < args.count {
            Task { await runSetupCommand(args[i + 1]) }
            return
        }
        setupWindow = SetupWindow(title: String(localized: "Configurer Usage Claude")) { [setup] in UsageSetupView(model: setup) }
        setupWindow.onShow = { [setup] in setup.appear() }
        setupWindow.onClose = { [setup] in setup.disappear() }
        setup.onFinish = { [weak self] in self?.setupWindow.close() }
        setup.onQuotaChanged = { [weak self] in
            guard let self else { return }
            Task { await self.model.scan() }
        }
        if let demo = UsageSetupDemo.fromArguments() {
            demo.apply(to: setup)
            setupWindow.show(at: demo.origin, demo: true)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                guard let window = self.setupWindow.window else { fatalError("--demo-setup : fenêtre non créée") }
                let f = window.frame
                let h = NSScreen.screens[0].frame.height
                print("USAGE_WINDOW_ID=\(window.windowNumber)")
                print("USAGE_RECT=\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),\(Int(f.height))")
                fflush(stdout)
            }
            return
        }
        if let i = args.firstIndex(of: "--demo-widget") {
            // Rend une taille du widget dans une fenêtre de verre, pour les captures.
            func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
            let family: WidgetFamily = switch i + 1 < args.count ? args[i + 1] : "" {
            case "small": .systemSmall
            case "medium": .systemMedium
            case "xl": .systemExtraLarge
            default: .systemLarge
            }
            let period: UsagePeriod = switch value("--period") { case "day": .day; case "month": .month; case "quarter": .quarter; case "half": .half; default: .week }
            let at = value("--at")?.split(separator: ",").compactMap { Double($0) } ?? [200, 200]
            widgetDemo = WidgetDemoWindow(family: family, period: period, origin: CGPoint(x: at[0], y: at[1]))
            return
        }

        if args.contains("--demo-popover") {
            func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
            model.persists = false
            model.period = switch value("--period") { case "day": .day; case "month": .month; case "quarter": .quarter; case "half": .half; default: .week }
            if let p = value("--project") { model.filter.project = p }
            if let b = value("--budget") { model.monthlyBudget = Double(b) }
            model.refresh()
            let at = value("--at")?.split(separator: ",").compactMap { Double($0) } ?? [120, 80]
            popoverDemo = PopoverDemoWindow(model: model, origin: CGPoint(x: at[0], y: at[1]))
            return
        }

        if let i = args.firstIndex(of: "--demo-analysis") {
            // Fenêtre Analyse sur les vraies données, sans barre des menus ni écriture des réglages partagés.
            func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
            model.persists = false
            model.period = switch value("--period") { case "day": .day; case "month": .month; case "quarter": .quarter; case "half": .half; default: .week }
            model.tab = switch i + 1 < args.count ? args[i + 1] : "" {
            case "forecast": .forecast
            case "sessions": .sessions
            case "cache": .cache
            case "projects": .projects
            case "quota": .quota
            default: .overview
            }
            if let p = value("--project") { model.filter.project = p }
            if let b = value("--budget") { model.monthlyBudget = Double(b) }
            model.showsAllProjects = args.contains("--all-projects")
            // Survol injecté pour les captures : `--hover <graphe>,<secondes depuis 1970>`.
            if let h = value("--hover")?.split(separator: ","), h.count == 2, let t = Double(h[1]) {
                model.activeChart = String(h[0])
                model.hoverDate = Date(timeIntervalSince1970: t)
            }
            if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
            // Temps d'ouverture (critère < 200 ms) : rapport + fenêtre + premier rendu complet, synchrones.
            let t0 = Date.now
            model.refresh()
            let at = value("--at")?.split(separator: ",").compactMap { Double($0) } ?? [120, 80]
            openAnalysis(at: CGPoint(x: at[0], y: at[1]))
            analysis?.window.displayIfNeeded()
            print(String(format: "USAGE_OPEN=%.0fms", Date.now.timeIntervalSince(t0) * 1000))
            analysis?.window.level = .floating // capture : rien ne passe devant
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                guard let f = self.analysis?.window.frame else { return }
                let h = NSScreen.screens[0].frame.height
                print("USAGE_RECT=\(Int(f.minX)),\(Int(h - f.maxY)),\(Int(f.width)),\(Int(f.height))")
                fflush(stdout)
            }
            return
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "Usage Claude")
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        let host = NSHostingController(rootView: UsageRootView(model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        model.onReport = { [weak self] r in
            self?.todayCost = r.todayCost
            self?.updateStatusTitle()
        }
        model.onAlertLevel = { [weak self] _ in self?.updateStatusTitle() }
        model.onOpenAnalysis = { [weak self] in
            self?.popover.performClose(nil)
            self?.openAnalysis()
        }

        // Scan au lancement puis toutes les 5 min ; chaque scan recharge le widget, et relève le quota
        // s'il date de plus d'une heure.
        Task { @MainActor in
            while !Task.isCancelled {
                await self.model.scan(quota: .whenStale)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        launchSetup()
    }

    /// Premier lancement : assistant. Installé avant lui : rien à montrer, sauf une app à sortir de l'image disque.
    private func launchSetup() {
        let defaults = UserDefaults.standard
        let needsMove = AppLocation.check(Bundle.main.bundleURL) == .needsMove
        if !defaults.bool(forKey: "didFirstLaunch") {
            defaults.set(true, forKey: "didFirstLaunch")
            defaults.set(false, forKey: "setup.completed")
            defaults.set(true, forKey: "setup.pendingLoginItem")
        } else if defaults.object(forKey: "setup.completed") == nil {
            defaults.set(!needsMove, forKey: "setup.completed")
        }
        // Depuis une image disque, l'ouverture à la session pointerait vers un volume qui va disparaître :
        // elle attend la copie dans Applications (la relance repasse ici).
        if defaults.bool(forKey: "setup.pendingLoginItem"), !needsMove {
            defaults.removeObject(forKey: "setup.pendingLoginItem")
            do { try LoginItem.set(true) } catch { model.flash(String(localized: "Ouverture à la connexion : \(error.localizedDescription)")) }
        }
        if !defaults.bool(forKey: "setup.completed") || needsMove { setupWindow.show() }
    }

    // widget → usageclaude://open (popover) ; usageclaude://analyse (fenêtre)
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == UsageShared.urlScheme {
            if url.host() == "analyse" { openAnalysis() } else { showPopover() }
        }
    }

    private func openAnalysis(at origin: CGPoint? = nil) {
        if analysis == nil { analysis = AnalysisWindowController(model: model) }
        if model.report == nil { model.syncFromWidget() }
        analysis!.show(at: origin)
    }

    // MARK: Barre des menus

    /// Coût du jour, en jaune ou en rouge quand un dépassement est possible ou projeté (alertes activées).
    private func updateStatusTitle() {
        guard let button = statusItem?.button, let todayCost else { return }
        let text = Fmt.money(todayCost)
        let color: NSColor? = switch model.alertLevel {
        case .normal: nil
        case .warning: NSColor(UsagePalette.warning)
        case .critical: NSColor(UsagePalette.critical)
        }
        if let color {
            button.attributedTitle = NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: NSFont.menuBarFont(ofSize: 0)])
        } else {
            button.title = text
        }
        let titles = model.alerts.map(\.title).filter { !$0.isEmpty }
        button.toolTip = titles.isEmpty
            ? (color == nil ? nil : String(localized: "Dépassement possible : voir Analyse › Prévision"))
            : titles.joined(separator: "\n")
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(item(String(localized: "Analyse complète"), #selector(openAnalysisMenu)))
            menu.addItem(item(String(localized: "Rafraîchir maintenant"), #selector(rescan)))
            let login = item(String(localized: "Lancer à l'ouverture de session"), #selector(toggleLogin))
            login.state = LoginItem.isEnabled ? .on : .off
            menu.addItem(login)
            menu.addItem(item(String(localized: "Assistant de configuration…"), #selector(openSetup)))
            menu.addItem(.separator())
            menu.addItem(item(String(localized: "Quitter Usage Claude"), #selector(quit), key: "q"))
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }
        model.syncFromWidget()
        NSApp.activate()
        if !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        popover.contentViewController?.view.window?.makeKey()
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func rescan() { Task { await model.scan(quota: .always) } }
    @objc private func openAnalysisMenu() { openAnalysis() }
    @objc private func toggleLogin() {
        do { try LoginItem.set(!LoginItem.isEnabled) } catch {
            let a = NSAlert()
            a.messageText = String(localized: "Lancement à l'ouverture de session")
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func openSetup() { setupWindow.show() }

    /// `--setup check|quota-on|quota-off|move` : l'assistant sans fenêtre. `quota-*` écrit dans la config de
    /// Claude Code : à lancer avec `CLAUDE_CONFIG_DIR` pour ne pas toucher à la vraie.
    private func runSetupCommand(_ action: String) async -> Never {
        let paths = QuotaStatusline.Paths.current
        do {
            switch action {
            case "check":
                var line = "USAGE_SETUP location=\(AppLocation.check(Bundle.main.bundleURL) == .ok ? "ok" : "move")"
                line += " transcripts=\(UsageSetupModel.hasTranscripts()) quota=\(try QuotaStatusline.feed(paths))"
                line += " cache=\(UsageScanner.QuotaSource.claudeCache(AppIdentity.claudeGlobalConfig).read() != nil)"
                do {
                    line += " widgets=\(try await DesktopWidgets.count(kind: UsageSettings.widgetKind))"
                } catch { line += " widgets=\"\(error.localizedDescription)\"" }
                line += " hiddenOnDesktop=\(DesktopWidgets.hiddenOnDesktop)"
                print(line)
            case "quota-on":
                try QuotaStatusline.install(paths)
                print("USAGE_SETUP quota=\(try QuotaStatusline.feed(paths)) script=\(paths.script.path)")
            case "quota-off":
                try QuotaStatusline.remove(paths)
                print("USAGE_SETUP quota=\(try QuotaStatusline.feed(paths))")
            case "move":
                print("USAGE_SETUP moved=\(try await AppMover.move(Bundle.main.bundleURL, to: SetupPaths.applications).path)")
            default:
                FileHandle.standardError.write(Data("Usage : --setup check|quota-on|quota-off|move\n".utf8))
                exit(2)
            }
            fflush(stdout)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("USAGE_SETUP_ERROR \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    // MARK: CLI

    /// `--usage [jours] [--human]` : scan incrémental puis coût par jour local, comparable à `ccusage claude daily`.
    private func runDaily(args: [String], index i: Int) -> Never {
        do {
            let store = try UsageStore.openDefault()
            let s = try UsageScanner.scan(store: store)
            print(String(format: "USAGE_SCAN files=%d read=%d bytes=%lld calls=%d dup=%d %.2fs",
                         s.files, s.filesRead, s.bytes, s.calls, s.duplicates, s.seconds))
            // Temps de calcul du rapport (fenêtre Analyse) : la plus longue période, avec et sans filtre.
            let t0 = Date.now
            let half = try store.report(period: .half, scope: .all)
            let t1 = Date.now
            _ = try store.report(period: .month, scope: .all, filter: UsageFilter(project: half.projects.first?.name))
            print(String(format: "USAGE_REPORT 180j=%.0fms 30j+filtre=%.0fms sessions=%d",
                         t1.timeIntervalSince(t0) * 1000, Date.now.timeIntervalSince(t1) * 1000, half.allSessions.count))
            let days = i + 1 < args.count ? Int(args[i + 1]) ?? 10 : 10
            let since = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Calendar.current.startOfDay(for: .now))!
            for d in try store.daily(since: since, scope: args.contains("--human") ? .human : .all) {
                print(String(format: "%@ %10.3f %14lld", d.day, d.cost, d.tokens))
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("Usage impossible : \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
