import AVFoundation
import CoreMedia
import Foundation
import UIKit
import VideoToolbox

/// What to cover on every frame of the video.
struct VideoEraseRequest {
    var strokes: [EraseStroke]
    var region: EraseRegion?
    var style: EraseStyle
    /// Output ceiling: the frame is never scaled above this.
    var preset: CompressionPreset

    init(strokes: [EraseStroke] = [], region: EraseRegion? = nil, style: EraseStyle = .smart, preset: CompressionPreset = .high) {
        self.strokes = strokes
        self.region = region
        self.style = style
        self.preset = preset
    }

    var regions: [EraseRegion] {
        guard let region, region.normalised().isUsable else { return [] }
        return [region]
    }

    var isEmpty: Bool {
        !strokes.contains(where: { $0.isUsable }) && regions.isEmpty
    }
}

struct VideoEraseResult {
    let outputURL: URL
    let originalBytes: Int64
    let outputBytes: Int64
    let duration: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let poster: UIImage?

    var savedBytes: Int64 { max(0, originalBytes - outputBytes) }
}

/// Removes a fixed logo / date stamp from every frame of a video, offline.
///
/// Frames are read through a video composition, which bakes `preferredTransform` in, so
/// the mask drawn on the upright preview lines up with what is encoded. The masked
/// pixels are rebuilt on the CPU (the same `EraseCore` used for photos) and the frame is
/// handed straight to the writer; audio is re-encoded to AAC at the original rate, so the
/// track survives and the result plays like the original.
enum WatermarkVideoEraser {
    /// Frames per mask: the mask is identical for every frame, so it is built once.
    static func erase(
        source: URL,
        request: VideoEraseRequest,
        progress: @escaping (Double) -> Void
    ) async throws -> VideoEraseResult {
        guard !request.isEmpty else { throw SCError.nothingToErase }

        let asset = AVURLAsset(
            url: source,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        )
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw SCError.noVideoTrack
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first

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

        let display = displaySize(naturalSize: naturalSize, transform: transform)
        guard display.width >= 4, display.height >= 4 else { throw SCError.unreadableMedia }

        let scale = min(1, request.preset.maxLongEdge / max(display.width, display.height))
        let renderSize = CGSize(
            width: evenPixel(display.width * scale),
            height: evenPixel(display.height * scale)
        )
        let frameRate = nominalFrameRate.isFinite && nominalFrameRate >= 1 ? nominalFrameRate : 30
        let sourceBitrate: Int
        if estimatedDataRate.isFinite, estimatedDataRate > 0 {
            sourceBitrate = Int(estimatedDataRate)
        } else {
            sourceBitrate = Int(Double(originalBytes) * 8 / seconds)
        }

        let width = Int(renderSize.width)
        let height = Int(renderSize.height)
        let renderMask = EraseCore.renderMask(
            width: width,
            height: height,
            strokes: request.strokes,
            regions: request.regions
        )
        guard let box = EraseCore.bounds(of: renderMask, width: width, height: height) else {
            throw SCError.nothingToErase
        }

        // One rectangle that covers the mark plus context for the fill to read from.
        let span = max(box.x1 - box.x0 + 1, box.y1 - box.y0 + 1)
        let contextPixels = Int(min(max(32.0, Double(span) * 1.2), Double(max(width, height))))
        let rx0 = max(0, box.x0 - contextPixels)
        let ry0 = max(0, box.y0 - contextPixels)
        let rx1 = min(width - 1, box.x1 + contextPixels)
        let ry1 = min(height - 1, box.y1 + contextPixels)
        let rectW = rx1 - rx0 + 1
        let rectH = ry1 - ry0 + 1
        guard rectW > 1, rectH > 1 else { throw SCError.nothingToErase }

        var rectMask = [UInt8](repeating: 0, count: rectW * rectH)
        for y in 0..<rectH {
            let srcStart = (ry0 + y) * width + rx0
            let dstStart = y * rectW
            rectMask.replaceSubrange(dstStart..<(dstStart + rectW), with: renderMask[srcStart..<(srcStart + rectW)])
        }

        let composition = makeComposition(
            track: videoTrack,
            transform: transform,
            scale: scale,
            renderSize: renderSize,
            frameRate: frameRate,
            duration: CMTime(seconds: seconds, preferredTimescale: 600)
        )

        var audioDescriptions: [CMFormatDescription] = []
        if let audioTrack {
            audioDescriptions = try await audioTrack.load(.formatDescriptions)
        }
        let audio = audioTrack == nil ? nil : audioParameters(from: audioDescriptions)

        let outputURL = FileStore.fileURL(ext: "mp4")
        try? FileManager.default.removeItem(at: outputURL)

        try await run(
            asset: asset,
            videoTrack: videoTrack,
            audioTrack: audioTrack,
            composition: composition,
            renderSize: renderSize,
            videoBitrate: request.preset.videoBitrate(forSourceBitrate: sourceBitrate),
            frameRate: frameRate,
            seconds: seconds,
            audio: audio,
            style: request.style,
            rect: (x: rx0, y: ry0, w: rectW, h: rectH),
            rectMask: rectMask,
            outputURL: outputURL,
            progress: progress
        )

        let outputBytes = FileStore.size(of: outputURL)
        guard outputBytes > 0 else { throw SCError.eraseFailed }

        return VideoEraseResult(
            outputURL: outputURL,
            originalBytes: originalBytes,
            outputBytes: outputBytes,
            duration: seconds,
            pixelWidth: width,
            pixelHeight: height,
            poster: posterFrame(of: outputURL)
        )
    }

