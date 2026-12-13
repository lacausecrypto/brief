import SwiftUI

enum Theme {
    /// Encre neutre : la couleur du texte (blanc en sombre, noir en clair). Aucune teinte d'accent dans les apps :
    /// états actifs, pastilles, coches, et `.tint` posé contrôle par contrôle (pas à la racine : il blanchirait
    /// les boutons `.glass` et la sélection de texte).
    static let ink = Color.primary
    static let radius: CGFloat = 16
    static let inner: CGFloat = 12
    static let margin: CGFloat = 26 // marge transparente : l'ombre du verre n'est pas rognée
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
}
