import AVKit
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct LivePhotoView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @EnvironmentObject private var shareCoach: ShareCoach

    @State private var pickerItem: PhotosPickerItem?
    @State private var asset: PHAsset?
    @State private var preview: UIImage?
    @State private var isLoadingSource = false

    @State private var modeIndex = 0
    @State private var compressVideo = true

    @State private var resultVideo: URL?
    @State private var resultGIF: URL?
    @State private var resultBytes: Int64 = 0
    @State private var player: AVPlayer?

    @State private var isWorking = false
    @State private var progress: Double = 0
    @State private var statusText = ""

    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showPaywall = false
    @State private var banner: String?

    private var wantsGIF: Bool { modeIndex == 1 }
    private var hasResult: Bool { resultVideo != nil || resultGIF != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if asset == nil {
                    pickerCard
                } else {
                    livePreviewCard
                    modeCard
                    actionCard
                }

                if hasResult {
                    resultCard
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
        PhotosPicker(selection: $pickerItem, matching: .livePhotos, photoLibrary: .shared()) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(SCTheme.accent.opacity(0.13))
                        .frame(width: 68, height: 68)
                    Image(systemName: "livephoto")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(SCTheme.accent)
                }

                VStack(spacing: 6) {
                    Text(L10n.t("Choose a Live Photo"))
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(L10n.t("Turn its hidden 3-second clip into a video or a looping GIF."))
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

    private var livePreviewCard: some View {
        ZStack(alignment: .top) {
            Group {
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.primary.opacity(0.06)
                        .overlay(ProgressView().tint(SCTheme.accent))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 250)
            .clipped()

            HStack {
                Text("LIVE")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(SCTheme.brandGradient))

                Spacer()

                PhotosPicker(selection: $pickerItem, matching: .livePhotos, photoLibrary: .shared()) {
                    Text(L10n.t("Change"))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(.ultraThinMaterial))
                }
            }
            .padding(12)
        }
        .frame(height: 250)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(SCTheme.hairline.opacity(0.4), lineWidth: 0.5)
        )
    }

    // MARK: Options

    private var modeCard: some View {
        PanelCard {
            SectionTitle(
                L10n.t("Output"),
                subtitle: wantsGIF
                    ? L10n.t("Writes a looping GIF by sampling the clip frame by frame.")
                    : L10n.t("Exports the motion part of your Live Photo as a normal video.")
            )

            SegmentedPills(titles: [L10n.t("Video"), "GIF"], index: $modeIndex)

            if !wantsGIF {
                Toggle(isOn: $compressVideo) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Shrink the video"))
                            .font(.system(size: 14, weight: .medium))
                        Text(L10n.t("Re-encode to 720p when it saves space."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(SCTheme.accent)
            }
        }
    }

    private var actionCard: some View {
        VStack(spacing: 9) {
            Button {
                convert()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: wantsGIF ? "photo.stack" : "film")
                    Text(wantsGIF ? L10n.t("Make GIF") : L10n.t("Export video"))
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

    private var resultCard: some View {
        PanelCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(resultGIF != nil ? L10n.t("GIF ready") : L10n.t("Video ready"))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(L10n.f("%@ · saved as a new item", FileStore.formatted(resultBytes)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(SCTheme.accent)
            }

            if let player, resultGIF == nil {
                VideoPlayer(player: player)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            if let resultGIF,
               let gifImage = UIImage(contentsOfFile: resultGIF.path) {
                Image(uiImage: gifImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 220)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            if let banner {
                InfoBanner(kind: .success, text: banner)
            }

            if let shareURL = resultVideo ?? resultGIF {
                ResultShareBlock(
                    stat: resultGIF != nil
                        ? L10n.f("GIF ready · %@", FileStore.formatted(resultBytes))
                        : L10n.f("Video ready · %@", FileStore.formatted(resultBytes)),
                    note: L10n.t("Exported from a Live Photo on this iPhone — nothing uploaded."),
                    message: L10n.f("Turned a Live Photo into a %@ file with SlimClip, on the iPhone.", FileStore.formatted(resultBytes)) + "\n" + ShareText.footer,
                    subject: L10n.t("Made with SlimClip"),
                    fileURL: shareURL,
                    card: ShareCardContent(
                        stat: resultGIF != nil ? L10n.t("Live Photo → GIF") : L10n.t("Live Photo → video"),
                        note: L10n.f("%@ kept, made on the iPhone.", FileStore.formatted(resultBytes)),
                        symbol: "livephoto"
                    ),
                    onShared: { shareCoach.noteShared() }
                )
            }

            VStack(spacing: 10) {
                Button {
                    saveResult()
                } label: {
                    Label(L10n.t("Save to Photos"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    clearResult()
                } label: {
                    Label(L10n.t("Again"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var tipsCard: some View {
        PanelCard {
            SectionTitle(L10n.t("Good to know"))
            tipRow(icon: "livephoto.play", text: L10n.t("The clip inside a Live Photo is about 3 seconds long — that's what becomes the video or GIF."))
            tipRow(icon: "lock.shield", text: L10n.t("Everything is read and written on this iPhone. Nothing is uploaded."))
            tipRow(icon: "photo.on.rectangle", text: L10n.t("Your original Live Photo is never changed."))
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
        clearResult()
        defer { isLoadingSource = false }

        guard await PhotoLibrary.requestLibraryAccess() else {
            errorMessage = L10n.t("SlimClip needs photo library access to read the motion clip inside a Live Photo. You can allow it in Settings › SlimClip.")
            showError = true
            return
        }

        guard let identifier = item.itemIdentifier,
              let livePhoto = LivePhotoConverter.livePhotoAsset(identifier: identifier) else {
            errorMessage = L10n.t("That item isn't a Live Photo. Please pick one from the Live Photos album.")
            showError = true
            return
        }

        asset = livePhoto
        preview = await PhotoLibrary.thumbnail(for: livePhoto, size: CGSize(width: 900, height: 900))
    }

    @MainActor
    private func convert() {
        guard let asset else { return }

        guard quota.consume(isPro: store.isPro) else {
            showPaywall = true
            return
        }

        let makeGIF = wantsGIF
        let shouldCompress = compressVideo && !makeGIF
        let wasPro = store.isPro
        clearResult()

        isWorking = true
        progress = 0.03
        statusText = makeGIF ? L10n.t("Reading Live Photo…") : L10n.t("Exporting video…")

        Task {
            do {
                let pairedURL = try await LivePhotoConverter.exportPairedVideo(asset: asset)

                if makeGIF {
                    statusText = L10n.t("Building GIF…")
                    progress = 0.18
                    let gifURL = try await LivePhotoConverter.makeGIF(from: pairedURL) { value in
                        Task { @MainActor in
                            progress = 0.18 + value * 0.80
                            statusText = L10n.f("Building GIF… %ld%%", Int(value * 100))
                        }
                    }
                    let bytes = FileStore.size(of: gifURL)
                    withAnimation(.easeOut(duration: 0.2)) {
                        resultGIF = gifURL
                        resultBytes = bytes
                        isWorking = false
                        progress = 1
                    }
                } else {
                    var finalURL = pairedURL
                    if shouldCompress {
                        statusText = L10n.t("Shrinking…")
                        progress = 0.15
                        if let compressed = try? await VideoCompressor.compress(
                            source: pairedURL,
                            preset: .balanced,
                            progress: { value in
                                Task { @MainActor in
                                    progress = 0.15 + value * 0.80
                                }
                            }
                        ), compressed.isSmaller {
                            finalURL = compressed.outputURL
                        }
                    }
                    let bytes = FileStore.size(of: finalURL)
                    let newPlayer = AVPlayer(url: finalURL)
                    withAnimation(.easeOut(duration: 0.2)) {
                        resultVideo = finalURL
                        resultBytes = bytes
                        player = newPlayer
                        isWorking = false
                        progress = 1
                    }
                    newPlayer.play()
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
    private func saveResult() {
        Task {
            do {
                if let resultGIF {
                    try await PhotoLibrary.saveImage(at: resultGIF)
                } else if let resultVideo {
                    try await PhotoLibrary.saveVideo(at: resultVideo)
                }
                banner = L10n.t("Saved to your photo library.")
                shareCoach.noteSaveSucceeded()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    @MainActor
    private func clearResult() {
        resultVideo = nil
        resultGIF = nil
        resultBytes = 0
        player?.pause()
        player = nil
        banner = nil
    }
}
