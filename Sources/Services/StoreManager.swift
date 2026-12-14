import Combine
import Foundation
import StoreKit

/// Real StoreKit 2 in-app purchase handling for the single Pro unlock.
///
/// SlimClip Pro is one non-consumable, one-time purchase (`$0.99` in the US
/// storefront). There is no subscription, so there is nothing to renew or cancel.
/// Works both with the bundled `SlimClip.storekit` test configuration and with the
/// live App Store product once it is created in App Store Connect.
@MainActor
final class StoreManager: ObservableObject {
    enum ProductID {
        static let lifetime = "com.qgg.slimclip.pro.lifetime"
        static let all: [String] = [lifetime]
    }

    @Published private(set) var products: [Product] = []
    @Published private(set) var purchasedProductIDs: Set<String> = []
    @Published private(set) var isLoadingProducts = false
    @Published private(set) var isPurchasing = false
    /// Non-nil while a user-facing purchase message should be shown.
    @Published var alertMessage: String?

    private var updatesTask: Task<Void, Never>?

    init() {
        updatesTask = Task { [weak self] in
            guard let self else { return }
            await self.observeTransactionUpdates()
        }
    }

    var isPro: Bool {
        purchasedProductIDs.contains(ProductID.lifetime)
    }

    /// Kept as a named alias so existing views can ask who owns the unlock.
    var isLifetimeOwner: Bool {
        isPro
    }

    func product(id: String) -> Product? {
        products.first { $0.id == id }
    }

    /// Shown before App Store Connect returns the real localised price.
    var lifetimePriceText: String {
        product(id: ProductID.lifetime)?.displayPrice ?? "$0.99"
    }

    func loadProducts() async {
        guard products.isEmpty, !isLoadingProducts else { return }
        isLoadingProducts = true
        defer { isLoadingProducts = false }
        do {
            let loaded = try await Product.products(for: ProductID.all)
            products = loaded
        } catch {
            alertMessage = L10n.t("Products couldn't be loaded. Check your connection and try again.")
        }
    }

    @discardableResult
    func purchase(productID: String) async -> Bool {
        guard let product = product(id: productID) else {
            alertMessage = L10n.t("This unlock isn't available right now. Please try again in a moment.")
            return false
        }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try verified(verification)
                await transaction.finish()
                await refreshEntitlements()
                return true
            case .userCancelled:
                return false
            case .pending:
                alertMessage = L10n.t("Your purchase is waiting for approval. Pro unlocks as soon as it's approved.")
                return false
            @unknown default:
                return false
            }
        } catch {
            alertMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func restore() async -> Bool {
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            try await AppStore.sync()
        } catch {
            alertMessage = L10n.f("Restore failed: %@", error.localizedDescription)
            return false
        }
        await refreshEntitlements()
        if !isPro {
            alertMessage = L10n.t("No previous purchase was found on this Apple Account.")
        }
        return isPro
    }

    func refreshEntitlements() async {
        var identifiers = Set<String>()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard transaction.revocationDate == nil else { continue }
            if transaction.expirationDate.map({ $0 > Date() }) ?? true {
                identifiers.insert(transaction.productID)
            }
        }
        purchasedProductIDs = identifiers
    }

    private func observeTransactionUpdates() async {
        for await result in Transaction.updates {
            guard case .verified(let transaction) = result else { continue }
            await transaction.finish()
            await refreshEntitlements()
        }
    }

    private func verified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let value):
            return value
        case .unverified(_, let error):
            throw error
        }
    }
}
