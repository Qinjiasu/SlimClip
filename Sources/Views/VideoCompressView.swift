import AVFoundation
import PhotosUI
import SwiftUI

struct PickedVideo: Identifiable {
    let id: String
    let url: URL
    let duration: Double
    let bytes: Int64
}

struct VideoCompressView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @EnvironmentObject private var shareCoach: ShareCoach

    @State private var pickerItem: PhotosPickerItem?
    @State private var source: PickedVideo?
    @State private var presetIndex = 1
    @State private var result: CompressionResult?

    @State private var isWorking = false
    @State private var progress: Double = 0
    @State private var statusText = ""
    @State private var isLoadingSource = false

    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showPaywall = false
    @State private var banner: String?

    private var preset: CompressionPreset {
        let all = CompressionPreset.allCases
        return all[min(presetIndex, all.count - 1)]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let source {
                    sourceCard(source)
                    presetCard
                    actionCard
                } else {
                    pickerCard
                }

                if let result {
                    resultCard(result)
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
                ProcessingOverlay(title: statusText, progress: progress)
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
        PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(SCTheme.accent.opacity(0.13))
                        .frame(width: 68, height: 68)
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(SCTheme.accent)
                }

                VStack(spacing: 6) {
                    Text(L10n.t("Choose a video"))
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(L10n.t("Slim it down right on this iPhone. Nothing is uploaded, ever."))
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

    private func sourceCard(_ source: PickedVideo) -> some View {
        PanelCard {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(SCTheme.accent.opacity(0.14))
                    Image(systemName: "film")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(SCTheme.accent)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("Selected video"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("\(FileStore.formattedDuration(source.duration))  ·  \(FileStore.formatted(source.bytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer(minLength: 8)

                PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                    Text(L10n.t("Change"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(SCTheme.accent)
                }
            }
        }
    }

    // MARK: Options

    private var presetCard: some View {
        PanelCard {
            SectionTitle(L10n.t("Quality"), subtitle: preset.detail)

            SegmentedPills(
                titles: CompressionPreset.allCases.map { $0.title },
                index: $presetIndex
            )

            HStack(spacing: 6) {
                ForEach(CompressionPreset.allCases) { item in
                    Text(item.badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(item == preset ? SCTheme.accent : Color.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var actionCard: some View {
        VStack(spacing: 9) {
            Button {
                startCompression()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                    Text(L10n.t("Compress video"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())

            HStack(spacing: 5) {
                Image(systemName: store.isPro ? "infinity" : "bolt.horizontal.circle")
                Text(store.isPro
                     ? L10n.t("Pro · unlimited runs")
                     : L10n.f("%ld of %ld free runs left today", quota.freeRemaining, UsageQuotaManager.dailyFreeLimit))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Result

    private func resultCard(_ result: CompressionResult) -> some View {
        PanelCard {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("Ready"))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(result.isSmaller
                         ? L10n.f("%ld%% smaller than the original", Int((result.savedFraction * 100).rounded()))
                         : L10n.t("Already well compressed"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: result.isSmaller ? "checkmark.seal.fill" : "info.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(result.isSmaller ? SCTheme.accent : .orange)
            }

            SizeCompareBar(originalBytes: result.originalBytes, newBytes: result.compressedBytes)

            Divider()

            MetricRow(label: L10n.t("Duration"), value: FileStore.formattedDuration(result.duration))
            MetricRow(label: L10n.t("Saved"), value: FileStore.formatted(result.savedBytes), highlighted: true)

            if !result.isSmaller {
                InfoBanner(
                    kind: .warning,
                    text: L10n.t("This preset can't beat the original file size. Keep the original, or try a different source.")
                )
            }

            if let banner {
                InfoBanner(kind: .success, text: banner)
            }

            ResultShareBlock(
                stat: result.isSmaller
                    ? L10n.f("%ld%% smaller · %@ saved", Int((result.savedFraction * 100).rounded()), FileStore.formatted(result.savedBytes))
                    : L10n.f("Repacked at %@", FileStore.formatted(result.compressedBytes)),
                note: L10n.t("Compressed on this iPhone with Apple's hardware encoder — nothing uploaded."),
                message: ShareText.compression(
                    savedText: FileStore.formatted(result.savedBytes),
                    percent: Int((result.savedFraction * 100).rounded())
                ),
                subject: L10n.t("Made with SlimClip"),
                fileURL: result.outputURL,
                card: ShareCardContent(
                    stat: result.isSmaller
                        ? L10n.f("%ld%% smaller", Int((result.savedFraction * 100).rounded()))
                        : L10n.t("Repacked"),
                    note: L10n.f("%@ saved on a %@ clip.", FileStore.formatted(result.savedBytes), FileStore.formattedDuration(result.duration)),
                    symbol: "arrow.down.right.and.arrow.up.left"
                ),
                onShared: { shareCoach.noteShared() }
            )

            VStack(spacing: 10) {
                Button {
                    saveToLibrary(result.outputURL)
                } label: {
                    Label(L10n.t("Save to Photos"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    self.result = nil
                    self.banner = nil
                } label: {
                    Label(L10n.t("Again"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var tipsCard: some View {
        PanelCard {
            SectionTitle(L10n.t("How it works"))
            tipRow(icon: "iphone", text: L10n.t("Encoding runs in this app with Apple's hardware encoder."))
            tipRow(icon: "lock.shield", text: L10n.t("No account, no upload, no analytics — ever."))
            tipRow(icon: "photo.on.rectangle", text: L10n.t("Your original stays untouched. You get a new copy."))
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
        banner = nil
        defer { isLoadingSource = false }

        do {
            guard let file = try await item.loadTransferable(type: VideoFile.self) else {
                throw SCError.unreadableMedia
            }
            let asset = AVURLAsset(url: file.url)
            let duration = try await asset.load(.duration)
            let seconds = duration.isValid ? duration.seconds : 0
            let safeDuration = seconds.isFinite ? max(0, seconds) : 0
            let bytes = FileStore.size(of: file.url)

            source = PickedVideo(
                id: UUID().uuidString,
                url: file.url,
                duration: safeDuration,
                bytes: bytes
            )
            result = nil
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    @MainActor
    private func startCompression() {
        guard let source else { return }

        guard quota.consume(isPro: store.isPro) else {
            showPaywall = true
            return
        }

        banner = nil
        result = nil
        isWorking = true
        progress = 0
        statusText = L10n.t("Preparing video…")

        let chosenPreset = preset
        let wasPro = store.isPro

        Task {
            do {
                let output = try await VideoCompressor.compress(
                    source: source.url,
                    preset: chosenPreset
                ) { value in
                    Task { @MainActor in
                        progress = max(progress, value)
                        statusText = value < 0.99
                            ? L10n.f("Compressing with %@…", chosenPreset.badge)
                            : L10n.t("Finishing up…")
                    }
                }

                withAnimation(.easeOut(duration: 0.2)) {
                    self.result = output
                    self.isWorking = false
                    self.progress = 1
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
    private func saveToLibrary(_ url: URL) {
        Task {
            do {
                try await PhotoLibrary.saveVideo(at: url)
                banner = L10n.t("Saved to your photo library.")
                shareCoach.noteSaveSucceeded()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
}
