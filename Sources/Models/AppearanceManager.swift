import Combine
import Foundation
import SwiftUI

/// SlimClip's day / night choice: followed from iOS, or pinned by hand.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L10n.t("Follow system")
        case .light: return L10n.t("Day")
        case .dark: return L10n.t("Night")
        }
    }

    var shortTitle: String {
        switch self {
        case .system: return L10n.t("Auto")
        case .light: return L10n.t("Day")
        case .dark: return L10n.t("Night")
        }
    }

    var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    /// nil means "let iOS decide".
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// What the sun / moon button in the top bar switches to, given what is on screen now.
    func toggled(from resolved: ColorScheme) -> AppearanceMode {
        switch self {
        case .light: return .dark
        case .dark: return .light
        case .system: return resolved == .dark ? .light : .dark
        }
    }

    /// The icon the button shows: the thing it will switch to.
    func buttonIcon(resolved: ColorScheme) -> String {
        let goingDark = toggled(from: resolved) == .dark
        return goingDark ? "moon.stars.fill" : "sun.max.fill"
    }
}

/// Persists the day / night choice and hands it to the whole app through
/// `.preferredColorScheme`, so every screen, sheet and alert follows it at once.
@MainActor
final class AppearanceManager: ObservableObject {
    @Published private(set) var mode: AppearanceMode

    private let defaults: UserDefaults
    private static let modeKey = "slimclip.appearance.mode"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.string(forKey: Self.modeKey) ?? ""
        self.mode = AppearanceMode(rawValue: stored) ?? .system
    }

    var colorScheme: ColorScheme? { mode.colorScheme }

    func set(_ mode: AppearanceMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        defaults.set(mode.rawValue, forKey: Self.modeKey)
    }

    /// One tap on the top-bar button flips between day and night.
    func toggle(resolved: ColorScheme) {
        set(self.mode.toggled(from: resolved))
    }
}
