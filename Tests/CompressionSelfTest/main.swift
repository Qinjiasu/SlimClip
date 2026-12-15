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

var failures: [String] = []
var currentStage = "startup"
var stageDeadline = Date().addingTimeInterval(240)

func stage(_ name: String, seconds: Double = 240) {
    currentStage = name
    stageDeadline = Date().addingTimeInterval(seconds)
    print("[stage] \(name)")
}

/// Aborts the whole run (with a named stage) instead of hanging a CI job forever.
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
        failures.append(message)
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

struct ClipInfo {
    var bytes: Int64 = 0
    var duration: Double = 0
    var naturalSize: CGSize = .zero
    var transform: CGAffineTransform = .identity
    var codec: String = "?"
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
            format: "%lld B, %dx%d (displayed %dx%d), %@, %.0f bps, audio %@, %.2fs",
            bytes, Int(naturalSize.width), Int(naturalSize.height),
            Int(displaySize.width), Int(displaySize.height),
            codec, bitrate, hasAudio ? "yes" : "no", duration
        )
    }
}

func inspect(_ url: URL) async throws -> ClipInfo {
    var info = ClipInfo()
    info.bytes = fileSize(url)
    let asset = AVURLAsset(url: url)
    info.duration = try await asset.load(.duration).seconds
    info.hasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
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
        throw NSError(domain: "selftest", code: 1)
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

/// Builds a noisy clip: random luma keeps the encoder spending its whole bitrate, so the
/// result behaves like a real screen recording instead of a flat colour.
///
/// Video frames are appended first and audio is only allowed to catch up to the frame
/// just written — feeding one whole track ahead of the other deadlocks AVAssetWriter.
func makeClip(
    url: URL,
    width: Int,
    height: Int,
    seconds: Double,
    fps: Int32,
    bitrate: Int,
    rotation: CGAffineTransform?,
    audio: URL?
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

    var audioInput: AVAssetWriterInput?
    var audioReader: AVAssetReader?
    var audioOutput: AVAssetReaderTrackOutput?
    if let audio {
        let audioAsset = AVURLAsset(url: audio)
        if let track = try await audioAsset.loadTracks(withMediaType: .audio).first {
            let reader = try AVAssetReader(asset: audioAsset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 44_100.0,
                AVNumberOfChannelsKey: 2
            ])
            if reader.canAdd(output) {
                reader.add(output)
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44_100.0,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 128_000
                ])
                writer.add(input)
                audioInput = input
                audioReader = reader
                audioOutput = output
            }
        }
    }

    guard writer.startWriting() else {
        throw NSError(domain: "selftest", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "startWriting: \(String(describing: writer.error))"])
    }
    writer.startSession(atSourceTime: .zero)

    var audioSample: CMSampleBuffer?
    var audioDone = (audioInput == nil)
    if let audioReader {
        guard audioReader.startReading() else {
            throw NSError(domain: "selftest", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "audio reader: \(String(describing: audioReader.error))"])
        }
        audioSample = audioOutput?.copyNextSampleBuffer()
        if audioSample == nil {
            audioDone = true
            audioInput?.markAsFinished()
        }
    }

    func pumpAudio(upTo time: Double) async throws {
        while !audioDone, let input = audioInput, let sample = audioSample {
            let stamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            if stamp.isFinite, stamp > time { break }
            var waited = 0
            while !input.isReadyForMoreMediaData {
                waited += 1
                if waited > 4000 {
                    throw NSError(domain: "selftest", code: 9,
                                  userInfo: [NSLocalizedDescriptionKey: "audio input never ready at \(time)"])
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard input.append(sample) else {
                throw NSError(domain: "selftest", code: 4,
                              userInfo: [NSLocalizedDescriptionKey: "audio append: \(String(describing: writer.error))"])
            }
            audioSample = audioOutput?.copyNextSampleBuffer()
            if audioSample == nil {
                audioDone = true
                input.markAsFinished()
            }
        }
    }

    let frameCount = Int(seconds * Double(fps))
    guard let pool = adaptor.pixelBufferPool else {
        throw NSError(domain: "selftest", code: 5,
                      userInfo: [NSLocalizedDescriptionKey: "no pixel buffer pool"])
    }
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    for frame in 0..<frameCount {
        var waited = 0
        while !videoInput.isReadyForMoreMediaData {
            waited += 1
            if waited > 5000 {
                throw NSError(domain: "selftest", code: 10,
                              userInfo: [NSLocalizedDescriptionKey: "video input never ready at frame \(frame)"])
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }

        var pixelBuffer: CVPixelBuffer?
        _ = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let buffer = pixelBuffer else {
            throw NSError(domain: "selftest", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: "no pixel buffer"])
        }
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
            throw NSError(domain: "selftest", code: 7,
                          userInfo: [NSLocalizedDescriptionKey: "video append: \(String(describing: writer.error))"])
        }

        // Audio may only catch up to the frame that was just written.
        try await pumpAudio(upTo: Double(frame) / Double(fps))
    }
    videoInput.markAsFinished()
    try await pumpAudio(upTo: .infinity)

    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        writer.finishWriting { continuation.resume() }
    }
    guard writer.status == .completed else {
        throw NSError(domain: "selftest", code: 8,
                      userInfo: [NSLocalizedDescriptionKey: "generate: \(String(describing: writer.error))"])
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
        failures.append("\(label)/\(preset.rawValue): \(error)")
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

// 1. The reported bug: a ~3.7 Mbps screen-recording-like clip, balanced 720p.
stage("generate landscape 1080p")
let landscapeURL = workDirectory.appendingPathComponent("landscape.mp4")
try await makeClip(url: landscapeURL, width: 1920, height: 1080, seconds: 10, fps: 30,
                   bitrate: 3_770_000, rotation: nil, audio: toneURL)

stage("compress landscape balanced", seconds: 420)
if let pair = try await compressAndInspect("landscape 3.7 Mbps", source: landscapeURL, preset: .balanced) {
    check(pair.after.bytes < pair.before.bytes, "balanced output is smaller than the source")
    check(Double(pair.after.bytes) < Double(pair.before.bytes) * 0.75, "balanced output is well under the source (<75%)")
    check(max(pair.after.displaySize.width, pair.after.displaySize.height) <= 1280, "balanced long edge capped at 1280")
    check(pair.after.hasAudio, "balanced keeps the audio track")
    check(abs(pair.after.duration - pair.before.duration) < 0.5, "balanced keeps the duration")
    check(pair.after.isUpright, "balanced output needs no rotation metadata")
}

// 2. Same clip at the other two steps.
stage("compress landscape high", seconds: 420)
if let pair = try await compressAndInspect("landscape 3.7 Mbps", source: landscapeURL, preset: .high) {
    check(pair.after.bytes < pair.before.bytes, "high output is smaller than the source")
    check(max(pair.after.displaySize.width, pair.after.displaySize.height) <= 1920, "high long edge capped at 1920")
}
stage("compress landscape small", seconds: 420)
if let pair = try await compressAndInspect("landscape 3.7 Mbps", source: landscapeURL, preset: .small) {
    check(pair.after.bytes < pair.before.bytes, "small output is smaller than the source")
    check(max(pair.after.displaySize.width, pair.after.displaySize.height) <= 854, "small long edge capped at 854")
}

// 3. A portrait clip stored landscape with a 90° transform must stay portrait.
stage("generate portrait")
let portraitURL = workDirectory.appendingPathComponent("portrait.mp4")
let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
try await makeClip(url: portraitURL, width: 1920, height: 1080, seconds: 6, fps: 30,
                   bitrate: 6_000_000, rotation: rotation, audio: toneURL)

stage("compress portrait", seconds: 420)
if let pair = try await compressAndInspect("portrait 1080x1920", source: portraitURL, preset: .balanced) {
    check(pair.before.displaySize == CGSize(width: 1080, height: 1920), "source really is portrait on screen")
    check(pair.after.displaySize == CGSize(width: 720, height: 1280), "portrait output is 720x1280")
    check(pair.after.isUpright, "portrait output is stored upright (no rotation needed)")
    check(pair.after.bytes < pair.before.bytes, "portrait output is smaller than the source")
    check(pair.after.hasAudio, "portrait keeps the audio track")
}

// 4. A tiny source must not be scaled up, and a silent clip must not fail.
stage("generate silent")
let silentURL = workDirectory.appendingPathComponent("silent-small.mp4")
try await makeClip(url: silentURL, width: 640, height: 360, seconds: 5, fps: 30,
                   bitrate: 700_000, rotation: nil, audio: nil)

stage("compress silent", seconds: 420)
if let pair = try await compressAndInspect("silent 640x360", source: silentURL, preset: .high) {
    check(pair.after.displaySize == CGSize(width: 640, height: 360), "a small clip is not scaled up")
    check(!pair.after.hasAudio, "no audio track is invented for a silent clip")
    check(pair.after.bytes < pair.before.bytes, "silent output is smaller than the source")
}

stage("summary")
print("\n================ RESULT ================")
if failures.isEmpty {
    print("ALL CHECKS PASSED")
} else {
    print("\(failures.count) FAILED CHECK(S):")
    for failure in failures { print(" - \(failure)") }
}
exit(failures.isEmpty ? 0 : 1)
