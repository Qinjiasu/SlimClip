import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct PrivacyFinding: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let detail: String
    let systemImage: String
}

struct PrivacyReport {
    let findings: [PrivacyFinding]
    let pixelWidth: Int
    let pixelHeight: Int

    var isClean: Bool { findings.isEmpty }

    var dimensionText: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "—" }
        return "\(pixelWidth) × \(pixelHeight)"
    }
}

struct ScrubbedImage {
    let outputURL: URL
    let originalReport: PrivacyReport
    let cleanReport: PrivacyReport
    let originalBytes: Int64
    let cleanedBytes: Int64
}

/// Reads and removes the metadata phones quietly attach to photos:
/// GPS coordinates, camera and lens model, serial numbers, capture date,
/// software tags and IPTC/XMP blocks. One decode, one JPEG write, and the
/// orientation is carried over so the photo never turns sideways.
enum PrivacyScrubber {
    private enum Key {
        static let gps = kCGImagePropertyGPSDictionary as String
        static let gpsLatitude = kCGImagePropertyGPSLatitude as String
        static let gpsLatitudeRef = kCGImagePropertyGPSLatitudeRef as String
        static let gpsLongitude = kCGImagePropertyGPSLongitude as String
        static let gpsLongitudeRef = kCGImagePropertyGPSLongitudeRef as String
        static let gpsAltitude = kCGImagePropertyGPSAltitude as String

        static let tiff = kCGImagePropertyTIFFDictionary as String
        static let tiffMake = kCGImagePropertyTIFFMake as String
        static let tiffModel = kCGImagePropertyTIFFModel as String
        static let tiffSoftware = kCGImagePropertyTIFFSoftware as String
        static let tiffArtist = kCGImagePropertyTIFFArtist as String

        static let exif = kCGImagePropertyExifDictionary as String
        static let exifDateOriginal = kCGImagePropertyExifDateTimeOriginal as String
        static let exifLensModel = kCGImagePropertyExifLensModel as String
        static let exifBodySerial = kCGImagePropertyExifBodySerialNumber as String
        static let exifUserComment = kCGImagePropertyExifUserComment as String

        static let iptc = kCGImagePropertyIPTCDictionary as String
        static let exifAux = kCGImagePropertyExifAuxDictionary as String
        static let photoshop = kCGImageProperty8BIMDictionary as String

        static let orientation = kCGImagePropertyOrientation as String
        static let profileName = kCGImagePropertyProfileName as String
        static let pixelWidth = kCGImagePropertyPixelWidth as String
        static let pixelHeight = kCGImagePropertyPixelHeight as String
    }

