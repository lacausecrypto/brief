import AppKit

/// Une app de barre des menus n'a pas de menu principal : sans menu Édition, ⌘V, ⌘C, ⌘X, ⌘A et ⌘Z
/// n'atteignent jamais le champ de texte. Ce menu reste invisible (`LSUIElement`) mais route les raccourcis.
enum EditMenu {
    @MainActor
    static func install() {
        let edit = NSMenu(title: String(localized: "Édition"))
        func add(_ title: String, _ action: String, _ key: String, _ mods: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: Selector(action), keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            edit.addItem(item)
        }
        add(String(localized: "menu.undo", defaultValue: "Annuler", comment: "Menu Édition : annuler la dernière action (≠ bouton Annuler)"), "undo:", "z")
        add(String(localized: "Rétablir"), "redo:", "z", [.command, .shift])
        edit.addItem(.separator())
        add(String(localized: "Couper"), "cut:", "x")
        add(String(localized: "Copier"), "copy:", "c")
        add(String(localized: "Coller"), "paste:", "v")
        add(String(localized: "Tout sélectionner"), "selectAll:", "a")

        let main = NSMenu()
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(NSMenuItem()) // emplacement du menu de l'app, attendu en premier par AppKit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}
