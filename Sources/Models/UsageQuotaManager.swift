import Combine
import Foundation

/// Daily free allowance: 2 runs per calendar day, reset at local midnight.
/// Pro users are unlimited and never consume the free allowance.
@MainActor
final class UsageQuotaManager: ObservableObject {
    static let dailyFreeLimit = 2

    @Published private(set) var usedToday: Int = 0
    @Published private(set) var dayKey: String = ""

    private let defaults: UserDefaults
    private static let usedKey = "slimclip.quota.used"
    private static let dayKeyKey = "slimclip.quota.day"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.usedToday = defaults.integer(forKey: Self.usedKey)
        self.dayKey = defaults.string(forKey: Self.dayKeyKey) ?? ""
        rollOverIfNeeded()
    }

    var freeRemaining: Int {
        max(0, Self.dailyFreeLimit - usedToday)
    }

    func remaining(isPro: Bool) -> Int {
        isPro ? Int.max : freeRemaining
    }

    func remainingText(isPro: Bool) -> String {
        isPro ? L10n.t("Unlimited") : L10n.f("%ld of %ld left today", freeRemaining, Self.dailyFreeLimit)
    }

    func canProcess(isPro: Bool) -> Bool {
        rollOverIfNeeded()
        return isPro || freeRemaining > 0
    }

    /// Reserves one run. Returns false when the daily allowance is used up.
    @discardableResult
    func consume(isPro: Bool) -> Bool {
        rollOverIfNeeded()
        guard canProcess(isPro: isPro) else { return false }
        if !isPro {
            usedToday += 1
            persist()
        }
        return true
    }

    /// Gives a reserved run back when processing fails before producing output.
    func refund(isPro: Bool) {
        guard !isPro, usedToday > 0 else { return }
        usedToday -= 1
        persist()
    }

    private func rollOverIfNeeded() {
        let today = Self.dayFormatter.string(from: Date())
        guard dayKey != today else { return }
        dayKey = today
        usedToday = 0
        persist()
    }

    private func persist() {
        defaults.set(usedToday, forKey: Self.usedKey)
        defaults.set(dayKey, forKey: Self.dayKeyKey)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
