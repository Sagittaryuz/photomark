import Foundation
import CryptoKit
import ImageIO
import Photos

/// PhotoKit is the system-owned processor for an AVFoundation photo proxy.
/// Only identifiers created for these captures are ever fetched.
final class PhotoKitDeferredLibrary: DeferredPhotoLibrary, @unchecked Sendable {
    private final class Reservation: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?
        private var failed = false

        func set(_ value: String) { lock.lock(); stored = value; lock.unlock() }
        func fail() { lock.lock(); failed = true; lock.unlock() }
        func snapshot() -> (String?, Bool) {
            lock.lock(); defer { lock.unlock() }
            return (stored, failed)
        }
    }

    private var canReadAndWrite: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    func createAsset(proxy: Data, capturedAt: Date,
                     reserve: @escaping @Sendable (String) throws -> Void) async throws -> String {
        guard canReadAndWrite, !proxy.isEmpty else { throw DeferredPhotoLibraryFailure.confirmedNoAsset }
        return try await withCheckedThrowingContinuation { continuation in
            let once = DeferredPhotoOnce()
            let reservation = Reservation()
            PHPhotoLibrary.shared().performChanges({
                let creation = PHAssetCreationRequest.forAsset()
                guard let identifier = creation.placeholderForCreatedAsset?.localIdentifier else {
                    reservation.fail()
                    return
                }
                do {
                    try reserve(identifier)
                    reservation.set(identifier)
                    creation.creationDate = capturedAt
                    creation.addResource(with: .photoProxy, data: proxy, options: nil)
                } catch {
                    reservation.fail()
                }
            }) { success, _ in
                let (identifier, reservationFailed) = reservation.snapshot()
                once.run {
                    if success, let identifier, !reservationFailed {
                        continuation.resume(returning: identifier)
                    } else if reservationFailed {
                        continuation.resume(throwing: DeferredPhotoLibraryFailure.uncertain)
                    } else {
                        continuation.resume(throwing: DeferredPhotoLibraryFailure.confirmedNoAsset)
                    }
                }
            }
            // A timeout cannot prove whether Photos committed. Keep its
            // reservation instead of creating a second asset.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120) {
                once.run { continuation.resume(throwing: DeferredPhotoLibraryFailure.uncertain) }
            }
        }
    }

    func containsAsset(_ identifier: String) async throws -> Bool {
        guard canReadAndWrite else { throw DeferredPhotoLibraryFailure.uncertain }
        return PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject != nil
    }

    func finalPhoto(_ identifier: String) async throws -> DeferredPhotoRepresentation? {
        guard canReadAndWrite else { throw DeferredPhotoLibraryFailure.uncertain }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let once = DeferredPhotoOnce()
            let options = PHImageRequestOptions()
            options.version = .original
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            let manager = PHImageManager.default()
            let request = manager.requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, info in
                // PhotoKit may call back with a provisional image before the
                // final one. Do not consume the one-shot completion for it.
                guard (info?[PHImageResultIsDegradedKey] as? Bool) != true else { return }
                let result: DeferredPhotoRepresentation?
                if let data, !data.isEmpty, data.count <= 200_000_000,
                   (info?[PHImageCancelledKey] as? Bool) != true,
                   info?[PHImageErrorKey] == nil,
                   let source = CGImageSourceCreateWithData(data as CFData, nil),
                   let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                   let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                   let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
                   ((properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1) == Int(orientation.rawValue) {
                    result = DeferredPhotoRepresentation(bytes: data, width: width, height: height,
                        isDegraded: (info?[PHImageResultIsDegradedKey] as? Bool) == true,
                        sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
                } else {
                    result = nil
                }
                once.run { continuation.resume(returning: result) }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120) {
                if once.run({ continuation.resume(returning: nil) }) {
                    manager.cancelImageRequest(request)
                }
            }
        }
    }
}
