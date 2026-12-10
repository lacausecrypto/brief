# ThinkingOrbsKit (copie)

Portage SwiftUI officiel de [`thinking-orbs`](https://libraries.dev/orbs.html), compilé dans la cible Brief (pas de dépendance SwiftPM).

- Source : github.com/Jakubantalik/Libraries.dev — `packages/thinking-orbs/ports/ios/ThinkingOrbsKit/Sources/ThinkingOrbsKit`
- SHA : `f8c0007c51eef4682a392f9b83a09c467b7b22ef` (paquet npm 0.3.2 ; spec générée depuis 0.3.1), copié le 2026-12-10
- Licence : MIT (`LICENSE`)
- Retiré : `Snapshot.swift` (harnais de captures pour les tests de parité)
- Audit : `Foundation` et `SwiftUI` seuls ; ni réseau, ni fichier, ni réglage. Un seul état global, le cache de presets (`nonisolated(unsafe)`), lu depuis `body` sur le thread principal.

Mettre à jour : relire `git diff f8c0007..<nouveau SHA> -- packages/thinking-orbs/ports/ios`, recopier les fichiers, mettre à jour ce SHA. Les fichiers restent tels quels pour que le diff amont s'applique.
