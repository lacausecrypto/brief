import AppKit
import SwiftUI
import WidgetKit

/// Rend une taille du widget Brief dans une fenêtre de verre, avec la vraie bibliothèque (ou `$BRIEF_DATA_DIR`) :
/// sert aux captures du widget, comme `--demo-widget` d'Usage Claude.
@MainActor
final class WidgetDemoWindow {
    private let window: NSPanel

    static func size(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .systemSmall: CGSize(width: 170, height: 170)
        case .systemMedium: CGSize(width: 364, height: 170)
        default: CGSize(width: 364, height: 382)
        }
    }

    /// `--demo-widget small|medium|large [--at x,y]`
    static func fromArguments() -> (family: WidgetFamily, origin: CGPoint)? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-widget") else { return nil }
        let family: WidgetFamily = switch i + 1 < args.count ? args[i + 1] : "" {
        case "small": .systemSmall
        case "medium": .systemMedium
        default: .systemLarge
        }
        let at = args.firstIndex(of: "--at").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }?
            .split(separator: ",").compactMap { Double($0) } ?? [200, 200]
        return (family, CGPoint(x: at[0], y: at[1]))
    }

    init(family: WidgetFamily, origin: CGPoint) {
        let size = Self.size(family)
        // Apparence claire pour toute l'app, avant le premier rendu : la poser sur la fenêtre après coup laisse des restes sombres.
        if CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        let margin = Theme.margin
        let root = BriefWidgetContent(entry: BriefEntry.load(), family: family)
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
            print("BRIEF_RECT=\(Int(f.minX)),\(Int(screenH - f.maxY)),\(Int(f.width)),\(Int(f.height))")
            fflush(stdout)
        }
    }
}
