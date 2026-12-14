import Foundation
import Photos
import UIKit

/// Thin async wrappers around the Photos framework: read-only thumbnails and
/// "add only" saving, so SlimClip never needs full photo-library access.
enum PhotoLibrary {
    /// Resumes a continuation exactly once even if Photos calls back twice.
    private final class OnceFlag: @unchecked Sendable {
        private var fired = false

        func fire() -> Bool {
            if fired { return false }
            fired = true
            return true
        }
    }

    static func requestAddOnlyAccess() async -> Bool {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<PHAuthorizationStatus, Never>) in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
        return status == .authorized || status == .limited
    }

    /// Live Photo conversion needs to read the motion clip of the asset the user
    /// picked, and Photos only hands out an asset by identifier when the app is
    /// allowed to read the library. Nothing else is ever enumerated.
    static func requestLibraryAccess() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch current {
        case .authorized, .limited:
            return true
        case .denied, .restricted:
            return false
        default:
            break
        }

        let status = await withCheckedContinuation { (continuation: CheckedContinuation<PHAuthorizationStatus, Never>) in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
        return status == .authorized || status == .limited
    }

    static func thumbnail(for asset: PHAsset, size: CGSize) async -> UIImage? {
        await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            let flag = OnceFlag()
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                guard flag.fire() else { return }
                continuation.resume(returning: image)
            }
        }
    }

    static func saveVideo(at url: URL) async throws {
        guard await requestAddOnlyAccess() else { throw SCError.permissionDenied }
        try await performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    static func saveImage(at url: URL) async throws {
        guard await requestAddOnlyAccess() else { throw SCError.permissionDenied }
        try await performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }
    }

    private static func performChanges(_ block: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(block) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? SCError.saveFailed)
                }
            }
        }
    }
}
