import SwiftUI

/// Paywall for the one-time SlimClip Pro unlock.
///
/// Pro is a single non-consumable (`com.qgg.slimclip.pro.lifetime`, `$0.99` in the
/// US storefront). No subscription, no renewal, no trial terms to explain.
struct PaywallView: View {
    @EnvironmentObject private var store: StoreManager
    @Environment(\.dismiss) private var dismiss

    private struct Feature: Identifiable {
        let id = UUID()
        let title: String
        let free: String
        let pro: String
    }

    private let features: [Feature] = [
        Feature(title: L10n.t("Runs per day"), free: "2", pro: L10n.t("Unlimited")),
        Feature(title: L10n.t("Video compression"), free: L10n.t("Yes"), pro: L10n.t("Yes")),
        Feature(title: L10n.t("Live Photo → GIF"), free: L10n.t("Yes"), pro: L10n.t("Yes")),
        Feature(title: L10n.t("Metadata scrub"), free: L10n.t("Yes"), pro: L10n.t("Yes")),
        Feature(title: L10n.t("Watermark erase"), free: L10n.t("Yes"), pro: L10n.t("Yes")),
        Feature(title: L10n.t("Day / night switch"), free: L10n.t("Yes"), pro: L10n.t("Yes")),
        Feature(title: L10n.t("Works offline"), free: L10n.t("Yes"), pro: L10n.t("Yes")),
        Feature(title: L10n.t("Account required"), free: L10n.t("No"), pro: L10n.t("No"))
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    hero
                    comparisonCard
                    unlockCard
                    ctaSection
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .background(SCTheme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.primary.opacity(0.07)))
                    }
                    .accessibilityLabel(L10n.t("Close"))
                }
            }
        }
        .onAppear {
            if store.isPro { dismiss() }
            Task { await store.loadProducts() }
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

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(SCTheme.brandGradient)
                    .frame(width: 84, height: 84)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
            }
            .shadow(color: SCTheme.accent.opacity(0.35), radius: 18, x: 0, y: 10)
            .padding(.top, 14)

            Text(L10n.t("SlimClip Pro"))
                .font(.system(size: 28, weight: .bold, design: .rounded))

            Text(L10n.t("Unlimited slimming, GIFs and clean photos.\nOne payment, yours for good."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Comparison

    private var comparisonCard: some View {
        PanelCard {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 11) {
                GridRow {
                    Text(L10n.t("What you get"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(L10n.t("Free"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Text(L10n.t("Pro"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(SCTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .center)
                }

                Divider()
                    .gridCellUnsizedAxes(.horizontal)
                    .gridCellColumns(3)

                ForEach(features) { feature in
                    GridRow {
                        Text(feature.title)
                            .font(.system(size: 14, weight: .medium))
                        Text(feature.free)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                        Text(feature.pro)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SCTheme.accent)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
        }
    }

    // MARK: Unlock

    private var unlockCard: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(SCTheme.brandGradient)
                    .frame(width: 46, height: 46)
                Image(systemName: "infinity")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.t("Lifetime unlock"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(L10n.t("ONE TIME"))
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(SCTheme.brandGradient))
                }
                Text(L10n.t("Pay once, keep every tool unlimited"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 1) {
                Text(store.lifetimePriceText)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text(L10n.t("forever"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(SCTheme.accent.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(SCTheme.accent, lineWidth: 1.5)
        )
    }

    // MARK: CTA

    private var ctaSection: some View {
        VStack(spacing: 10) {
            Button {
                buy()
            } label: {
                HStack(spacing: 8) {
                    if store.isPurchasing {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(ctaTitle)
                }
            }
            .buttonStyle(PrimaryButtonStyle(enabled: !store.isPurchasing))
            .disabled(store.isPurchasing)

            Button {
                Task { _ = await store.restore() }
            } label: {
                Text(L10n.t("Restore Purchases"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .disabled(store.isPurchasing)
        }
    }

    private var ctaTitle: String {
        if store.isPurchasing { return L10n.t("Processing…") }
        return L10n.f("Unlock forever · %@", store.lifetimePriceText)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 10) {
            Text(L10n.t("SlimClip Pro is a one-time purchase. There is no subscription, so nothing renews and there is nothing to cancel. Family Sharing is not enabled for this unlock."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 16) {
                Link(L10n.t("Privacy"), destination: AppLinks.privacyPolicy)
                Link(L10n.t("Terms"), destination: AppLinks.terms)
                Link(L10n.t("Support"), destination: AppLinks.support)
                Link("X", destination: AppLinks.xProfile)
            }
            .font(.caption2.weight(.medium))
            .tint(SCTheme.accent)
        }
        .padding(.top, 4)
    }

    // MARK: Actions

    @MainActor
    private func buy() {
        Task {
            let success = await store.purchase(productID: StoreManager.ProductID.lifetime)
            if success {
                dismiss()
            }
        }
    }
}
