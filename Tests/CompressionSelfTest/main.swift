// Standalone self-test for SlimClip's video compressor.
//
// It is not part of the iOS target (project.yml only builds Sources/ and Resources/).
// It exists so the compression pipeline can be exercised against real AVFoundation
// output on a macOS machine or CI runner:
//
//   xcrun swiftc -O -o /tmp/compression-selftest \
//     Tests/CompressionSelfTest/main.swift \
//     Sources/Support/L10n.swift Sources/Support/SCError.swift \
//     Sources/Support/FileStore.swift Sources/Services/VideoCompressor.swift
//   /tmp/compression-selftest
//
// It generates noisy test clips (hard to compress, like a screen recording), then
// checks that compressing them actually shrinks the file, respects the resolution cap,
// keeps portrait clips portrait and keeps or drops the audio track correctly.

import AVFoundation
import Foundation

setvbuf(stdout, nil, _IONBF, 0)

final class FailureList: @unchecked Sendable {
    var items: [String] = []
}
let failures = FailureList()

var currentStage = "startup"
var stageDeadline = Date().addingTimeInterval(240)

func stage(_ name: String, seconds: Double = 240) {
    currentStage = name
    stageDeadline = Date().addingTimeInterval(seconds)
    print("[stage] \(name)")
}

/// Aborts the whole run (naming the stage) instead of hanging a CI job forever.
DispatchQueue.global().async {
    while true {
        Thread.sleep(forTimeInterval: 2)
        if Date() > stageDeadline {
            print("STAGE TIMEOUT during: \(currentStage)")
            exit(4)
        }
    }
}

func check(_ condition: Bool, _ message: String) {
    if condition {
        print("  ok   \(message)")
    } else {
        print("  FAIL \(message)")
        failures.items.append(message)
    }
}

func fileSize(_ url: URL) -> Int64 {
    let values = try? url.resourceValues(forKeys: [.fileSizeKey])
    return Int64(values?.fileSize ?? 0)
}

func fourCC(_ code: FourCharCode) -> String {
    let bytes: [UInt8] = [
        UInt8((code >> 24) & 0xFF), UInt8((code >> 16) & 0xFF),
        UInt8((code >> 8) & 0xFF), UInt8(code & 0xFF)
    ]
    return String(bytes: bytes, encoding: .ascii) ?? "?"
}

func clipError(_ code: Int, _ message: String) -> NSError {
    NSError(domain: "selftest", code: code, userInfo: [NSLocalizedDescriptionKey: message])
}

struct ClipInfo {
    var bytes: Int64 = 0
    var duration: Double = 0
    var naturalSize: CGSize = .zero
    var transform: CGAffineTransform = .identity
    var codec: String = "?"
    var audioCodec: String = "-"
    var hasAudio: Bool = false
    var bitrate: Double = 0

    var displaySize: CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        return CGSize(width: abs(rect.width).rounded(), height: abs(rect.height).rounded())
    }

    var isUpright: Bool {
        abs(transform.b) < 0.001 && abs(transform.c) < 0.001
    }

    var summary: String {
        String(
            format: "%lld B, %dx%d (displayed %dx%d), %@, %.0f bps, audio %@ (%@), %.2fs",
            bytes, Int(naturalSize.width), Int(naturalSize.height),
            Int(displaySize.width), Int(displaySize.height),
            codec, bitrate, hasAudio ? "yes" : "no", audioCodec, duration
        )
    }
}

func inspect(_ url: URL) async throws -> ClipInfo {
    var info = ClipInfo()
    info.bytes = fileSize(url)
    let asset = AVURLAsset(url: url)
    info.duration = try await asset.load(.duration).seconds
    if let track = try await asset.loadTracks(withMediaType: .audio).first {
        info.hasAudio = true
        if let description = try await track.load(.formatDescriptions).first {
            info.audioCodec = fourCC(CMFormatDescriptionGetMediaSubType(description))
        }
    }
    if let track = try await asset.loadTracks(withMediaType: .video).first {
        info.naturalSize = try await track.load(.naturalSize)
        info.transform = try await track.load(.preferredTransform)
        info.bitrate = Double(try await track.load(.estimatedDataRate))
        if let description = try await track.load(.formatDescriptions).first {
            info.codec = fourCC(CMFormatDescriptionGetMediaSubType(description))
        }
    }
    return info
}

