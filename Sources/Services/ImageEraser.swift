import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Everything the erase screen asks the engine to do to a photo.
struct ImageEraseRequest {
    var strokes: [EraseStroke]
    var regions: [EraseRegion]
    var style: EraseStyle

    var isEmpty: Bool {
        !strokes.contains(where: { $0.isUsable }) && !regions.contains(where: { $0.isUsable })
    }
}

struct ImageEraseResult {
    let outputURL: URL
    let image: UIImage
    let pixelWidth: Int
    let pixelHeight: Int
    let erasedPixels: Int
    let originalBytes: Int64
    let outputBytes: Int64

    var shareText: String {
        L10n.f("Removed a watermark on a %ld × %ld photo — locally on iPhone, nothing uploaded.",
               pixelWidth, pixelHeight)
    }
}

/// Paints the mask the user drew onto the full-resolution pixels and rebuilds them with
/// `EraseCore`. Purely local: the photo is decoded in memory, rewritten once and saved as
/// a new file. The original is never touched.
enum ImageEraser {
    /// Photos bigger than this are processed at a reduced size so a 48 MP shot cannot
    /// exhaust memory on an older phone.
    static let maximumSide = 4096

    static func erase(url: URL, request: ImageEraseRequest) throws -> ImageEraseResult {
        guard let original = UIImage(contentsOfFile: url.path) else { throw SCError.imageUnreadable }
        guard !request.isEmpty else { throw SCError.nothingToErase }

        let flat = flattened(original, maximumSide: maximumSide)
        guard let cgImage = flat.cgImage else { throw SCError.imageUnreadable }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 1, height > 1 else { throw SCError.imageUnreadable }

        var pixels = try bgraPixels(from: cgImage)
        let mask = EraseCore.renderMask(
            width: width,
            height: height,
            strokes: request.strokes,
            regions: request.regions
        )

        var erased = 0
        for value in mask where value >= 250 { erased += 1 }

        pixels = EraseCore.fill(
            pixels: pixels,
            width: width,
            height: height,
            mask: mask,
            options: EraseCore.Options(style: request.style, texture: true, feather: true)
        )

        guard let output = image(fromBGRA: pixels, width: width, height: height) else {
            throw SCError.eraseFailed
        }

        let outputURL = try writeJPEG(output)
        let resultImage = UIImage(contentsOfFile: outputURL.path) ?? UIImage(cgImage: output)

        return ImageEraseResult(
            outputURL: outputURL,
            image: resultImage,
            pixelWidth: width,
            pixelHeight: height,
            erasedPixels: erased,
            originalBytes: FileStore.size(of: url),
            outputBytes: FileStore.size(of: outputURL)
        )
    }

    // MARK: Pixels

    /// Sniffs the container from the first bytes so the temporary copy keeps its type.
    static func extensionForImageData(_ data: Data) -> String {
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if data.count > 12,
           let header = String(data: data.prefix(12), encoding: .ascii),
           header.contains("ftyp") {
            return "heic"
        }
        return "img"
    }

    /// Bakes the EXIF orientation into the pixels and shrinks very large photos, so the
    /// mask the user painted on screen lands on exactly the same pixels here.
    static func flattened(_ image: UIImage, maximumSide: Int) -> UIImage {
        let pixelWidth = max(1, Int((image.size.width * image.scale).rounded()))
        let pixelHeight = max(1, Int((image.size.height * image.scale).rounded()))
        let longSide = max(pixelWidth, pixelHeight)
        let factor = longSide > maximumSide ? Double(maximumSide) / Double(longSide) : 1
        let target = CGSize(
            width: max(1, (Double(pixelWidth) * factor).rounded()),
            height: max(1, (Double(pixelHeight) * factor).rounded())
        )

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { context in
            context.cgContext.interpolationQuality = .high
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func bgraPixels(from cgImage: CGImage) throws -> [UInt8] {
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: space,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw SCError.imageUnreadable }
        return pixels
    }

    static func image(fromBGRA pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        var mutable = pixels
        return mutable.withUnsafeMutableBytes { raw -> CGImage? in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: space,
                    bitmapInfo: bitmapInfo
                  ) else {
                return nil
            }
            return context.makeImage()
        }
    }

    /// Writes a fresh JPEG: the pixels are already upright, so the orientation tag is 1
    /// and the old EXIF block (including GPS) is dropped along the way.
    static func writeJPEG(_ image: CGImage) throws -> URL {
        let url = FileStore.fileURL(ext: "jpg")
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw SCError.saveFailed
        }
        let properties: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: 0.95,
            kCGImagePropertyOrientation as String: 1
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw SCError.saveFailed }
        return url
    }
}
