import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

struct PhotoEditorInput: Identifiable {
    let id = UUID()
    let url: URL
    let image: UIImage
}

struct VideoEditorInput: Identifiable {
    let id = UUID()
    let url: URL
    let poster: UIImage
    let duration: Double
}

/// The erase tab: photo watermarks and video watermarks, both purely on device.
struct EraseView: View {
    @EnvironmentObject private var store: StoreManager
    @EnvironmentObject private var quota: UsageQuotaManager
    @EnvironmentObject private var shareCoach: ShareCoach

    @State private var photoPicker: PhotosPickerItem?
    @State private var videoPicker: PhotosPickerItem?

    @State private var photoEditor: PhotoEditorInput?
    @State private var videoEditor: VideoEditorInput?
    @State private var photoResult: ImageEraseResult?
    @State private var videoResult: VideoEraseResult?

    @State private var isLoadingSource = false
    @State private var banner: String?
    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showPaywall = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                entryRow

                if let photoResult {
                    photoResultCard(photoResult)
                } else if let videoResult {
                    videoResultCard(videoResult)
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
            if isLoadingSource {
                ProcessingOverlay(title: L10n.t("Opening…"), progress: 0.4)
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
        .fullScreenCover(item: $photoEditor) { input in
            ErasePhotoSheet(sourceURL: input.url, sourceImage: input.image) { result in
                withAnimation(.easeOut(duration: 0.2)) {
                    photoResult = result
                    videoResult = nil
                }
            }
        }
        .fullScreenCover(item: $videoEditor) { input in
            EraseVideoSheet(sourceURL: input.url, poster: input.poster) { result in
                withAnimation(.easeOut(duration: 0.2)) {
                    videoResult = result
                    photoResult = nil
                }
            }
        }
        .onChange(of: photoPicker) { _, newValue in
            guard let newValue else { return }
            Task { await loadPhoto(item: newValue) }
        }
        .onChange(of: videoPicker) { _, newValue in
            guard let newValue else { return }
            Task { await loadVideo(item: newValue) }
        }
    }

    // MARK: Entry

    private var entryRow: some View {
        HStack(spacing: 12) {
            PhotosPicker(selection: $photoPicker, matching: .images, photoLibrary: .shared()) {
                entryCard(
                    title: L10n.t("Photo"),
                    subtitle: L10n.t("Paint over a logo"),
                    systemImage: "photo.fill"
                )
            }
            .buttonStyle(.plain)

            PhotosPicker(selection: $videoPicker, matching: .videos, photoLibrary: .shared()) {
                entryCard(
                    title: L10n.t("Video"),
                    subtitle: L10n.t("Box the stamp"),
                    systemImage: "film.fill"
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func entryCard(title: String, subtitle: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Circle()
                    .fill(SCTheme.accent.opacity(0.14))
                    .frame(width: 48, height: 48)
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(SCTheme.accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L10n.t("Choose"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(SCTheme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(SCTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(SCTheme.accent.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: Results

    private func photoResultCard(_ result: ImageEraseResult) -> some View {
        PanelCard {
            resultHeader(
                title: L10n.t("Watermark gone"),
                detail: L10n.f("%ld × %ld · saved as a new photo", result.pixelWidth, result.pixelHeight),
                systemImage: "checkmark.seal.fill"
            )

            Image(uiImage: result.image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 260)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            SizeCompareBar(originalBytes: result.originalBytes, newBytes: result.outputBytes)

            if let banner {
                InfoBanner(kind: .success, text: banner)
            }

            ResultShareBlock(
                stat: L10n.t("Watermark removed"),
                note: L10n.t("Done on this iPhone — the file never left your phone."),
                message: ShareText.photoErase(width: result.pixelWidth, height: result.pixelHeight),
                subject: L10n.t("Made with SlimClip"),
                fileURL: result.outputURL,
                card: ShareCardContent(
                    stat: L10n.t("Watermark gone"),
                    note: L10n.f("From a %ld × %ld photo, cleaned on the iPhone.", result.pixelWidth, result.pixelHeight),
                    symbol: "eraser.fill"
                ),
                onShared: { shareCoach.noteShared() }
            )

            VStack(spacing: 10) {
                Button {
                    savePhoto(result)
                } label: {
                    Label(L10n.t("Save to Photos"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    withAnimation { photoResult = nil }
                } label: {
                    Label(L10n.t("Another photo"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func videoResultCard(_ result: VideoEraseResult) -> some View {
        PanelCard {
            resultHeader(
                title: L10n.t("Every frame cleaned"),
                detail: L10n.f("%@ · %ld × %ld", FileStore.formattedDuration(result.duration), result.pixelWidth, result.pixelHeight),
                systemImage: "checkmark.seal.fill"
            )

            if let poster = result.poster {
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 240)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            SizeCompareBar(originalBytes: result.originalBytes, newBytes: result.outputBytes)

            MetricRow(label: L10n.t("Duration"), value: FileStore.formattedDuration(result.duration))
            MetricRow(label: L10n.t("Audio"), value: L10n.t("Kept"), highlighted: true)

            if let banner {
                InfoBanner(kind: .success, text: banner)
            }

            ResultShareBlock(
                stat: L10n.t("Watermark removed from video"),
                note: L10n.t("Frame by frame on this iPhone — nothing uploaded."),
                message: ShareText.videoErase(durationText: FileStore.formattedDuration(result.duration)),
                subject: L10n.t("Made with SlimClip"),
                fileURL: result.outputURL,
                card: ShareCardContent(
                    stat: L10n.t("Watermark gone"),
                    note: L10n.f("From a %@ clip, frame by frame on the iPhone.", FileStore.formattedDuration(result.duration)),
                    symbol: "film.fill"
                ),
                onShared: { shareCoach.noteShared() }
            )

            VStack(spacing: 10) {
                Button {
                    saveVideo(result)
                } label: {
                    Label(L10n.t("Save to Photos"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button {
                    withAnimation { videoResult = nil }
                } label: {
                    Label(L10n.t("Another video"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func resultHeader(title: String, detail: String, systemImage: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .foregroundStyle(SCTheme.accent)
        }
    }

    private var tipsCard: some View {
        PanelCard {
            SectionTitle(L10n.t("How erasing works"))
            tipRow(icon: "lock.shield", text: L10n.t("The pixels are rebuilt on this iPhone with a local fill — no model download, no server, no upload."))
            tipRow(icon: "hand.draw", text: L10n.t("Photos: paint over the mark, then pick Smart fill, Blur or Mosaic."))
            tipRow(icon: "film", text: L10n.t("Videos: box the stamp once and it is removed from every frame. Audio and orientation are kept."))
            tipRow(icon: "photo.on.rectangle", text: L10n.t("Your original stays untouched — you always get a new file."))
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

    // MARK: Loading

    @MainActor
    private func loadPhoto(item: PhotosPickerItem) async {
        isLoadingSource = true
        banner = nil
        defer { isLoadingSource = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self), !data.isEmpty else {
                throw SCError.imageUnreadable
            }
            let url = FileStore.fileURL(ext: ImageEraser.extensionForImageData(data))
            try data.write(to: url, options: .atomic)
            guard let image = UIImage(contentsOfFile: url.path) else {
                throw SCError.imageUnreadable
            }
            photoEditor = PhotoEditorInput(url: url, image: image)
            photoPicker = nil
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    @MainActor
    private func loadVideo(item: PhotosPickerItem) async {
        isLoadingSource = true
        banner = nil
        defer { isLoadingSource = false }

        do {
            guard let file = try await item.loadTransferable(type: VideoFile.self) else {
                throw SCError.unreadableMedia
            }
            let asset = AVURLAsset(url: file.url)
            let duration = try await asset.load(.duration)
            let seconds = duration.isValid && duration.seconds.isFinite ? max(0, duration.seconds) : 0
            guard let poster = await posterFrame(of: asset) else { throw SCError.unreadableMedia }
            videoEditor = VideoEditorInput(url: file.url, poster: poster, duration: seconds)
            videoPicker = nil
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    private func posterFrame(of asset: AVURLAsset) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        if let frame = try? await generator.image(at: time) {
            return UIImage(cgImage: frame.image)
        }
        if let frame = try? await generator.image(at: .zero) {
            return UIImage(cgImage: frame.image)
        }
        return nil
    }

    @MainActor
    private func savePhoto(_ result: ImageEraseResult) {
        Task {
            do {
                try await PhotoLibrary.saveImage(at: result.outputURL)
                banner = L10n.t("Saved to your photo library.")
                shareCoach.noteSaveSucceeded()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    @MainActor
    private func saveVideo(_ result: VideoEraseResult) {
        Task {
            do {
                try await PhotoLibrary.saveVideo(at: result.outputURL)
                banner = L10n.t("Saved to your photo library.")
                shareCoach.noteSaveSucceeded()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }
}
