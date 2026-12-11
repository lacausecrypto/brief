import AppKit
import SwiftUI
import WidgetKit

/// Rend une taille du widget Usage dans une fenêtre de verre, avec les vraies données : sert aux captures
/// du widget (le bureau, lui, ne se capture pas sans y poser le widget à la main).
@MainActor
final class WidgetDemoWindow {
    private let window: NSPanel

    static func size(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .systemSmall: CGSize(width: 170, height: 170)
        case .systemMedium: CGSize(width: 364, height: 170)
        case .systemLarge: CGSize(width: 364, height: 382)
        default: CGSize(width: 768, height: 382)
        }
    }

    init(family: WidgetFamily, period: UsagePeriod, origin: CGPoint) {
        let report: UsageReport
        do {
            report = try UsageStore.openDefault().report(period: period, scope: .all)
        } catch {
            FileHandle.standardError.write(Data("Usage illisible : \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        let size = Self.size(family)
        // Apparence claire pour toute l'app, avant le premier rendu : la poser sur la fenêtre après coup laisse des restes sombres.
        if CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        let margin = Theme.margin
        let root = UsageWidgetContent(report: report, family: family)
            .padding(14)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(.rect(cornerRadius: 22))
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .padding(margin)
        window = NSPanel(contentRect: NSRect(origin: .zero, size: CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.contentView = NSHostingView(rootView: root)
        let screenH = NSScreen.screens[0].frame.height
        window.setFrameTopLeftPoint(CGPoint(x: origin.x, y: screenH - origin.y))
        window.orderFrontRegardless()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let f = self.window.frame
            print("USAGE_RECT=\(Int(f.minX)),\(Int(screenH - f.maxY)),\(Int(f.width)),\(Int(f.height))")
            fflush(stdout)
        }
    }
}

/// `--demo-popover [--period …] [--project …] [--at x,y] [--light]` : le contenu du popover de la barre des menus
/// dans une fenêtre de verre, sur les vraies données, pour les captures.
@MainActor
final class PopoverDemoWindow {
    private let window: NSPanel

    init(model: UsageModel, origin: CGPoint) {
        // Apparence claire pour toute l'app, avant le premier rendu : la poser sur la fenêtre après coup laisse des restes sombres.
        if CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        let margin = Theme.margin
        let root = UsageRootView(model: model)
            .glassEffect(.regular, in: .rect(cornerRadius: Theme.radius))
            .padding(margin)
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        window = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.contentView = host
        let screenH = NSScreen.screens[0].frame.height
        window.setFrameTopLeftPoint(CGPoint(x: origin.x, y: screenH - origin.y))
        window.orderFrontRegardless()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let f = self.window.frame
            print("USAGE_RECT=\(Int(f.minX)),\(Int(screenH - f.maxY)),\(Int(f.width)),\(Int(f.height))")
            fflush(stdout)
        }
    }
}
