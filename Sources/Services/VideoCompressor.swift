import AVFoundation
import Foundation

/// The three quality steps shown in the UI. They map to Apple's built-in
/// AVAssetExportSession presets, so every device can honour them.
enum CompressionPreset: String, CaseIterable, Identifiable {
    case high
    case balanced
    case small

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return L10n.t("High")
        case .balanced: return L10n.t("Balanced")
        case .small: return L10n.t("Tiny")
        }
    }

    var badge: String {
        switch self {
        case .high: return "1080p"
        case .balanced: return "720p"
        case .small: return "480p"
        }
    }

    var detail: String {
        switch self {
        case .high: return L10n.t("Keeps full HD detail. Best for sharing to a big screen.")
        case .balanced: return L10n.t("Great quality at a fraction of the size. Recommended.")
        case .small: return L10n.t("Smallest file. Made for chat apps and email.")
        }
    }

    var exportPreset: String {
        switch self {
        case .high: return AVAssetExportPreset1920x1080
        case .balanced: return AVAssetExportPreset1280x720
        case .small: return AVAssetExportPreset640x480
        }
    }
}

struct CompressionResult: Identifiable {
    let id = UUID()
    let outputURL: URL
    let originalBytes: Int64
    let compressedBytes: Int64
    let duration: Double

    var savedBytes: Int64 {
        max(0, originalBytes - compressedBytes)
    }

    var savedFraction: Double {
        guard originalBytes > 0 else { return 0 }
        return max(0, Double(savedBytes) / Double(originalBytes))
    }

    var isSmaller: Bool {
        compressedBytes > 0 && compressedBytes < originalBytes
    }
}

/// On-device video compression with AVFoundation. No network, no server.
enum VideoCompressor {
    /// Compresses `source` with the given preset and reports 0...1 progress.
    static func compress(
        source: URL,
        preset: CompressionPreset,
        progress: @escaping (Double) -> Void
    ) async throws -> CompressionResult {
        let asset = AVURLAsset(
            url: source,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        )

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else { throw SCError.noVideoTrack }

        let duration = try await asset.load(.duration)
        let seconds = duration.isValid ? duration.seconds : 0
        let originalBytes = FileStore.size(of: source)

        guard let session = AVAssetExportSession(asset: asset, presetName: preset.exportPreset) else {
            throw SCError.exportUnavailable
        }

        let prefersMP4 = session.supportedFileTypes.contains(.mp4)
        let fileType: AVFileType = prefersMP4 ? .mp4 : .mov
        let outputURL = FileStore.fileURL(ext: prefersMP4 ? "mp4" : "mov")
        session.outputURL = outputURL
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true
        session.canPerformMultiplePassesOverSourceMediaData = true

        try await run(session, progress: progress)

        let compressedBytes = FileStore.size(of: outputURL)
        guard compressedBytes > 0 else { throw SCError.exportFailed }

        return CompressionResult(
            outputURL: outputURL,
            originalBytes: originalBytes,
            compressedBytes: compressedBytes,
            duration: seconds.isFinite ? max(0, seconds) : 0
        )
    }

    private static func run(
        _ session: AVAssetExportSession,
        progress: @escaping (Double) -> Void
    ) async throws {
        let timer = Timer(timeInterval: 0.15, repeats: true) { _ in
            progress(Double(session.progress))
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            session.exportAsynchronously {
                switch session.status {
                case .completed:
                    continuation.resume()
                case .cancelled:
                    continuation.resume(throwing: SCError.exportCancelled)
                case .failed:
                    continuation.resume(throwing: session.error ?? SCError.exportFailed)
                default:
                    continuation.resume(throwing: SCError.exportFailed)
                }
            }
        }

        progress(1)
    }
}
