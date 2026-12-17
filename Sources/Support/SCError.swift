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
    case nothingToErase
    case eraseFailed

    var errorDescription: String? {
        switch self {
        case .unreadableMedia:
            return L10n.t("This file couldn't be read. Please try a different video or photo.")
        case .noVideoTrack:
            return L10n.t("No video track was found in this file.")
        case .exportUnavailable:
            return L10n.t("This video can't be re-encoded on this device. Try another file.")
        case .exportFailed:
            return L10n.t("The export didn't finish. Please try again.")
        case .exportCancelled:
            return L10n.t("The export was cancelled.")
        case .noLivePhoto:
            return L10n.t("That item isn't a Live Photo. Pick a Live Photo from your library.")
        case .noLivePhotoVideo:
            return L10n.t("This Live Photo has no video part to export.")
        case .imageUnreadable:
            return L10n.t("This photo couldn't be opened. Please try a different one.")
        case .metadataWriteFailed:
            return L10n.t("The cleaned photo couldn't be written. Please try again.")
        case .permissionDenied:
            return L10n.t("SlimClip can't save to your photo library. Allow “Add Photos Only” access in Settings › SlimClip.")
        case .saveFailed:
            return L10n.t("Saving to your photo library failed. Please try again.")
        case .nothingToErase:
            return L10n.t("Brush over the watermark or box it in first, then run the erase.")
        case .eraseFailed:
            return L10n.t("The erase didn't finish. Please try again with a smaller area.")
        }
    }
}
