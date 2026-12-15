import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation
import VideoToolbox

/// The three quality steps shown in the UI.
///
/// They are no longer Apple's fixed-bitrate `AVAssetExportPreset`s (those encode at a
/// constant ~5 Mbps and could turn an already-compressed video into a bigger file).
/// Each step is now a size ceiling *plus* a share of whatever the source already uses,
/// so a 3.7 Mbps screen recording comes out smaller, not larger.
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

    /// Longest edge of the output in pixels. The source is never scaled up.
    var maxLongEdge: CGFloat {
        switch self {
        case .high: return 1920      // 1080p
        case .balanced: return 1280  // 720p
        case .small: return 854      // 480p (16:9 width of 480 lines)
        }
    }

    /// Hard ceiling, whatever the source bitrate is.
    var bitrateCeiling: Int {
        switch self {
        case .high: return 4_500_000
        case .balanced: return 2_200_000
        case .small: return 1_000_000
        }
    }

    /// Share of the source video bitrate we are willing to spend.
    var bitrateFactor: Double {
        switch self {
        case .high: return 0.65
        case .balanced: return 0.45
        case .small: return 0.30
        }
    }

    /// Floor, so a very low source doesn't come out unwatchable.
    var bitrateFloor: Int {
        switch self {
        case .high: return 250_000
        case .balanced: return 180_000
        case .small: return 120_000
        }
    }

    var audioBitrate: Int {
        switch self {
        case .small: return 64_000
        case .high, .balanced: return 96_000
        }
    }

    /// min(ceiling, source × factor), never below the floor.
    func videoBitrate(forSourceBitrate sourceBps: Int) -> Int {
        let scaled = Int(Double(max(0, sourceBps)) * bitrateFactor)
        return max(bitrateFloor, min(bitrateCeiling, scaled))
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
///
/// Reads the source with `AVAssetReader` and re-encodes with `AVAssetWriter` on the
/// hardware encoder (HEVC when the device has one, otherwise H.264), so the bitrate,
/// the resolution and the audio track are all under our control.
enum VideoCompressor {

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
        guard let videoTrack = videoTracks.first else { throw SCError.noVideoTrack }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        var audioDescriptions: [CMFormatDescription] = []
        if let audioTrack {
            audioDescriptions = try await audioTrack.load(.formatDescriptions)
        }
        return try await compress(
            asset: asset, videoTrack: videoTrack, audioTrack: audioTrack,
            audioDescriptions: audioDescriptions, preset: preset, source: source, progress: progress
        )
    }

    private static func compress(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        audioDescriptions: [CMFormatDescription],
        preset: CompressionPreset,
        source: URL,
        progress: @escaping (Double) -> Void
    ) async throws -> CompressionResult {
        let assetDuration = try await asset.load(.duration)
        guard assetDuration.isValid, assetDuration.seconds.isFinite, assetDuration.seconds > 0 else {
            throw SCError.unreadableMedia
        }
        let seconds = max(0, assetDuration.seconds)
        let originalBytes = FileStore.size(of: source)

        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
        let estimatedDataRate = try await videoTrack.load(.estimatedDataRate)

        // Source bitrate: the track's own estimate when it has one, else size ÷ duration.
        let sourceBitrate: Int
        if estimatedDataRate.isFinite, estimatedDataRate > 0 {
            sourceBitrate = Int(estimatedDataRate)
        } else {
            sourceBitrate = Int(Double(originalBytes) * 8 / seconds)
        }
        let videoBitrate = preset.videoBitrate(forSourceBitrate: sourceBitrate)

        let displaySize = displaySize(naturalSize: naturalSize, transform: transform)
        guard displaySize.width >= 2, displaySize.height >= 2 else { throw SCError.unreadableMedia }

        // Only ever scale down, keeping the aspect ratio on whole pixels.
        let scale = min(1, preset.maxLongEdge / max(displaySize.width, displaySize.height))
        let renderSize = CGSize(
            width: evenPixel(displaySize.width * scale),
            height: evenPixel(displaySize.height * scale)
        )

        let frameRate = nominalFrameRate.isFinite && nominalFrameRate >= 1 ? nominalFrameRate : 30
        let composition = makeComposition(
            track: videoTrack,
            transform: transform,
            scale: scale,
            renderSize: renderSize,
            frameRate: frameRate,
            duration: CMTime(seconds: seconds, preferredTimescale: 600)
        )
        let audio: AudioParameters? = audioTrack == nil ? nil : audioParameters(from: audioDescriptions)

        let outputURL = FileStore.fileURL(ext: "mp4")

        // 420v is the encoder's native format; BGRA is the composition's most portable one.
        // If the first is refused on this device, the second still yields a valid file.
        let pixelFormats: [OSType] = [
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_32BGRA
        ]

        var lastError: Error = SCError.exportFailed
        for (index, pixelFormat) in pixelFormats.enumerated() {
            try? FileManager.default.removeItem(at: outputURL)
            do {
                try await run(
                    asset: asset,
                    videoTrack: videoTrack,
                    audioTrack: audioTrack,
                    composition: composition,
                    renderSize: renderSize,
                    videoBitrate: videoBitrate,
                    preset: preset,
                    frameRate: frameRate,
                    seconds: seconds,
                    audio: audio,
                    pixelFormat: pixelFormat,
                    outputURL: outputURL,
                    progress: progress
                )
                let compressedBytes = FileStore.size(of: outputURL)
                guard compressedBytes > 0 else { throw SCError.exportFailed }
                progress(1)
                return CompressionResult(
                    outputURL: outputURL,
                    originalBytes: originalBytes,
                    compressedBytes: compressedBytes,
                    duration: seconds
                )
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: outputURL)
                let retryable = (error as? VideoPipelineIssue) == .pixelFormatUnsupported
                if !retryable || index == pixelFormats.count - 1 {
                    throw mapped(error)
                }
            }
        }
        throw mapped(lastError)
    }

    // MARK: - Pipeline

    private static func run(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        composition: AVMutableVideoComposition,
        renderSize: CGSize,
        videoBitrate: Int,
        preset: CompressionPreset,
        frameRate: Float,
        seconds: Double,
        audio: AudioParameters?,
        pixelFormat: OSType,
        outputURL: URL,
        progress: @escaping (Double) -> Void
    ) async throws {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw SCError.exportUnavailable
        }

        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
        )
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw VideoPipelineIssue.pixelFormatUnsupported }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack, let audio {
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channels
            ]
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw SCError.exportFailed
        }
        writer.shouldOptimizeForNetworkUse = true

        let videoSettings = videoOutputSettings(
            renderSize: renderSize,
            videoBitrate: videoBitrate,
            frameRate: frameRate
        )
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw SCError.exportUnavailable
        }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        // The video composition has already rotated and scaled every frame, so the
        // writer must not rotate them again.
        videoInput.transform = .identity
        guard writer.canAdd(videoInput) else { throw SCError.exportUnavailable }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if let audio, audioOutput != nil {
            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channels,
                AVEncoderBitRateKey: preset.audioBitrate
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard writer.startWriting() else { throw SCError.exportFailed }
        writer.startSession(atSourceTime: .zero)

        guard reader.startReading() else {
            let readFailed = reader.error != nil
            reader.cancelReading()
            writer.cancelWriting()
            if readFailed { throw SCError.exportFailed }
            throw VideoPipelineIssue.pixelFormatUnsupported
        }

        var lastReported = 0.0
        func report(_ fraction: Double) {
            let clamped = min(1, max(0, fraction))
            guard clamped >= lastReported + 0.01 || clamped >= 1 else { return }
            lastReported = clamped
            progress(clamped)
        }

        var videoFinished = false
        var audioFinished = (audioInput == nil)
        var pipelineError: Error?
        // A stuck encoder must not leave the user on a spinner forever.
        let deadline = Date().addingTimeInterval(15 * 60)

        while true {
            if Date() > deadline {
                pipelineError = SCError.exportFailed
                break
            }
            var didWork = false

            if !videoFinished {
                if videoInput.isReadyForMoreMediaData {
                    didWork = true
                    if let sample = videoOutput.copyNextSampleBuffer() {
                        guard videoInput.append(sample) else {
                            pipelineError = writer.error ?? SCError.exportFailed
                            break
                        }
                        let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                        if time.isFinite, seconds > 0 { report(time / seconds) }
                    } else {
                        videoFinished = true
                        videoInput.markAsFinished()
                    }
                }
            }

            if !audioFinished, let audioInput, let audioOutput {
                if audioInput.isReadyForMoreMediaData {
                    didWork = true
                    if let sample = audioOutput.copyNextSampleBuffer() {
                        guard audioInput.append(sample) else {
                            pipelineError = writer.error ?? SCError.exportFailed
                            break
                        }
                    } else {
                        audioFinished = true
                        audioInput.markAsFinished()
                    }
                }
            }

            if videoFinished && audioFinished { break }

            if !didWork {
                if reader.status == .failed {
                    pipelineError = reader.error ?? SCError.exportFailed
                    break
                }
                if reader.status == .cancelled {
                    pipelineError = SCError.exportCancelled
                    break
                }
                do {
                    try await Task.sleep(nanoseconds: 5_000_000)
                } catch {
                    pipelineError = SCError.exportCancelled
                    break
                }
            }
        }

        if let pipelineError {
            reader.cancelReading()
            writer.cancelWriting()
            throw mapped(pipelineError)
        }

        let readerFailed = reader.status == .failed
        if readerFailed { reader.cancelReading() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }

        if readerFailed { throw SCError.exportFailed }
        guard writer.status == .completed else { throw SCError.exportFailed }
    }

    private static func videoOutputSettings(
        renderSize: CGSize,
        videoBitrate: Int,
        frameRate: Float
    ) -> [String: Any] {
        let useHEVC = deviceSupportsHEVCEncoding()

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: videoBitrate,
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            AVVideoMaxKeyFrameIntervalKey: max(1, Int((frameRate * 2).rounded())),
            AVVideoAllowFrameReorderingKey: true
        ]
        if useHEVC {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel
        } else {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }

        return [
            AVVideoCodecKey: useHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height),
            AVVideoCompressionPropertiesKey: compression
        ]
    }

    // MARK: - Helpers

    private struct AudioParameters {
        let sampleRate: Double
        let channels: Int
    }

    private static func audioParameters(from descriptions: [CMFormatDescription]) -> AudioParameters {
        var sampleRate = 44_100.0
        var channels = 2
        if let description = descriptions.first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            if basic.mSampleRate.isFinite, basic.mSampleRate > 0 { sampleRate = basic.mSampleRate }
            if basic.mChannelsPerFrame > 0 { channels = min(Int(basic.mChannelsPerFrame), 2) }
        }
        return AudioParameters(sampleRate: sampleRate, channels: channels)
    }

    /// The on-screen size of the video once `preferredTransform` is applied, so
    /// portrait recordings stay portrait.
    private static func displaySize(naturalSize: CGSize, transform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    private static func evenPixel(_ value: CGFloat) -> CGFloat {
        let rounded = Int(max(2, value.rounded()))
        return CGFloat(rounded % 2 == 0 ? rounded : rounded - 1)
    }

    private static func makeComposition(
        track: AVAssetTrack,
        transform: CGAffineTransform,
        scale: CGFloat,
        renderSize: CGSize,
        frameRate: Float,
        duration: CMTime
    ) -> AVMutableVideoComposition {
        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(
            value: 1,
            timescale: CMTimeScale(max(1, Int(frameRate.rounded())))
        )
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        // Rotate into display orientation first, then scale into the render size.
        layer.setTransform(
            transform.concatenating(CGAffineTransform(scaleX: scale, y: scale)),
            at: .zero
        )
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }

    private static func deviceSupportsHEVCEncoding() -> Bool {
        AVAssetExportSession.allExportPresets().contains(AVAssetExportPresetHEVCHighestQuality)
    }

    private static func mapped(_ error: Error) -> Error {
        if error is SCError { return error }
        if error is VideoPipelineIssue { return SCError.exportUnavailable }
        return SCError.exportFailed
    }
}

/// Internal signals from the reader/writer pipeline.
enum VideoPipelineIssue: Error, Equatable {
    case pixelFormatUnsupported
}