    static func inspect(url: URL) throws -> PrivacyReport {
        let properties = try readProperties(url: url)
        var findings: [PrivacyFinding] = []

        if let gps = properties[Key.gps] as? [String: Any], !gps.isEmpty {
            var parts: [String] = []
            if let latitude = gps[Key.gpsLatitude] as? Double,
               let latitudeRef = gps[Key.gpsLatitudeRef] as? String {
                parts.append(String(format: "%.5f°%@", latitude, latitudeRef))
            }
            if let longitude = gps[Key.gpsLongitude] as? Double,
               let longitudeRef = gps[Key.gpsLongitudeRef] as? String {
                parts.append(String(format: "%.5f°%@", longitude, longitudeRef))
            }
            if let altitude = gps[Key.gpsAltitude] as? Double, altitude != 0 {
                parts.append(String(format: "%.0f m", altitude))
            }
            let detail = parts.isEmpty ? L10n.t("Location tags embedded in the file") : parts.joined(separator: "  ·  ")
            findings.append(PrivacyFinding(title: L10n.t("GPS location"), detail: detail, systemImage: "location.fill"))
        }

        if let tiff = properties[Key.tiff] as? [String: Any] {
            let camera = [tiff[Key.tiffMake] as? String, tiff[Key.tiffModel] as? String]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !camera.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Camera model"), detail: camera, systemImage: "camera.fill"))
            }
            if let software = tiff[Key.tiffSoftware] as? String, !software.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Software tag"), detail: software, systemImage: "wand.and.stars"))
            }
            if let artist = tiff[Key.tiffArtist] as? String, !artist.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Author"), detail: artist, systemImage: "person.fill"))
            }
        }

        if let exif = properties[Key.exif] as? [String: Any] {
            if let date = exif[Key.exifDateOriginal] as? String, !date.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Date taken"), detail: date, systemImage: "calendar"))
            }
            if let lens = exif[Key.exifLensModel] as? String, !lens.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Lens"), detail: lens, systemImage: "camera.aperture"))
            }
            if let serial = exif[Key.exifBodySerial] as? String, !serial.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Camera serial"), detail: serial, systemImage: "number"))
            }
            if let comment = exif[Key.exifUserComment] as? String, !comment.isEmpty {
                findings.append(PrivacyFinding(title: L10n.t("Embedded comment"), detail: comment, systemImage: "text.bubble.fill"))
            }
        }

        if let iptc = properties[Key.iptc] as? [String: Any], !iptc.isEmpty {
            findings.append(PrivacyFinding(
                title: L10n.t("IPTC tags"),
                detail: L10n.f("%ld fields (author, caption, keywords)", iptc.count),
                systemImage: "tag.fill"
            ))
        }

        if let aux = properties[Key.exifAux] as? [String: Any], !aux.isEmpty {
            findings.append(PrivacyFinding(
                title: L10n.t("Lens & body data"),
                detail: L10n.f("%ld auxiliary fields", aux.count),
                systemImage: "camera.metering.center.weighted"
            ))
        }

        if let photoshop = properties[Key.photoshop] as? [String: Any], !photoshop.isEmpty {
            findings.append(PrivacyFinding(
                title: L10n.t("Photoshop resource block"),
                detail: L10n.f("%ld fields", photoshop.count),
                systemImage: "square.stack.3d.up.fill"
            ))
        }

        let width = (properties[Key.pixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[Key.pixelHeight] as? NSNumber)?.intValue ?? 0

        return PrivacyReport(findings: findings, pixelWidth: width, pixelHeight: height)
    }

    static func scrub(url: URL) throws -> ScrubbedImage {
        let properties = try readProperties(url: url)
        let originalReport = try inspect(url: url)

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw SCError.imageUnreadable
        }

        let orientation = (properties[Key.orientation] as? NSNumber)?.uint32Value ?? 1

        guard let mutableData = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(
                mutableData,
                UTType.jpeg.identifier as CFString,
                1,
                nil
              ) else {
            throw SCError.metadataWriteFailed
        }

        // Only orientation (so the photo doesn't turn sideways) and the original
        // colour profile are carried over. Every other tag is dropped.
        var cleanProperties: [String: Any] = [
            Key.orientation: orientation,
            kCGImageDestinationLossyCompressionQuality as String: 0.95
        ]
        if let profileName = properties[Key.profileName] as? String {
            cleanProperties[Key.profileName] = profileName
        }

        CGImageDestinationAddImage(destination, image, cleanProperties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw SCError.metadataWriteFailed
        }

        let outputURL = FileStore.fileURL(ext: "jpg")
        try (mutableData as Data).write(to: outputURL, options: .atomic)

        let cleanReport = try inspect(url: outputURL)

        return ScrubbedImage(
            outputURL: outputURL,
            originalReport: originalReport,
            cleanReport: cleanReport,
            originalBytes: FileStore.size(of: url),
            cleanedBytes: FileStore.size(of: outputURL)
        )
    }

    static func previewImage(at url: URL) -> UIImage? {
        UIImage(contentsOfFile: url.path)
    }

    private static func readProperties(url: URL) throws -> [String: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw SCError.imageUnreadable
        }
        return properties
    }
}
