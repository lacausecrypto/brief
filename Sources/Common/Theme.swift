import SwiftUI

enum Theme {
    static let accent = Color(red: 0x64 / 255, green: 0xD2 / 255, blue: 0xFF / 255)
    static let radius: CGFloat = 16
    static let inner: CGFloat = 12
    static let margin: CGFloat = 26 // marge transparente : l'ombre du verre n'est pas rognée
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
}
