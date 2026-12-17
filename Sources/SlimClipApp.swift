import SwiftUI

@main
struct SlimClipApp: App {
    @StateObject private var store = StoreManager()
    @StateObject private var quota = UsageQuotaManager()
    @StateObject private var appearance = AppearanceManager()
    @StateObject private var shareCoach = ShareCoach()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(quota)
                .environmentObject(appearance)
                .environmentObject(shareCoach)
                .tint(SCTheme.accent)
                // Day / night is one global switch: every screen, sheet and alert
                // follows it, and "Follow system" hands control back to iOS.
                .preferredColorScheme(appearance.colorScheme)
                .task {
                    await store.refreshEntitlements()
                    await store.loadProducts()
                }
        }
    }
}
