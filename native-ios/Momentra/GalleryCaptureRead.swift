import Foundation
import CryptoKit

/// A pager can outlive its local file. Only a verified delivery of the same
/// variant, destination and content may replace that file.
struct GalleryCaptureRead {
    struct Transfer {
        let destination: CloudDeliveryPlan.Destination
        let fileID: String
        let name: String
        let fingerprint: CloudFileFingerprint
        let capture: UUID
        let stamped: Bool

        func accepts(_ data: Data) -> Bool {
            data.count == fingerprint.byteCount &&
                SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == fingerprint.sha256
        }
    }

    enum Result {
        case local(Data, pendingSync: Bool)
        case transferred(Transfer)
    }

    static func resolve(url: URL, stamped: Bool, inTrash: Bool,
                        destinations: Set<CloudDeliveryPlan.Destination>) throws -> Result {
        let journal = CloudArchiveJournal(root: url.deletingLastPathComponent().deletingLastPathComponent())
        return try journal.serializeCleanup {
            // Open the file while cleanup is excluded. The bytes remain usable
            // if sync removes the directory entry during subsequent decoding.
            let receipt: CloudArchiveJournal.Capture? = {
                guard !inTrash, let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                      let capture = try? journal.read(id),
                      journal.file(capture, stamped: stamped).standardizedFileURL == url.standardizedFileURL else { return nil }
                return capture
            }()
            if FileManager.default.fileExists(atPath: url.path) {
                let pending = receipt.map { capture in
                    !capture.finished && capture.plan.deliveries.contains {
                        $0.phase == .pending && destinations.contains($0.destination)
                    }
                } ?? false
                return .local(try Data(contentsOf: url, options: .mappedIfSafe), pendingSync: pending)
            }
            guard let receipt, receipt.cleanupStarted,
                  let fingerprint = stamped ? receipt.stamped : receipt.original,
                  let delivery = receipt.plan.deliveries.first(where: {
                      $0.phase == .verified && destinations.contains($0.destination)
                  }), let fileID = stamped ? delivery.stampedID : delivery.originalID,
                  !fileID.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
            return .transferred(Transfer(destination: delivery.destination, fileID: fileID,
                name: receipt.remoteName(stamped: stamped, destination: delivery.destination),
                fingerprint: fingerprint, capture: receipt.id, stamped: stamped))
        }
    }

    static func latestProcessed(_ transfer: Transfer, root: URL) -> Data? {
        guard transfer.stamped, let file = CloudThumbnailCache.shareOriginal(root: root, captureID: transfer.capture),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe), transfer.accepts(data) else { return nil }
        return data
    }

    static func retryTransient<T>(_ read: () async throws -> T) async throws -> T {
        do {
            try Task.checkCancellation()
            return try await read()
        } catch {
            switch error {
            case let failure as URLError where [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(failure.code):
                break
            case GoogleDriveArchive.ArchiveError.http(let status), OneDriveArchive.Failure.http(let status):
                guard [500, 502, 503, 504].contains(status) else { throw error }
            default: throw error
            }
            try await Task.sleep(for: .milliseconds(650))
            return try await read()
        }
    }
}
