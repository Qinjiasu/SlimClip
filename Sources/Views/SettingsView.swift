import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @Environment(\.dismiss) private var dismiss

    @State private var cacheBytes: Int64 = 0
    @State private var showPaywall = false
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    proCard
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                }

                Section("Purchases") {
                    if !store.isPro {
                        Button {
                            showPaywall = true
                        } label: {
                            Label("Unlock Pro · \(store.lifetimePriceText) once", systemImage: "bolt.fill")
                        }
                    }
                    Button {
                        Task { _ = await store.restore() }
                    } label: {
                        Label("Restore Purchases", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isPurchasing)
                }

                Section("Storage") {
                    HStack {
                        Label("Temporary files", systemImage: "internaldrive")
                        Spacer()
                        Text(FileStore.formatted(cacheBytes))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("Clear temporary files", systemImage: "trash")
                    }
                }

                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersion)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Link(destination: AppLinks.privacyPolicy) {
                        Label("Privacy Policy", systemImage: "hand.raised.fill")
                    }
                    Link(destination: AppLinks.support) {
                        Label("Support", systemImage: "questionmark.circle")
                    }
                    Link(destination: AppLinks.terms) {
                        Label("Terms of Use", systemImage: "doc.text")
                    }
                    Link(destination: AppLinks.supportEmail) {
                        Label("Email support", systemImage: "envelope")
                    }
                }

                Section("Follow") {
                    Link(destination: AppLinks.xProfile) {
                        HStack {
                            Label("Follow \(AppLinks.xHandle) on X", systemImage: "at")
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Text("New tools and updates are announced on X. SlimClip has no account and no newsletter, so this is the only place to reach us besides email.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("SlimClip has no account, no server and no analytics. Photos and videos are read, processed and written on this iPhone only. Temporary copies are removed when you clear them or when iOS reclaims space.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(SCTheme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear { cacheBytes = FileStore.totalSize() }
            .confirmationDialog(
                "Clear temporary files?",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear", role: .destructive) {
                    FileStore.clear()
                    cacheBytes = FileStore.totalSize()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("This only removes copies SlimClip made while processing. Your photo library is untouched.")
            }
            .alert("Purchase", isPresented: Binding(
                get: { store.alertMessage != nil },
                set: { newValue in if !newValue { store.alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) { store.alertMessage = nil }
            } message: {
                Text(store.alertMessage ?? "")
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
    }

    private var proCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(SCTheme.brandGradient)
                    .frame(width: 46, height: 46)
                Image(systemName: store.isPro ? "checkmark" : "sparkles")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(store.isPro ? "SlimClip Pro" : "Free plan")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(store.isPro
                     ? "Lifetime unlocked"
                     : "\(quota.freeRemaining) of \(UsageQuotaManager.dailyFreeLimit) runs left today")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if !store.isPro {
                Button {
                    showPaywall = true
                } label: {
                    Text("Unlock")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(SCTheme.brandGradient))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(SCTheme.card)
        )
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
