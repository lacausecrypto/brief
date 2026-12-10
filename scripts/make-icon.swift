// swift scripts/make-icon.swift <out.png> [symbole] : icône 1024 px (verre sombre + symbole SF #64d2ff, « sparkles » par défaut).
import AppKit

let size = 1024.0
let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
    let inset = rect.insetBy(dx: 100, dy: 100)
    let squircle = NSBezierPath(roundedRect: inset, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(srgbRed: 0.07, green: 0.13, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.03, green: 0.05, blue: 0.08, alpha: 1)])!
        .draw(in: squircle, angle: -90)
    // Reflet de verre en haut, bord fin lumineux.
    NSGraphicsContext.current?.saveGraphicsState()
    squircle.addClip()
    NSGradient(colors: [NSColor(white: 1, alpha: 0.16), NSColor(white: 1, alpha: 0)])!
        .draw(in: NSRect(x: inset.minX, y: inset.midY, width: inset.width, height: inset.height / 2), angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.18).setStroke()
    squircle.lineWidth = 4
    squircle.stroke()
    let config = NSImage.SymbolConfiguration(pointSize: 440, weight: .semibold)
        .applying(.init(paletteColors: [NSColor(srgbRed: 0x64 / 255, green: 0xD2 / 255, blue: 1, alpha: 1)]))
    let symbol = NSImage(systemSymbolName: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "sparkles", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    let s = symbol.size
    symbol.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
    return true
}
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
