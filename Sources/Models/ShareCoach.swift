import Combine
import Foundation

/// Decides when the app may *suggest* sharing — never to unlock anything, only after the
/// user already got value out of it.
///
/// Rules, on purpose:
/// - nothing is ever gated behind a share;
/// - the suggestion appears once, after the first successful save to the photo library;
/// - it is a quiet inline card with "Share" and "Maybe later", not a modal;
/// - once answered (either way) it never comes back.
@MainActor
final class ShareCoach: ObservableObject {
    @Published private(set) var didSaveOnce: Bool
    @Published private(set) var promptAnswered: Bool
    @Published private(set) var sharedCount: Int

    private let defaults: UserDefaults
    private static let savedKey = "slimclip.share.savedOnce"
    private static let answeredKey = "slimclip.share.promptAnswered"
    private static let countKey = "slimclip.share.count"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.didSaveOnce = defaults.bool(forKey: Self.savedKey)
        self.promptAnswered = defaults.bool(forKey: Self.answeredKey)
        self.sharedCount = defaults.integer(forKey: Self.countKey)
    }

    /// True once the user has saved a finished file and has not answered the suggestion.
    var shouldOfferShare: Bool {
        didSaveOnce && !promptAnswered
    }

    /// Called after a real save to the photo library succeeded (never before).
    func noteSaveSucceeded() {
        guard !didSaveOnce else { return }
        didSaveOnce = true
        defaults.set(true, forKey: Self.savedKey)
    }

    func noteShared() {
        sharedCount += 1
        promptAnswered = true
        defaults.set(sharedCount, forKey: Self.countKey)
        defaults.set(true, forKey: Self.answeredKey)
    }

    func dismissPrompt() {
        promptAnswered = true
        defaults.set(true, forKey: Self.answeredKey)
    }
}
