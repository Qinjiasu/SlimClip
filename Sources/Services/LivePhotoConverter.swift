import AVFoundation
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Live Photo handling, 100% on device:
/// – pulls the paired video out of a Live Photo (`PHAssetResourceManager`),
/// – turns any of those clips into an animated GIF with ImageIO.
enum LivePhotoConverter {
    /// Fetches the underlying `PHAsset`, but only when it really is a Live Photo.
    static func livePhotoAsset(identifier: String) -> PHAsset? {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil)
        guard let asset = fetched.firstObject else { return nil }
        guard asset.mediaSubtypes.contains(.photoLive) else { return nil }
        return asset
    }

    /// Exports the short video that is embedded in a Live Photo.
    static func exportPairedVideo(asset: PHAsset) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let videoResource = resources.first(where: { $0.type == .pairedVideo }) else {
            throw SCError.noLivePhotoVideo
        }

        let outputURL = FileStore.fileURL(ext: "mov")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: videoResource, toFile: outputURL, options: options) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        return outputURL
    }

    /// Samples frames with AVAssetImageGenerator and writes a looping GIF.
    static func makeGIF(
        from videoURL: URL,
        frameLimit: Int = 20,
        maxPixel: CGFloat = 480,
        progress: @escaping (Double) -> Void
    ) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration)
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0.05 else { throw SCError.unreadableMedia }

        let frameCount = max(6, min(frameLimit, Int((seconds * 8).rounded())))
        let delay = seconds / Double(frameCount)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)

        var frames: [CGImage] = []
        for index in 0..<frameCount {
            let time = CMTime(
                seconds: seconds * Double(index) / Double(frameCount),
                preferredTimescale: 600
            )
            if let sample = try? await generator.image(at: time) {
                frames.append(sample.image)
            }
            progress(Double(index + 1) / Double(frameCount + 1))
        }
        guard !frames.isEmpty else { throw SCError.imageUnreadable }

        let outputURL = FileStore.fileURL(ext: "gif")
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw SCError.metadataWriteFailed
        }

        let loopProperties: [String: Any] = [kCGImagePropertyGIFLoopCount as String: 0]
        CGImageDestinationSetProperties(
            destination,
            [kCGImagePropertyGIFDictionary as String: loopProperties] as CFDictionary
        )

        let frameProperties: [String: Any] = [
            kCGImagePropertyGIFDelayTime as String: delay,
            kCGImagePropertyGIFUnclampedDelayTime as String: delay
        ]
        let frameDictionary = [kCGImagePropertyGIFDictionary as String: frameProperties] as CFDictionary

        for frame in frames {
            CGImageDestinationAddImage(destination, frame, frameDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw SCError.metadataWriteFailed
        }

        progress(1)
        return outputURL
    }
}
