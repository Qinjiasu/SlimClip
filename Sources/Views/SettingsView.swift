import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @EnvironmentObject private var appearance: AppearanceManager
    @EnvironmentObject private var shareCoach: ShareCoach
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

                Section(L10n.t("Appearance")) {
                    Picker(selection: Binding(
                        get: { appearance.mode },
                        set: { appearance.set($0) }
                    )) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.shortTitle).tag(mode)
                        }
                    } label: {
                        Label(L10n.t("Theme"), systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.segmented)

                    Text(L10n.t("The sun / moon button on the main screen flips day and night in one tap. “Auto” follows iOS."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section(L10n.t("Purchases")) {
                    if !store.isPro {
                        Button {
                            showPaywall = true
                        } label: {
                            Label(L10n.f("Unlock Pro · %@ once", store.lifetimePriceText), systemImage: "bolt.fill")
                        }
                    }
                    Button {
                        Task { _ = await store.restore() }
                    } label: {
                        Label(L10n.t("Restore Purchases"), systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isPurchasing)
                }

                Section(L10n.t("Storage")) {
                    HStack {
                        Label(L10n.t("Temporary files"), systemImage: "internaldrive")
                        Spacer()
                        Text(FileStore.formatted(cacheBytes))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label(L10n.t("Clear temporary files"), systemImage: "trash")
                    }
                }

                Section(L10n.t("About")) {
                    HStack {
                        Text(L10n.t("Version"))
                        Spacer()
                        Text(appVersion)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Link(destination: AppLinks.privacyPolicy) {
                        Label(L10n.t("Privacy Policy"), systemImage: "hand.raised.fill")
                    }
                    Link(destination: AppLinks.support) {
                        Label(L10n.t("Support"), systemImage: "questionmark.circle")
                    }
                    Link(destination: AppLinks.terms) {
                        Label(L10n.t("Terms of Use"), systemImage: "doc.text")
                    }
                    Link(destination: AppLinks.supportEmail) {
                        Label(L10n.t("Email support"), systemImage: "envelope")
                    }
                }

                Section(L10n.t("Follow")) {
                    ShareLink(
                        item: ShareText.appURL,
                        subject: Text(ShareText.appSubject),
                        message: Text(ShareText.appMessage)
                    ) {
                        HStack {
                            Label(L10n.t("Share SlimClip with a friend"), systemImage: "square.and.arrow.up.fill")
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .simultaneousGesture(TapGesture().onEnded { shareCoach.noteShared() })

                    Link(destination: AppLinks.xProfile) {
                        HStack {
                            Label(L10n.f("Follow %@ on X", AppLinks.xHandle), systemImage: "at")
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Text(L10n.t("New tools and updates are announced on X. SlimClip has no account and no newsletter, so this is the only place to reach us besides email."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text(L10n.t("SlimClip has no account, no server and no analytics. Photos and videos are read, processed and written on this iPhone only. Temporary copies are removed when you clear them or when iOS reclaims space."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(SCTheme.background.ignoresSafeArea())
            .navigationTitle(L10n.t("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.t("Done")) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear { cacheBytes = FileStore.totalSize() }
            .confirmationDialog(
                L10n.t("Clear temporary files?"),
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button(L10n.t("Clear"), role: .destructive) {
                    FileStore.clear()
                    cacheBytes = FileStore.totalSize()
                }
                Button(L10n.t("Cancel"), role: .cancel) { }
            } message: {
                Text(L10n.t("This only removes copies SlimClip made while processing. Your photo library is untouched."))
            }
            .alert(L10n.t("Purchase"), isPresented: Binding(
                get: { store.alertMessage != nil },
                set: { newValue in if !newValue { store.alertMessage = nil } }
            )) {
                Button(L10n.t("OK"), role: .cancel) { store.alertMessage = nil }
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
                Text(store.isPro ? L10n.t("SlimClip Pro") : L10n.t("Free plan"))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(store.isPro
                     ? L10n.t("Lifetime unlocked")
                     : L10n.f("%ld of %ld runs left today", quota.freeRemaining, UsageQuotaManager.dailyFreeLimit))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if !store.isPro {
                Button {
                    showPaywall = true
                } label: {
                    Text(L10n.t("Unlock"))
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
