import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Copies a video the user picked into SlimClip's own temporary folder,
/// so it can be read by AVFoundation without touching the original.
struct VideoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileStore.fileURL(ext: ext)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return VideoFile(url: copy)
        }
    }
}