// MARK: - Test material

func makeTone(_ url: URL, seconds: Double) throws {
    try? FileManager.default.removeItem(at: url)
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 44_100.0,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ]
    let file = try AVAudioFile(forWriting: url, settings: settings)
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    let frameCount = AVAudioFrameCount(seconds * 44_100)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
        throw clipError(1, "no pcm buffer")
    }
    buffer.frameLength = frameCount
    if let channels = buffer.floatChannelData {
        for index in 0..<Int(frameCount) {
            let value = Float(sin(Double(index) * 2 * .pi * 440 / 44_100)) * 0.25
            channels[0][index] = value
            channels[1][index] = value
        }
    }
    try file.write(from: buffer)
}

/// Video-only noisy clip: random luma keeps the encoder spending bits, so the result
/// behaves like a real screen recording instead of a flat colour.
func makeSilentClip(
    url: URL,
    width: Int,
    height: Int,
    seconds: Double,
    fps: Int32,
    bitrate: Int,
    rotation: CGAffineTransform?
) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: Int(fps),
            AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2
        ]
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    if let rotation { videoInput.transform = rotation }
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: videoInput,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
    )
    writer.add(videoInput)

    guard writer.startWriting() else {
        throw clipError(2, "startWriting: \(String(describing: writer.error))")
    }
    writer.startSession(atSourceTime: .zero)

    let frameCount = Int(seconds * Double(fps))
    guard let pool = adaptor.pixelBufferPool else { throw clipError(5, "no pixel buffer pool") }
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    for frame in 0..<frameCount {
        var waited = 0
        while !videoInput.isReadyForMoreMediaData {
            waited += 1
            if waited > 15_000 {
                throw clipError(10, "video input never ready at frame \(frame)")
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }

        var pixelBuffer: CVPixelBuffer?
        _ = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let buffer = pixelBuffer else { throw clipError(6, "no pixel buffer") }

        _ = CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let planeHeight = CVPixelBufferGetHeight(buffer)
            for row in 0..<planeHeight {
                let rowPointer = base.advanced(by: row * bytesPerRow)
                var state = seed &+ UInt64(row) &* 0x2545_F491_4F6C_DD1D
                var offset = 0
                while offset + 8 <= bytesPerRow {
                    state ^= state << 13
                    state ^= state >> 7
                    state ^= state << 17
                    rowPointer.storeBytes(of: state, toByteOffset: offset, as: UInt64.self)
                    offset += 8
                }
            }
        }
        let planeCount = CVPixelBufferGetPlaneCount(buffer)
        if planeCount > 1 {
            for plane in 1..<planeCount {
                if let planeBase = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                    let planeHeight = CVPixelBufferGetHeightOfPlane(buffer, plane)
                    let planeBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
                    memset(planeBase, 128, planeHeight * planeBytesPerRow)
                }
            }
        }
        _ = CVPixelBufferUnlockBaseAddress(buffer, [])
        seed = seed &* 2_862_933_555_777_941_757 &+ 3_037_000_493

        guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps)) else {
            throw clipError(7, "video append: \(String(describing: writer.error))")
        }
    }
    videoInput.markAsFinished()

    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        writer.finishWriting { continuation.resume() }
    }
    guard writer.status == .completed else {
        throw clipError(8, "generate: \(String(describing: writer.error))")
    }
}

