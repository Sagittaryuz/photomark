import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Provenance for new locked captures with no verified profile. This journal
/// never assigns a profile, modifies image bytes or creates an upload by itself.
enum LockedCaptureReviewStore {
    private static let lock = NSLock()
    private static let maximumRecordBytes = 256 * 1024
    struct Record: Codable, Equatable, Identifiable {
        let id: UUID
        let capturedAt: Date
        let aspect: String
        let original: CloudFileFingerprint
        let processed: CloudFileFingerprint
        let location: LockedCaptureMetadata.Location?
        var decision: Decision? = nil
        var result: CloudFileFingerprint? = nil
        var completed: Bool? = nil
    }

    struct Decision: Codable, Equatable {
        let profile: StampProfile
        let scope: String
        let stamp: Bool
        let target: BusinessCaptureTarget?

        var valid: Bool {
            guard !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            switch scope {
            case "local": return target == nil
            case "organization":
                guard let target, target.organizationID == profile.id, !target.userID.isEmpty,
                      target.userID.utf8.count <= 128,
                      target.userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
                      let identity = target.storageIdentity, identity.utf8.count == 64,
                      identity.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return false }
                return true
            default: return false
            }
        }
    }

    private static func folder(_ root: URL) -> URL {
        root.appendingPathComponent("LockedCaptureReviews", isDirectory: true)
    }

    private static func file(_ id: UUID, root: URL) -> URL {
        folder(root).appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    static func record(_ metadata: LockedCaptureMetadata, original: CloudFileFingerprint,
                       processed: CloudFileFingerprint, root: URL) throws {
        lock.lock(); defer { lock.unlock() }
        guard metadata.profileReviewRequired == true, metadata.isValid(for: metadata.captureID),
              let aspect = metadata.captureAspect else { throw CocoaError(.fileWriteInvalidFileName) }
        let id = metadata.captureID
        let value = Record(id: id, capturedAt: metadata.capturedAt, aspect: aspect,
                           original: original, processed: processed, location: metadata.location)
        let name = id.uuidString + ".jpg"
        guard try CloudFileFingerprint.read(root.appendingPathComponent("Originals").appendingPathComponent(name)) == original,
              try CloudFileFingerprint.read(root.appendingPathComponent("Processed").appendingPathComponent(name)) == processed
        else { throw CocoaError(.fileReadCorruptFile) }
        let manager = FileManager.default
        let target = file(id, root: root)
        if manager.fileExists(atPath: target.path) {
            guard sameSource(try read(id, root: root), value) else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        try manager.createDirectory(at: folder(root), withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try JSONEncoder().encode(value).write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func sameSource(_ a: Record, _ b: Record) -> Bool {
        a.id == b.id && a.capturedAt == b.capturedAt && a.aspect == b.aspect &&
            a.original == b.original && a.processed == b.processed && a.location == b.location
    }

    private static func write(_ record: Record, root: URL) throws {
        let data = try JSONEncoder().encode(record)
        guard data.count <= maximumRecordBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        try data.write(to: file(record.id, root: root),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func pending(root: URL) throws -> [Record] {
        guard FileManager.default.fileExists(atPath: folder(root).path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: folder(root), includingPropertiesForKeys: nil)
        var records: [Record] = []
        for url in files where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == id.uuidString + ".json" else { throw CocoaError(.fileReadCorruptFile) }
            let record = try read(id, root: root)
            if record.completed != true { records.append(record) }
        }
        return records.sorted { $0.capturedAt == $1.capturedAt ? $0.id.uuidString < $1.id.uuidString : $0.capturedAt < $1.capturedAt }
    }

    /// Freezes the explicitly confirmed choice. No pre-existing index or
    /// delivery may be taken over under an unrelated origin.
    static func begin(_ id: UUID, decision: Decision, personalID: UUID, root: URL) throws -> Record {
        lock.lock(); defer { lock.unlock() }
        guard decision.valid, !(decision.scope == "local" && decision.profile.id == personalID && decision.stamp) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var record = try read(id, root: root)
        if let existing = record.decision {
            guard existing == decision else { throw CocoaError(.fileWriteFileExists) }
            if record.result == nil { try requireUnstarted(record, root: root) }
            return record
        }
        try requireUnstarted(record, root: root)
        record.decision = decision
        try write(record, root: root)
        return record
    }

    private static func requireUnstarted(_ record: Record, root: URL) throws {
        guard record.completed != true, record.result == nil,
              try !PhotoProfileIndex.containsRecord(captureID: record.id, root: root),
              try !CloudArchiveJournal(root: root).ids().contains(record.id),
              try !BusinessArchiveJournal(root: root).ids().contains(record.id),
              try CloudFileFingerprint.read(originalURL(record.id, root: root)) == record.original,
              try CloudFileFingerprint.read(processedURL(record.id, root: root)) == record.processed else {
            throw CocoaError(.fileWriteFileExists)
        }
    }

    /// A choice may be changed only before it has produced a staged result,
    /// an index entry or a delivery. Never undo a partially applied operation.
    static func clearUnstartedDecision(_ id: UUID, root: URL) throws -> Record {
        lock.lock(); defer { lock.unlock() }
        var record = try read(id, root: root)
        try requireUnstarted(record, root: root)
        if record.decision != nil {
            record.decision = nil
            try write(record, root: root)
        }
        return record
    }

    static func originalURL(_ id: UUID, root: URL) -> URL {
        root.appendingPathComponent("Originals").appendingPathComponent(id.uuidString + ".jpg")
    }

    static func processedURL(_ id: UUID, root: URL) -> URL {
        root.appendingPathComponent("Processed").appendingPathComponent(id.uuidString + ".jpg")
    }

    private static func backupURL(_ id: UUID, root: URL) -> URL {
        folder(root).appendingPathComponent(id.uuidString + "-before.jpg")
    }

    private static func stagedURL(_ id: UUID, fingerprint: CloudFileFingerprint, root: URL) -> URL {
        folder(root).appendingPathComponent(id.uuidString + "-" + fingerprint.sha256 + ".jpg")
    }

    /// Publishes a verified, temporary rendered copy before altering the
    /// visible processed file. The original capture remains untouched.
    static func stage(_ id: UUID, bytes: Data, root: URL) throws -> Record {
        lock.lock(); defer { lock.unlock() }
        var record = try read(id, root: root)
        guard record.decision != nil, record.completed != true, !bytes.isEmpty,
              bytes.count <= 100 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .jpeg) == true,
              try CloudFileFingerprint.read(originalURL(id, root: root)) == record.original else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let result = record.result {
            guard try CloudFileFingerprint.read(stagedURL(id, fingerprint: result, root: root)) == result else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return record
        }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let fingerprint = CloudFileFingerprint(byteCount: Int64(bytes.count), sha256: digest)
        let staged = stagedURL(id, fingerprint: fingerprint, root: root)
        if !FileManager.default.fileExists(atPath: staged.path) {
            try bytes.write(to: staged, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        guard try CloudFileFingerprint.read(staged) == fingerprint else { throw CocoaError(.fileReadCorruptFile) }
        record.result = fingerprint
        try write(record, root: root)
        return record
    }

    static func applyStaged(_ id: UUID, root: URL) throws -> Record {
        lock.lock(); defer { lock.unlock() }
        let record = try read(id, root: root)
        guard record.decision != nil, let result = record.result,
              try CloudFileFingerprint.read(originalURL(id, root: root)) == record.original else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let processed = processedURL(id, root: root)
        let current = try CloudFileFingerprint.read(processed)
        if current == result {
            guard current == record.processed ||
                    (try? CloudFileFingerprint.read(backupURL(id, root: root))) == record.processed else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return record
        }
        guard current == record.processed else { throw CocoaError(.fileWriteFileExists) }
        let backup = backupURL(id, root: root)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.copyItem(at: processed, to: backup)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: backup.path)
        }
        guard try CloudFileFingerprint.read(backup) == record.processed else { throw CocoaError(.fileReadCorruptFile) }
        let staged = stagedURL(id, fingerprint: result, root: root)
        guard try CloudFileFingerprint.read(staged) == result else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf: staged, options: .mappedIfSafe)
        try data.write(to: processed, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        guard try CloudFileFingerprint.read(processed) == result else { throw CocoaError(.fileReadCorruptFile) }
        return record
    }

    static func sourceProcessedIsPreserved(_ record: Record, root: URL) -> Bool {
        if (try? CloudFileFingerprint.read(processedURL(record.id, root: root))) == record.processed { return true }
        guard let result = record.result else { return false }
        return (try? CloudFileFingerprint.read(backupURL(record.id, root: root))) == record.processed &&
            (try? CloudFileFingerprint.read(processedURL(record.id, root: root))) == result
    }

    /// A retry may find its own partially prepared business journal, but it
    /// must stop before changing the visible photo if another queue owns the ID.
    static func checkPreparedDelivery(_ id: UUID, root: URL) throws {
        lock.lock(); defer { lock.unlock() }
        let record = try read(id, root: root)
        guard let choice = record.decision, let result = record.result,
              try !CloudArchiveJournal(root: root).ids().contains(id) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let journal = BusinessArchiveJournal(root: root)
        if try journal.ids().contains(id) {
            guard let target = choice.target else { throw CocoaError(.fileWriteFileExists) }
            let item = try journal.read(id)
            guard item.organizationID == target.organizationID, item.userID == target.userID,
                  item.createdAt == record.capturedAt, item.originalExtension == "jpg",
                  item.keepsOriginal == target.keepsOriginal, item.effectiveProvider == target.provider,
                  item.storageIdentity == target.storageIdentity,
                  item.stamped == nil || item.stamped == result,
                  (target.keepsOriginal ? item.original == record.original : item.original == nil) else {
                throw CocoaError(.fileWriteFileExists)
            }
            if target.keepsOriginal {
                guard try CloudFileFingerprint.read(journal.originalURL(item)) == record.original else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
            if let stamped = item.stamped {
                guard try CloudFileFingerprint.read(journal.stampedURL(item)) == stamped else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
        }
    }

    static func complete(_ id: UUID, root: URL) throws {
        lock.lock(); defer { lock.unlock() }
        var record = try read(id, root: root)
        guard let choice = record.decision, let result = record.result,
              try CloudFileFingerprint.read(originalURL(id, root: root)) == record.original,
              try CloudFileFingerprint.read(processedURL(id, root: root)) == result,
              sourceProcessedIsPreserved(record, root: root) else { throw CocoaError(.fileReadCorruptFile) }
        let tag = CaptureProfileTag(id: choice.profile.id, name: String(choice.profile.name.prefix(60)),
            organizationID: choice.target?.organizationID, scope: choice.scope)
        let lookup = PhotoProfileIndex.load(root: root)
        guard lookup.captures[id] == tag, lookup.dates[id] == record.capturedAt else {
            throw CocoaError(.fileWriteFileExists)
        }
        if let target = choice.target {
            let journal = BusinessArchiveJournal(root: root)
            let item = try journal.read(id)
            guard item.organizationID == target.organizationID, item.userID == target.userID,
                  item.createdAt == record.capturedAt, item.keepsOriginal == target.keepsOriginal,
                  item.effectiveProvider == target.provider, item.storageIdentity == target.storageIdentity,
                  item.stamped == result,
                  (target.keepsOriginal ? item.original == record.original : item.original == nil),
                  try CloudFileFingerprint.read(journal.stampedURL(item)) == result else {
                throw CocoaError(.fileWriteFileExists)
            }
            if target.keepsOriginal {
                guard try CloudFileFingerprint.read(journal.originalURL(item)) == record.original else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
        } else {
            guard try !BusinessArchiveJournal(root: root).ids().contains(id),
                  try !CloudArchiveJournal(root: root).ids().contains(id) else { throw CocoaError(.fileWriteFileExists) }
        }
        record.completed = true
        try write(record, root: root)
        // Only this generated staging copy is disposable. The original,
        // visible result, prior processed copy and queue remain intact.
        let staged = stagedURL(id, fingerprint: result, root: root)
        if (try? CloudFileFingerprint.read(staged)) == result { try? FileManager.default.removeItem(at: staged) }
    }

    static func read(_ id: UUID, root: URL) throws -> Record {
        let url = file(id, root: root)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...maximumRecordBytes).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf: url)
        let value = try JSONDecoder().decode(Record.self, from: data)
        func valid(_ fingerprint: CloudFileFingerprint) -> Bool {
            (1...200 * 1024 * 1024).contains(fingerprint.byteCount) && fingerprint.sha256.utf8.count == 64 &&
                fingerprint.sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: value.capturedAt, profileID: nil,
            profileName: nil, cloudOwnerHash: nil, profileReviewRequired: true,
            captureAspect: value.aspect, location: value.location)
        guard data.count == size, value.id == id, value.capturedAt.timeIntervalSince1970.isFinite,
              metadata.isValid(for: id), valid(value.original), valid(value.processed),
              value.result.map(valid) ?? true, value.decision.map(\.valid) ?? true,
              value.result == nil || value.decision != nil,
              value.completed != true || (value.decision != nil && value.result != nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }
}
