import Foundation
import PhotosUI
import SwiftUI
import UIKit

struct PrivacyScrubView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @EnvironmentObject private var shareCoach: ShareCoach

    @State private var pickerItem: PhotosPickerItem?
    @State private var originalURL: URL?
    @State private var preview: UIImage?
    @State private var report: PrivacyReport?
    @State private var scrubbed: ScrubbedImage?

    @State private var isLoadingSource = false
    @State private var isWorking = false

    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showPaywall = false
    @State private var banner: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let report {
                    photoCard(image: preview, badge: L10n.t("BEFORE"), badgeTint: Color.black.opacity(0.55))
                    reportCard(report)
                    if let scrubbed {
                        resultCard(scrubbed)
                    }
                } else {
                    pickerCard
                }

                if shareCoach.shouldOfferShare {
                    SharePromptCard(onDismiss: { })
                }

                tipsCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .overlay {
            if isWorking {
                ProcessingOverlay(title: L10n.t("Stripping metadata…"), progress: 0.6)
            }
        }
        .alert(L10n.t("Something went wrong"), isPresented: $showError) {
            Button(L10n.t("OK"), role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
        .onChange(of: pickerItem) { _, newValue in
            guard let newValue else { return }
            Task { await load(item: newValue) }
        }
    }

    // MARK: Pick

    private var pickerCard: some View {
        PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(SCTheme.accent.opacity(0.13))
                        .frame(width: 68, height: 68)
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(SCTheme.accent)
                }

                VStack(spacing: 6) {
                    Text(L10n.t("Choose a photo"))
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(L10n.t("See the GPS, camera and date data hiding inside it — then strip it out."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if isLoadingSource {
                    ProgressView()
                        .tint(SCTheme.accent)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .padding(.horizontal, 20)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(SCTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        SCTheme.accent.opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func photoCard(image: UIImage?, badge: String, badgeTint: Color) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.primary.opacity(0.06)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 230)
            .clipped()

            Text(badge)
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(badgeTint))
                .padding(12)
        }
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(SCTheme.hairline.opacity(0.4), lineWidth: 0.5)
        )
    }

    // MARK: Report

    private func reportCard(_ report: PrivacyReport) -> some View {
        PanelCard {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(report.isClean ? L10n.t("Nothing sensitive found") : L10n.f("%ld hidden fields", report.findings.count))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(report.dimensionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Text(L10n.t("Change"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(SCTheme.accent)
                }
            }

            if report.findings.isEmpty {
                InfoBanner(
                    kind: .success,
                    text: L10n.t("No GPS, camera, lens or date tags were found in this file.")
                )
            } else {
                VStack(spacing: 11) {
                    ForEach(report.findings) { finding in
                        HStack(alignment: .top, spacing: 11) {
                            Image(systemName: finding.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SCTheme.accent)
                                .frame(width: 26, height: 26)
                                .background(
                                    Circle().fill(SCTheme.accent.opacity(0.12))
                                )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(finding.title)
                                    .font(.system(size: 14, weight: .semibold))
                                Text(finding.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }

            Button {
                scrub()
            } label: {
                Label(L10n.t("Remove metadata"), systemImage: "eraser.fill")
            }
            .buttonStyle(PrimaryButtonStyle())

            Text(store.isPro
                 ? L10n.t("Pro · unlimited runs")
                 : L10n.f("%ld of %ld free runs left today", quota.freeRemaining, UsageQuotaManager.dailyFreeLimit))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Result

    private func resultCard(_ output: ScrubbedImage) -> some View {
        PanelCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Cleaned"))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(output.cleanReport.isClean
                         ? L10n.f("%ld fields removed · %ld left", output.originalReport.findings.count, output.cleanReport.findings.count)
                         : L10n.f("%ld fields remain", output.cleanReport.findings.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: output.cleanReport.isClean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(output.cleanReport.isClean ? SCTheme.accent : .orange)
            }

            if let image = PrivacyScrubber.previewImage(at: output.outputURL) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 240)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            SizeCompareBar(originalBytes: output.originalBytes, newBytes: output.cleanedBytes)

            MetricRow(label: L10n.t("Metadata"), value: output.cleanReport.isClean ? L10n.t("None") : L10n.f("%ld left", output.cleanReport.findings.count), highlighted: output.cleanReport.isClean)

            if let banner {
                InfoBanner(kind: .success, text: banner)
            }

            ResultShareBlock(
                stat: output.cleanReport.isClean
                    ? L10n.t("Nothing left to trace")
                    : L10n.f("%ld fields left", output.cleanReport.findings.count),
                note: L10n.t("Rewritten on this iPhone — the photo never left your phone."),
                message: ShareText.privacy(fields: max(0, output.originalReport.findings.count)),
                subject: L10n.t("Made with SlimClip"),
                fileURL: output.outputURL,
                card: ShareCardContent(
                    stat: L10n.f("%ld fields stripped", output.originalReport.findings.count),
                    note: L10n.t("GPS, camera and date data gone, offline."),
                    symbol: "eye.slash.fill"
                ),
                onShared: { shareCoach.noteShared() }
            )

            VStack(spacing: 10) {
                Button {
                    saveResult(output)
                } label: {
                    Label(L10n.t("Save to Photos"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    reset()
                } label: {
                    Label(L10n.t("Another"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var tipsCard: some View {
        PanelCard {
            SectionTitle(L10n.t("What gets removed"))
            tipRow(icon: "location.slash.fill", text: L10n.t("GPS coordinates, altitude and location timestamps."))
            tipRow(icon: "camera.fill", text: L10n.t("Camera make, model, lens and serial number."))
            tipRow(icon: "calendar.badge.minus", text: L10n.t("Capture date, software tags and embedded comments."))
            tipRow(icon: "arrow.triangle.2.circlepath", text: L10n.t("The pixels are re-written once, keeping the photo upright."))
        }
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SCTheme.accent)
                .frame(width: 18)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Actions

    @MainActor
    private func load(item: PhotosPickerItem) async {
        isLoadingSource = true
        scrubbed = nil
        banner = nil
        defer { isLoadingSource = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                throw SCError.imageUnreadable
            }

            let url = FileStore.fileURL(ext: Self.extensionForImageData(data))
            try data.write(to: url, options: .atomic)

            let inspected = try PrivacyScrubber.inspect(url: url)
            originalURL = url
            preview = PrivacyScrubber.previewImage(at: url)
            report = inspected
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    @MainActor
    private func scrub() {
        guard let originalURL else { return }

        guard quota.consume(isPro: store.isPro) else {
            showPaywall = true
            return
        }

        let wasPro = store.isPro
        isWorking = true
        banner = nil

        Task {
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    try PrivacyScrubber.scrub(url: originalURL)
                }.value

                withAnimation(.easeOut(duration: 0.2)) {
                    scrubbed = output
                    isWorking = false
                }
            } catch {
                quota.refund(isPro: wasPro)
                isWorking = false
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    @MainActor
    private func saveResult(_ output: ScrubbedImage) {
        Task {
            do {
                try await PhotoLibrary.saveImage(at: output.outputURL)
                banner = L10n.t("Saved to your photo library.")
                shareCoach.noteSaveSucceeded()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    @MainActor
    private func reset() {
        pickerItem = nil
        originalURL = nil
        preview = nil
        report = nil
        scrubbed = nil
        banner = nil
    }

    private static func extensionForImageData(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if data.count > 12, let header = String(data: data.prefix(12), encoding: .ascii), header.contains("ftyp") {
            return "heic"
        }
        return "img"
    }
}
