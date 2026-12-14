import SwiftUI
import UIKit

enum SCTheme {
    /// Mint — the primary brand colour.
    static let accent = Color(red: 0.13, green: 0.78, blue: 0.63)
    /// Cyan-blue — the second stop of the brand gradient.
    static let accentDeep = Color(red: 0.05, green: 0.62, blue: 0.86)
    static let ink = Color(red: 0.07, green: 0.09, blue: 0.13)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let hairline = Color(uiColor: .separator)

    static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [accent, accentDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
