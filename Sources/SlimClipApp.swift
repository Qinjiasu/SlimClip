import SwiftUI

@main
struct SlimClipApp: App {
    @StateObject private var store = StoreManager()
    @StateObject private var quota = UsageQuotaManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(quota)
                .tint(SCTheme.accent)
                .task {
                    await store.refreshEntitlements()
                    await store.loadProducts()
                }
        }
    }
}
