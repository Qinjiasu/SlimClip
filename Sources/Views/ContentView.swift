import SwiftUI

enum MainTab: Hashable {
    case compress
    case live
    case scrub
}

struct ContentView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager

    @State private var selection: MainTab = .compress
    @State private var showSettings = false
    @State private var showPaywall = false

    var body: some View {
        VStack(spacing: 0) {
            topBar

            TabView(selection: $selection) {
                VideoCompressView()
                    .tabItem {
                        Label("Compress", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .tag(MainTab.compress)

                LivePhotoView()
                    .tabItem {
                        Label("Live", systemImage: "livephoto")
                    }
                    .tag(MainTab.live)

                PrivacyScrubView()
                    .tabItem {
                        Label("Privacy", systemImage: "eye.slash")
                    }
                    .tag(MainTab.scrub)
            }
            .tint(SCTheme.accent)
        }
        .background(SCTheme.background.ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("SlimClip")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                Text("On-device media toolkit")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            quotaCapsule

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(SCTheme.card))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var quotaCapsule: some View {
        Button {
            if !store.isPro { showPaywall = true }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: store.isPro ? "bolt.fill" : "sparkles")
                    .font(.system(size: 10, weight: .bold))
                Text(store.isPro ? "PRO" : "\(quota.freeRemaining)/\(UsageQuotaManager.dailyFreeLimit)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(store.isPro ? Color.white : SCTheme.accent)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(store.isPro
                          ? AnyShapeStyle(SCTheme.brandGradient)
                          : AnyShapeStyle(SCTheme.accent.opacity(0.14)))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.isPro ? "Pro active" : "\(quota.freeRemaining) free runs left today")
    }
}
