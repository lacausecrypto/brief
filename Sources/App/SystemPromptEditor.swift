import AppKit
import SwiftUI

/// Fenêtre « Prompt système… » : édite les instructions de la langue de l'app.
@MainActor
final class SystemPromptWindow {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
                             styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = String(localized: "Prompt système")
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 480, height: 360)
            w.center()
            window = w
        }
        // Vue neuve à chaque ouverture : un brouillon fermé sans enregistrer ne revient pas.
        guard let window else { return }
        window.contentView = NSHostingView(rootView: SystemPromptEditor { [weak window] in window?.close() })
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

struct SystemPromptEditor: View {
    let close: () -> Void
    private let language = PromptLanguage.current
    @State private var draft = ""
    @State private var saved = ""

    private var isDefault: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines) == SystemPrompt.defaultInstructions(language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Prompt système").font(.system(size: 15, weight: .semibold))
                Text(verbatim: language == .fr ? "Français" : "English")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.quaternary, in: .capsule)
                Spacer()
                if !isDefault { Text("Personnalisé").font(.system(size: 11)).foregroundStyle(Theme.accent) }
            }
            Text("Le format de sortie (prompt, critères, questions) et jusqu'à 3 favoris comme exemples sont ajoutés automatiquement. La version de chaque langue s'édite quand l'app est dans cette langue.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $draft)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: Theme.inner))

            HStack {
                Button("Rétablir le défaut") { draft = SystemPrompt.defaultInstructions(language) }
                    .disabled(isDefault)
                Spacer()
                Button("Annuler") { draft = saved; close() }
                    .keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    SystemPrompt.setInstructions(draft, language)
                    saved = SystemPrompt.instructions(language)
                    draft = saved
                    close()
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines) == saved)
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 16).padding(.top, 34)
        .frame(minWidth: 480, minHeight: 360)
        .onAppear {
            saved = SystemPrompt.instructions(language)
            draft = saved
        }
    }
}