/// Adds an audio track without touching the video: a composition with the video track
/// and the tone, exported with the passthrough preset (no re-encode). AVFoundation does
/// the muxing itself, which avoids hand-interleaving two writer inputs.
func addAudioTrack(video: URL, tone: URL, output: URL) async throws {
    try? FileManager.default.removeItem(at: output)
    let videoAsset = AVURLAsset(url: video)
    let toneAsset = AVURLAsset(url: tone)
    guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
        throw clipError(11, "no video track to mux")
    }
    guard let audioTrack = try await toneAsset.loadTracks(withMediaType: .audio).first else {
        throw clipError(12, "no audio track to mux")
    }
    let videoDuration = try await videoAsset.load(.duration)
    let audioDuration = try await toneAsset.load(.duration)
    let range = CMTimeRange(start: .zero, duration: CMTimeMinimum(videoDuration, audioDuration))
    let transform = try await videoTrack.load(.preferredTransform)

    let composition = AVMutableComposition()
    guard let compositionVideo = composition.addMutableTrack(
        withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
    ), let compositionAudio = composition.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
    ) else {
        throw clipError(13, "could not build the composition")
    }
    try compositionVideo.insertTimeRange(range, of: videoTrack, at: .zero)
    try compositionAudio.insertTimeRange(range, of: audioTrack, at: .zero)
    compositionVideo.preferredTransform = transform

    guard let session = AVAssetExportSession(
        asset: composition, presetName: AVAssetExportPresetPassthrough
    ) else {
        throw clipError(14, "no passthrough export session")
    }
    session.outputURL = output
    session.outputFileType = .mov
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        session.exportAsynchronously { continuation.resume() }
    }
    guard session.status == .completed else {
        throw clipError(15, "mux failed: \(String(describing: session.error))")
    }
}

// MARK: - One compression round trip

@discardableResult
func compressAndInspect(
    _ label: String,
    source: URL,
    preset: CompressionPreset
) async throws -> (before: ClipInfo, after: ClipInfo)? {
    print("\n-- \(label) / \(preset.rawValue) --")
    let before = try await inspect(source)
    print("  source: \(before.summary)")

    final class Box: @unchecked Sendable { var value = 0.0 }
    let progressBox = Box()

    let started = Date()
    do {
        let result = try await VideoCompressor.compress(source: source, preset: preset) { value in
            progressBox.value = max(progressBox.value, value)
        }
        let took = Date().timeIntervalSince(started)
        let after = try await inspect(result.outputURL)
        let ratio = before.bytes > 0 ? Double(after.bytes) / Double(before.bytes) : 1
        print(String(format: "  output: %@ | %.0f%% of source | %.1fs | progress %.2f",
                     after.summary, ratio * 100, took, progressBox.value))
        print("  result struct: \(result.originalBytes) -> \(result.compressedBytes) B, isSmaller \(result.isSmaller), saved \(Int(result.savedFraction * 100))%")
        check(result.compressedBytes == after.bytes, "result size matches the file on disk")
        check(progressBox.value >= 0.99, "progress reached 1.0")
        return (before, after)
    } catch {
        print("  FAIL compress threw: \(error)")
        failures.items.append("\(label)/\(preset.rawValue): \(error)")
        return nil
    }
}

// MARK: - Scenarios

let workDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("slimclip-selftest", isDirectory: true)
try? FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)

stage("tone")
let toneURL = workDirectory.appendingPathComponent("tone.wav")
try makeTone(toneURL, seconds: 12)

// 1. The reported bug: a screen-recording-like clip (noisy, so the encoder really uses
//    its bitrate) at ~3.8 Mbps, balanced 720p.
stage("generate landscape 1080p", seconds: 420)
let silentLandscape = workDirectory.appendingPathComponent("landscape-silent.mp4")
try await makeSilentClip(url: silentLandscape, width: 1920, height: 1080, seconds: 8, fps: 30,
                         bitrate: 3_770_000, rotation: nil)
