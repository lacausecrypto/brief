import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Raccourci global via Carbon (`RegisterEventHotKey`) : sans dépendance ni permission.
@MainActor
final class HotKey {
    struct Combo: Equatable {
        let id: String
        let label: String
        let keyCode: UInt32
        let modifiers: UInt32
    }

    static let presets: [Combo] = {
        let space = String(localized: "Espace", comment: "Touche espace, après les symboles de modificateurs (⌃⌥)")
        return [
            Combo(id: "ctrl-opt-space", label: "⌃⌥" + space, keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
            Combo(id: "opt-space", label: "⌥" + space, keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)),
            Combo(id: "shift-cmd-space", label: "⇧⌘" + space, keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey | cmdKey)),
            Combo(id: "ctrl-space", label: "⌃" + space, keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey)),
        ]
    }()

    private(set) var combo: Combo?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ combo: Combo) throws {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        let id = EventHotKeyID(signature: OSType(0x4252_4946), id: 1) // 'BRIF'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { throw HotKeyError(label: combo.label, status: status) }
        self.combo = combo
    }
}

struct HotKeyError: LocalizedError {
    let label: String
    let status: OSStatus
    var errorDescription: String? { String(localized: "Le raccourci \(label) est déjà pris par une autre app (OSStatus \(status)).") }
}

/// Colle dans l'app qui était au premier plan : ⌘V synthétique, permission Accessibilité requise.
enum Paster {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Ouvre la demande système d'autorisation (une seule fois par réglage).
    static func requestTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func paste(into app: NSRunningApplication?) {
        app?.activate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            let source = CGEventSource(stateID: .combinedSessionState)
            let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
            let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
