import Foundation

struct BusinessCaptureTarget: Codable, Equatable, Sendable {
    let organizationID: UUID
    let userID: String
    let keepsOriginal: Bool
    var provider: CloudDeliveryPlan.Provider = .oneDrive
    var storageIdentity: String? = nil
    // Nil is the conservative legacy policy: keep the device copy.
    var keepDeviceCopy: Bool? = nil
    // Required when cloud-only is explicitly chosen, even if the value is false.
    var expectsPersonalQueue: Bool? = nil
    var expectsPhotoLibraryCopy: Bool? = nil
}

/// Separate durable copies prevent personal-gallery cleanup from deleting unsent team photos.
struct BusinessArchiveJournal {
    struct Capture: Codable, Identifiable, Sendable {
        let id: UUID
        let organizationID: UUID
        let userID: String
        let createdAt: Date
        let originalExtension: String
        let originalName: String
        let stampedName: String
        let keepsOriginal: Bool
        var provider: CloudDeliveryPlan.Provider? = nil
        var storageIdentity: String? = nil
        var keepDeviceCopy: Bool? = nil
        var expectsPersonalQueue: Bool? = nil
        var expectsPhotoLibraryCopy: Bool? = nil
        var effectiveProvider: CloudDeliveryPlan.Provider { provider ?? .oneDrive }
        var original: CloudFileFingerprint?
        var stamped: CloudFileFingerprint?
        var originalVerified = false
        var stampedVerified = false
        var deviceCleanupStarted: Bool? = nil
        var deviceCleanupCompleted: Bool? = nil
        // Absent in historical photo records. Videos stay on device until the
        // cloud-only viewer has a separately verified recovery path.
        var video: Bool? = nil
        var videoNeedsStamp: Bool? = nil
        var videoUsesOriginal: Bool? = nil
        var isVideo: Bool { video == true }
        var ready: Bool { stamped != nil }
        var finished: Bool { stampedVerified && (!keepsOriginal || originalVerified) }
    }

    private static let lock = NSRecursiveLock()
    let root: URL
    private var directory: URL { root.appendingPathComponent("BusinessArchivePending", isDirectory: true) }