let landscapeURL = workDirectory.appendingPathComponent("landscape.mov")
try await addAudioTrack(video: silentLandscape, tone: toneURL, output: landscapeURL)

stage("compress landscape balanced", seconds: 420)
if let pair = try await compressAndInspect("landscape 1080p", source: landscapeURL, preset: .balanced) {
    check(pair.before.hasAudio, "test source really has an audio track")
    check(pair.after.bytes < pair.before.bytes, "balanced output is smaller than the source")
    check(Double(pair.after.bytes) < Double(pair.before.bytes) * 0.75, "balanced output is well under the source (<75%)")
    check(max(pair.after.displaySize.width, pair.after.displaySize.height) <= 1280, "balanced long edge capped at 1280")
    check(pair.after.hasAudio, "balanced keeps the audio track")
    check(abs(pair.after.duration - pair.before.duration) < 0.5, "balanced keeps the duration")
    check(pair.after.isUpright, "balanced output needs no rotation metadata")
}

// 2. Same clip at the other two steps.
stage("compress landscape high", seconds: 420)
if let pair = try await compressAndInspect("landscape 1080p", source: landscapeURL, preset: .high) {
    check(pair.after.bytes < pair.before.bytes, "high output is smaller than the source")
    check(max(pair.after.displaySize.width, pair.after.displaySize.height) <= 1920, "high long edge capped at 1920")
}
stage("compress landscape small", seconds: 420)
if let pair = try await compressAndInspect("landscape 1080p", source: landscapeURL, preset: .small) {
    check(pair.after.bytes < pair.before.bytes, "small output is smaller than the source")
    check(max(pair.after.displaySize.width, pair.after.displaySize.height) <= 854, "small long edge capped at 854")
}

// 3. A portrait clip stored landscape with a 90° transform must stay portrait.
stage("generate portrait", seconds: 420)
let silentPortrait = workDirectory.appendingPathComponent("portrait-silent.mp4")
let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
try await makeSilentClip(url: silentPortrait, width: 1920, height: 1080, seconds: 5, fps: 30,
                         bitrate: 6_000_000, rotation: rotation)
let portraitURL = workDirectory.appendingPathComponent("portrait.mov")
try await addAudioTrack(video: silentPortrait, tone: toneURL, output: portraitURL)

stage("compress portrait", seconds: 420)
if let pair = try await compressAndInspect("portrait 1080x1920", source: portraitURL, preset: .balanced) {
    check(pair.before.displaySize == CGSize(width: 1080, height: 1920), "source really is portrait on screen")
    check(pair.after.displaySize == CGSize(width: 720, height: 1280), "portrait output is 720x1280")
    check(pair.after.isUpright, "portrait output is stored upright (no rotation needed)")
    check(pair.after.bytes < pair.before.bytes, "portrait output is smaller than the source")
    check(pair.after.hasAudio, "portrait keeps the audio track")
}

// 4. A tiny source must not be scaled up, and a silent clip must not fail.
stage("generate silent", seconds: 300)
let silentURL = workDirectory.appendingPathComponent("silent-small.mp4")
try await makeSilentClip(url: silentURL, width: 640, height: 360, seconds: 4, fps: 30,
                         bitrate: 700_000, rotation: nil)

stage("compress silent", seconds: 300)
if let pair = try await compressAndInspect("silent 640x360", source: silentURL, preset: .high) {
    check(pair.after.displaySize == CGSize(width: 640, height: 360), "a small clip is not scaled up")
    check(!pair.after.hasAudio, "no audio track is invented for a silent clip")
    check(pair.after.bytes < pair.before.bytes, "silent output is smaller than the source")
}

stage("summary")
print("\n================ RESULT ================")
if failures.items.isEmpty {
    print("ALL CHECKS PASSED")
} else {
    print("\(failures.items.count) FAILED CHECK(S):")
    for failure in failures.items { print(" - \(failure)") }
}
exit(failures.items.isEmpty ? 0 : 1)
