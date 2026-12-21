import Foundation

/// Provenance for new locked captures with no verified profile. This journal
/// never assigns a profile, modifies image bytes or creates an upload by itself.
enum LockedCaptureReviewStore {
    private static let lock = NSLock()
    struct Record: Codable, Equatable, Identifiable {
        let id: UUID
        let capturedAt: Date
        let aspect: String
        let original: CloudFileFingerprint
        let processed: CloudFileFingerprint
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
                           original: original, processed: processed)
        let name = id.uuidString + ".jpg"
        guard try CloudFileFingerprint.read(root.appendingPathComponent("Originals").appendingPathComponent(name)) == original,
              try CloudFileFingerprint.read(root.appendingPathComponent("Processed").appendingPathComponent(name)) == processed
        else { throw CocoaError(.fileReadCorruptFile) }
        let manager = FileManager.default
        let target = file(id, root: root)
        if manager.fileExists(atPath: target.path) {
            guard try read(id, root: root) == value else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        try manager.createDirectory(at: folder(root), withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try JSONEncoder().encode(value).write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func read(_ id: UUID, root: URL) throws -> Record {
        let url = file(id, root: root)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...16_384).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf: url)
        let value = try JSONDecoder().decode(Record.self, from: data)
        guard data.count == size, value.id == id, value.capturedAt.timeIntervalSince1970.isFinite,
              ["4:3", "16:9", "1:1"].contains(value.aspect) else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
}