    static func documents() throws -> Self {
        Self(root: try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true))
    }

    func enqueue(id: UUID, date: Date, originalExtension: String, source: URL,
                 target: BusinessCaptureTarget, profile: CaptureProfileTag) throws {
        guard profile.id == target.organizationID, !target.userID.isEmpty, target.userID.utf8.count <= 128,
              target.userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
              originalExtension.range(of: #"^[a-z0-9]{1,12}$"#, options: .regularExpression) != nil,
              target.keepDeviceCopy != false || (target.expectsPersonalQueue != nil && target.expectsPhotoLibraryCopy != nil && target.keepsOriginal &&
                  CloudStorageIdentity.compare(target.storageIdentity, target.storageIdentity) == .same) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        if fileManager.fileExists(atPath: metadataURL(id).path) {
            let existing = try read(id)
            guard existing.organizationID == target.organizationID, existing.userID == target.userID,
                  existing.createdAt == date, existing.originalExtension == originalExtension,
                  existing.keepsOriginal == target.keepsOriginal, existing.effectiveProvider == target.provider,
                  existing.storageIdentity == target.storageIdentity,
                  (existing.keepDeviceCopy ?? true) == (target.keepDeviceCopy ?? true),
                  existing.expectsPersonalQueue == target.expectsPersonalQueue,
                  existing.expectsPhotoLibraryCopy == target.expectsPhotoLibraryCopy else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        guard let originalName = CloudArchiveFilename.renamed(CloudArchiveFilename.make(captureID: id, capturedAt: date,
                    profile: profile, originalExtension: originalExtension), provider: target.provider, timeZone: .current),
              let stampedName = CloudArchiveFilename.renamed(CloudArchiveFilename.make(captureID: id, capturedAt: date,
                    profile: profile, originalExtension: nil), provider: target.provider, timeZone: .current) else { throw CocoaError(.fileWriteInvalidFileName) }
        var fingerprint: CloudFileFingerprint?
        if target.keepsOriginal {
            let sourceHash = try CloudFileFingerprint.read(source)
            let destination = originalURL(id, ext: originalExtension)
            if !fileManager.fileExists(atPath: destination.path) { try fileManager.copyItem(at: source, to: destination) }
            let copiedHash = try CloudFileFingerprint.read(destination)
            guard copiedHash == sourceHash else { throw CocoaError(.fileReadCorruptFile) }
            fingerprint = copiedHash
        }
        let capture = Capture(id: id, organizationID: target.organizationID, userID: target.userID, createdAt: date,
            originalExtension: originalExtension, originalName: originalName, stampedName: stampedName,
            keepsOriginal: target.keepsOriginal, provider: target.provider, storageIdentity: target.storageIdentity,
            keepDeviceCopy: target.keepDeviceCopy, expectsPersonalQueue: target.expectsPersonalQueue,
            expectsPhotoLibraryCopy: target.expectsPhotoLibraryCopy, original: fingerprint)
        try write(capture)
    }

    /// Persist identity and destination before the recording starts. Media
    /// files remain in Videos/ProcessedVideos, not a second full-size copy.
    func prepareVideo(id: UUID, date: Date, target: BusinessCaptureTarget,
                      profile: CaptureProfileTag, needsStamp: Bool) throws {
        guard profile.id == target.organizationID, profile.organizationID == target.organizationID,
              profile.scope == "organization", !target.userID.isEmpty, target.userID.utf8.count <= 128,
              target.userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
              CloudStorageIdentity.compare(target.storageIdentity, target.storageIdentity) == .same else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        Self.lock.lock(); defer { Self.lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        if FileManager.default.fileExists(atPath: metadataURL(id).path) {
            let old = try read(id)
            guard old.isVideo, old.organizationID == target.organizationID, old.userID == target.userID,
                  old.createdAt == date, old.effectiveProvider == target.provider,
                  old.storageIdentity == target.storageIdentity, old.videoNeedsStamp == needsStamp,
                  old.keepsOriginal == (target.keepsOriginal && needsStamp) else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        guard let originalName = CloudArchiveFilename.renamed(CloudArchiveFilename.make(captureID: id, capturedAt: date,
                    profile: profile, originalExtension: "mov"), provider: target.provider, timeZone: .current),
              let stampedName = CloudArchiveFilename.renamed(CloudArchiveFilename.make(captureID: id, capturedAt: date,
                    profile: profile, originalExtension: nil, stampedExtension: "mov"), provider: target.provider, timeZone: .current)
        else { throw CocoaError(.fileWriteInvalidFileName) }
        let item = Capture(id: id, organizationID: target.organizationID, userID: target.userID, createdAt: date,
            originalExtension: "mov", originalName: originalName, stampedName: stampedName,
            keepsOriginal: target.keepsOriginal && needsStamp, provider: target.provider, storageIdentity: target.storageIdentity,
            keepDeviceCopy: true, expectsPersonalQueue: false, expectsPhotoLibraryCopy: false,
            original: nil, stamped: nil, video: true, videoNeedsStamp: needsStamp, videoUsesOriginal: !needsStamp)
        try write(item)
    }

    func markVideoReady(id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var item = try read(id)
        guard item.isVideo, item.videoNeedsStamp != nil, item.videoUsesOriginal == !(item.videoNeedsStamp ?? true) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if item.ready { return }
        if item.keepsOriginal { item.original = try CloudFileFingerprint.read(originalURL(item), maximumBytes: CloudFileFingerprint.videoLimit) }
        item.stamped = try CloudFileFingerprint.read(stampedURL(item), maximumBytes: CloudFileFingerprint.videoLimit)
        try write(item)
    }

    func markReady(id: UUID, stampedSource: URL) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var capture = try read(id)
        if capture.stamped != nil { return }
        let sourceHash = try CloudFileFingerprint.read(stampedSource)
        let destination = stampedURL(id)
        if !FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.copyItem(at: stampedSource, to: destination) }
        let copiedHash = try CloudFileFingerprint.read(destination)
        guard copiedHash == sourceHash else { throw CocoaError(.fileReadCorruptFile) }
        capture.stamped = copiedHash
        try write(capture)
    }

    func ids() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// A pending or unreadable team journal must never lose the only video file.
    func protectsVideoFromTrash(_ id: UUID) -> Bool {
        guard FileManager.default.fileExists(atPath: metadataURL(id).path) else { return false }
        guard let item = try? read(id) else { return true }
        return item.isVideo && !item.finished
    }

    func read(_ id: UUID) throws -> Capture {
        let data = try Data(contentsOf: metadataURL(id))
        let capture = try JSONDecoder().decode(Capture.self, from: data)
        guard capture.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return capture
    }

    /// A duplicate personal upload may be skipped only after the matching team
    /// copy has a verified receipt for the exact files and organization.
    func confirmsDelivery(id: UUID, organizationID: UUID, userID: String,
                          stamped: CloudFileFingerprint, original: CloudFileFingerprint?, keepsOriginal: Bool,
                          provider: CloudDeliveryPlan.Provider = .oneDrive, storageIdentity: String? = nil) -> Bool {
        guard let item = try? read(id), item.organizationID == organizationID, item.userID == userID,
              item.finished, item.stamped == stamped, item.keepsOriginal == keepsOriginal, item.effectiveProvider == provider else { return false }
        if let storageIdentity, CloudStorageIdentity.compare(item.storageIdentity, storageIdentity) != .same { return false }
        return keepsOriginal ? item.original == original && original != nil : item.original == nil
    }

    func markVerified(_ id: UUID, variant: String) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var capture = try read(id)
        if variant == "original", capture.keepsOriginal, capture.original != nil { capture.originalVerified = true }
        else if variant == "stamped", capture.stamped != nil { capture.stampedVerified = true }
        else { throw CocoaError(.fileReadCorruptFile) }
        try write(capture)
    }

    /// A cleanup may resume after a crash, but only for the exact frozen
    /// identity and fingerprints that were verified by the caller.
    func beginDeviceCleanup(_ expected: Capture) throws -> Capture {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var current = try read(expected.id)
        guard sameDeviceCleanup(current, expected), current.keepDeviceCopy == false,
              current.expectsPersonalQueue != nil, current.expectsPhotoLibraryCopy != nil, current.keepsOriginal, current.finished,
              current.original != nil, current.stamped != nil, current.deviceCleanupCompleted != true else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if current.deviceCleanupStarted != true {
            current.deviceCleanupStarted = true
            try write(current)
        }
        return current
    }

    func completeDeviceCleanup(_ expected: Capture) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var current = try read(expected.id)
        guard sameDeviceCleanup(current, expected), current.keepDeviceCopy == false,
              current.deviceCleanupStarted == true, current.finished else { throw CocoaError(.fileReadCorruptFile) }
        current.deviceCleanupCompleted = true
        try write(current)
    }

    private func sameDeviceCleanup(_ first: Capture, _ second: Capture) -> Bool {
        first.id == second.id && first.organizationID == second.organizationID && first.userID == second.userID &&
            first.createdAt == second.createdAt && first.originalExtension == second.originalExtension &&
            first.effectiveProvider == second.effectiveProvider && first.storageIdentity == second.storageIdentity &&
            first.keepDeviceCopy == second.keepDeviceCopy && first.expectsPersonalQueue == second.expectsPersonalQueue &&
            first.expectsPhotoLibraryCopy == second.expectsPhotoLibraryCopy &&
            first.keepsOriginal == second.keepsOriginal && first.original == second.original && first.stamped == second.stamped &&
            first.originalVerified == second.originalVerified && first.stampedVerified == second.stampedVerified
    }

    func originalURL(_ capture: Capture) -> URL {
        capture.isVideo ? root.appendingPathComponent("Videos").appendingPathComponent(capture.id.uuidString + ".mov") : originalURL(capture.id, ext: capture.originalExtension)
    }
    func stampedURL(_ capture: Capture) -> URL {
        guard capture.isVideo else { return stampedURL(capture.id) }
        let folder = capture.videoUsesOriginal == true ? "Videos" : "ProcessedVideos"
        return root.appendingPathComponent(folder).appendingPathComponent(capture.id.uuidString + ".mov")
    }
    private func originalURL(_ id: UUID, ext: String) -> URL { directory.appendingPathComponent(id.uuidString + "-original." + ext) }
    private func stampedURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + "-stamped.jpg") }
    private func metadataURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }
    private func write(_ capture: Capture) throws {
        let data = try JSONEncoder().encode(capture)
        try data.write(to: metadataURL(capture.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
