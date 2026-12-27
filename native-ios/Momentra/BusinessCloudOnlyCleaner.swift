import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Local half of an opt-in cloud-only transition. The caller must first read
/// both variants through the authenticated server and verify their bytes.
enum BusinessCloudOnlyCleaner {
    struct FileProof: Sendable {
        let url: URL
        let state: FileState
    }

    struct FileState: Sendable, Equatable {
        let size: Int64
        let fileNumber: UInt64
        let deviceNumber: UInt64
        let modifiedSeconds: Int64
        let modifiedNanoseconds: Int64
        let changedSeconds: Int64
        let changedNanoseconds: Int64
    }

    /// URLResourceValues can cache stale attributes. lstat also captures the
    /// filesystem change time, including same-size writes with a restored mtime.
    private static func fileState(_ url: URL) throws -> FileState {
#if canImport(Darwin)
        var value = stat()
        let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.lstat(path, &value)
        }
        guard result == 0, value.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), value.st_size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return .init(size: Int64(value.st_size), fileNumber: UInt64(value.st_ino), deviceNumber: UInt64(UInt32(bitPattern: value.st_dev)),
                     modifiedSeconds: Int64(value.st_mtimespec.tv_sec), modifiedNanoseconds: Int64(value.st_mtimespec.tv_nsec),
                     changedSeconds: Int64(value.st_ctimespec.tv_sec), changedNanoseconds: Int64(value.st_ctimespec.tv_nsec))
#else
        throw CocoaError(.fileReadUnknown)
#endif
    }

    /// Check cheap local prerequisites before reading any full-size bytes from
    /// the cloud. The final transaction checks them again before removal.
    static func validatedDependencies(_ item: BusinessArchiveJournal.Capture, root: URL) throws -> CaptureProfileRecord {
        guard !DeferredPhotoJournal(root: root).protectsFromCleanup(item.id),
              item.keepDeviceCopy == false, item.expectsPersonalQueue != nil, item.expectsPhotoLibraryCopy != nil,
              item.keepsOriginal, item.finished else { throw CocoaError(.fileReadCorruptFile) }
        let record = try PhotoProfileIndex.verifiedRecord(captureID: item.id, root: root)
        guard record.captureDate == item.createdAt, record.profile.id == item.organizationID,
              record.profile.organizationID == item.organizationID, record.profile.scope == "organization",
              record.organizationID == item.organizationID,
              item.expectsPhotoLibraryCopy != true || record.localAssetID?.isEmpty == false else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let personal = CloudArchiveJournal(root: root)
        let exists = try personal.ids().contains(item.id)
        if item.expectsPersonalQueue == true {
            guard exists else { throw CocoaError(.fileReadCorruptFile) }
            let receipt = try personal.read(item.id)
            guard receipt.finished, receipt.plan.keepLocal, receipt.plan.keepsOriginal,
                  receipt.plan.organizationDedup?.organizationID == item.organizationID,
                  receipt.plan.organizationDedup?.userID == item.userID,
                  receipt.plan.destinationsVerified, receipt.original == item.original,
                  receipt.stamped == item.stamped else { throw CocoaError(.fileReadCorruptFile) }
        } else if item.expectsPersonalQueue == false {
            guard !exists else { throw CocoaError(.fileReadCorruptFile) }
        } else { throw CocoaError(.fileReadCorruptFile) }
        return record
    }

    private static func files(_ item: BusinessArchiveJournal.Capture, root: URL) throws -> [(URL, CloudFileFingerprint)] {
        guard item.keepDeviceCopy == false, item.expectsPersonalQueue != nil, item.expectsPhotoLibraryCopy != nil,
              item.keepsOriginal, item.finished,
              item.originalExtension.range(of: #"^[a-z0-9]{1,12}$"#, options: .regularExpression) != nil,
              let original = item.original, let stamped = item.stamped else { throw CocoaError(.fileReadCorruptFile) }
        let journal = BusinessArchiveJournal(root: root)
        let paths = [
            (root.appendingPathComponent("Originals").appendingPathComponent(item.id.uuidString + "." + item.originalExtension), original),
            (journal.originalURL(item), original),
            (journal.stampedURL(item), stamped),
            // Remove the visible processed file last; the gallery can then
            // switch from its existing local row to the verified reference.
            (root.appendingPathComponent("Processed").appendingPathComponent(item.id.uuidString + ".jpg"), stamped)
        ]
        guard Set(paths.map { $0.0.standardizedFileURL.path }).count == paths.count else { throw CocoaError(.fileReadCorruptFile) }
        return paths
    }

    static func inspect(_ item: BusinessArchiveJournal.Capture, root: URL) throws -> [FileProof] {
        var proofs: [FileProof] = []
        for (url, expected) in try files(item, root: root) {
            try Task.checkCancellation()
            if !FileManager.default.fileExists(atPath: url.path), item.deviceCleanupStarted == true { continue }
            let before = try fileState(url)
            guard try CloudFileFingerprint.read(url) == expected else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            let after = try fileState(url)
            guard before == after, after.size == expected.byteCount else { throw CocoaError(.fileReadCorruptFile) }
            proofs.append(.init(url: url, state: after))
        }
        return proofs
    }

    @MainActor static func finish(_ item: BusinessArchiveJournal.Capture, reference: BusinessCloudOnlyReference,
                                  proofs: [FileProof], root: URL, authorize: () throws -> Void) throws {
        try authorize()
        try Task.checkCancellation()
        let business = BusinessArchiveJournal(root: root), personal = CloudArchiveJournal(root: root)
        let acquired = try personal.trySerializeCleanup {
            try authorize()
            try Task.checkCancellation()
            let current = try business.read(item.id)
            guard current.deviceCleanupCompleted != true, reference.valid, reference.id == current.id,
                  reference.organizationID == current.organizationID, reference.userID == current.userID,
                  reference.provider == current.effectiveProvider,
                  CloudStorageIdentity.compare(reference.storageIdentity, current.storageIdentity) == .same,
                  reference.createdAt == current.createdAt, reference.original == current.original,
                  reference.stamped == current.stamped else { throw CocoaError(.fileReadCorruptFile) }
            let record = try validatedDependencies(current, root: root)
            guard record.profile == reference.profile else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let location: BusinessAPIClient.ArchiveLocation?
            if let latitude = record.latitude, let longitude = record.longitude {
                location = .init(latitude: latitude, longitude: longitude)
            } else {
                guard record.latitude == nil, record.longitude == nil else { throw CocoaError(.fileReadCorruptFile) }
                location = nil
            }
            guard location == reference.location else { throw CocoaError(.fileReadCorruptFile) }
            let allowedFiles = try files(current, root: root).map { $0.0.standardizedFileURL.path }
            let availableFiles = allowedFiles.filter { FileManager.default.fileExists(atPath: $0) }
            let providedFiles = proofs.map { $0.url.standardizedFileURL.path }
            guard Set(providedFiles).count == providedFiles.count, providedFiles == availableFiles,
                  current.deviceCleanupStarted == true || availableFiles == allowedFiles else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for proof in proofs {
                guard try fileState(proof.url) == proof.state else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
            try BusinessCloudOnlyIndex(root: root).store(reference)
            _ = try business.beginDeviceCleanup(item)
            for proof in proofs {
                try Task.checkCancellation()
                try FileManager.default.removeItem(at: proof.url)
            }
            try business.completeDeviceCleanup(item)
        }
        guard acquired else { throw CocoaError(.fileWriteFileExists) }
    }
}
