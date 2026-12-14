import Foundation

enum SCError: LocalizedError {
    case unreadableMedia
    case noVideoTrack
    case exportUnavailable
    case exportFailed
    case exportCancelled
    case noLivePhoto
    case noLivePhotoVideo
    case imageUnreadable
    case metadataWriteFailed
    case permissionDenied
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .unreadableMedia:
            return "This file couldn't be read. Please try a different video or photo."
        case .noVideoTrack:
            return "No video track was found in this file."
        case .exportUnavailable:
            return "This video can't be re-encoded on this device. Try another file."
        case .exportFailed:
            return "The export didn't finish. Please try again."
        case .exportCancelled:
            return "The export was cancelled."
        case .noLivePhoto:
            return "That item isn't a Live Photo. Pick a Live Photo from your library."
        case .noLivePhotoVideo:
            return "This Live Photo has no video part to export."
        case .imageUnreadable:
            return "This photo couldn't be opened. Please try a different one."
        case .metadataWriteFailed:
            return "The cleaned photo couldn't be written. Please try again."
        case .permissionDenied:
            return "SlimClip can't save to your photo library. Allow “Add Photos Only” access in Settings › SlimClip."
        case .saveFailed:
            return "Saving to your photo library failed. Please try again."
        }
    }
}