    // MARK: Pipeline

    private struct AudioParameters {
        let sampleRate: Double
        let channels: Int
    }

    private static func run(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        composition: AVMutableVideoComposition,
        renderSize: CGSize,
        videoBitrate: Int,
        frameRate: Float,
        seconds: Double,
        audio: AudioParameters?,
        style: EraseStyle,
        rect: (x: Int, y: Int, w: Int, h: Int),
        rectMask: [UInt8],
        outputURL: URL,
        progress: @escaping (Double) -> Void
    ) async throws {
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw SCError.exportUnavailable
        }

        // BGRA: the erase engine works on 4-byte pixels and writes three of them back.
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        videoOutput.videoComposition = composition
        // Each frame is rewritten in place, so the reader must hand out its own copy:
        // the writer keeps a buffer until it encodes it, and a recycled buffer would
        // leak the next frame's pixels into the one before it.
        videoOutput.alwaysCopiesSampleData = true
        guard reader.canAdd(videoOutput) else { throw SCError.exportUnavailable }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack, let audio {
            let pcm: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channels
            ]
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcm)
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

        let videoSettings = outputSettings(
            renderSize: renderSize,
            videoBitrate: videoBitrate,
            frameRate: frameRate
        )
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw SCError.exportUnavailable
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = .identity
        guard writer.canAdd(videoInput) else { throw SCError.exportUnavailable }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if let audio, audioOutput != nil {
            let aac: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channels,
                AVEncoderBitRateKey: 128_000
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard writer.startWriting() else { throw SCError.exportFailed }
        writer.startSession(atSourceTime: .zero)

        guard reader.startReading() else {
            reader.cancelReading()
            writer.cancelWriting()
            throw SCError.exportFailed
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
        // A stuck encoder must never leave the user on a spinner forever.
        let deadline = Date().addingTimeInterval(15 * 60)

        while true {
            if Date() > deadline {
                pipelineError = SCError.exportFailed
                break
            }
            var didWork = false

            if !videoFinished, videoInput.isReadyForMoreMediaData {
                didWork = true
                if let sample = videoOutput.copyNextSampleBuffer() {
                    erase(sample: sample, style: style, rect: rect, rectMask: rectMask)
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
        report(1)
    }

    /// Rebuilds the marked pixels of one frame in place.
    private static func erase(
        sample: CMSampleBuffer,
        style: EraseStyle,
        rect: (x: Int, y: Int, w: Int, h: Int),
        rectMask: [UInt8]
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let bufferWidth = CVPixelBufferGetWidth(buffer)
        let bufferHeight = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        guard rect.x >= 0, rect.y >= 0,
              rect.x + rect.w <= bufferWidth,
              rect.y + rect.h <= bufferHeight else { return }

        // Copy just the working rectangle out, rebuild it, copy it back. Everything
        // outside the mask comes back unchanged, so the whole rectangle is rewritten.
        let rowBytes = rect.w * 4
        var pixels = [UInt8](repeating: 0, count: rect.w * rect.h * 4)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<rect.h {
            let row = bytes + (rect.y + y) * bytesPerRow + rect.x * 4
            pixels.replaceSubrange(
                (y * rowBytes)..<((y + 1) * rowBytes),
                with: UnsafeBufferPointer(start: row, count: rowBytes)
            )
        }

        let filled = EraseCore.fill(
            pixels: pixels,
            width: rect.w,
            height: rect.h,
            mask: rectMask,
            options: EraseCore.Options(style: style, texture: false, feather: true)
        )

        filled.withUnsafeBufferPointer { source in
            guard let start = source.baseAddress else { return }
            for y in 0..<rect.h {
                let row = bytes + (rect.y + y) * bytesPerRow + rect.x * 4
                row.update(from: start.advanced(by: y * rowBytes), count: rowBytes)
            }
        }
    }

    // MARK: Helpers

    private static func outputSettings(renderSize: CGSize, videoBitrate: Int, frameRate: Float) -> [String: Any] {
        let useHEVC = AVAssetExportSession.allExportPresets().contains(AVAssetExportPresetHEVCHighestQuality)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: videoBitrate,
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            AVVideoMaxKeyFrameIntervalKey: max(1, Int((frameRate * 2).rounded())),
            AVVideoAllowFrameReorderingKey: true
        ]
        compression[AVVideoProfileLevelKey] = useHEVC
            ? kVTProfileLevel_HEVC_Main_AutoLevel
            : AVVideoProfileLevelH264HighAutoLevel
        return [
            AVVideoCodecKey: useHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height),
            AVVideoCompressionPropertiesKey: compression
        ]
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
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, Int(frameRate.rounded()))))
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform.concatenating(CGAffineTransform(scaleX: scale, y: scale)), at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }

    private static func posterFrame(of url: URL) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 900, height: 900)
        let time = CMTime(seconds: 0.15, preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func mapped(_ error: Error) -> Error {
        if error is SCError { return error }
        return SCError.exportFailed
    }
}
