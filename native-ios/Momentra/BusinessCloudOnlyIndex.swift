import Foundation

/// A private local reference, never a grant of cloud access. The consumer must
/// still verify the current user, membership, provider and remote bytes.
struct BusinessCloudOnlyReference: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let organizationID: UUID
    let userID: String
    let provider: CloudDeliveryPlan.Provider
    let storageIdentity: String
    let createdAt: Date
    let profile: CaptureProfileTag
    let original: CloudFileFingerprint
    let stamped: CloudFileFingerprint
    var location: BusinessAPIClient.ArchiveLocation? = nil

    var valid: Bool {
        func validFingerprint(_ value: CloudFileFingerprint) -> Bool {
            (1...80_000_000).contains(value.byteCount) && value.sha256.utf8.count == 64 &&
                value.sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        let validLocation = location.map { $0.latitude.isFinite && (-90...90).contains($0.latitude) &&
            $0.longitude.isFinite && (-180...180).contains($0.longitude) } ?? true
        return validLocation && !userID.isEmpty && userID.utf8.count <= 128 &&
            userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil &&
            CloudStorageIdentity.compare(storageIdentity, storageIdentity) == .same &&
            profile.id == organizationID && profile.organizationID == organizationID && profile.scope == "organization" &&
            (0...253_402_300_799).contains(createdAt.timeIntervalSince1970) &&
            validFingerprint(original) && validFingerprint(stamped)
    }
}

struct BusinessCloudOnlyIndex {
    private static let lock = NSLock()
    let root: URL
    private var directory: URL { root.appendingPathComponent("BusinessCloudOnly", isDirectory: true) }
    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    func store(_ reference: BusinessCloudOnlyReference) throws {
        guard reference.valid else { throw CocoaError(.fileWriteInvalidFileName) }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let path = file(reference.id)
        if manager.fileExists(atPath: path.path) {
            guard try readUnlocked(reference.id) == reference else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        try JSONEncoder().encode(reference).write(to: path,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func read(_ id: UUID, expectedUserID: String, organizationID: UUID) throws -> BusinessCloudOnlyReference {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let reference = try readUnlocked(id)
        guard reference.userID == expectedUserID, reference.organizationID == organizationID else {
            throw CocoaError(.fileReadNoPermission)
        }
        return reference
    }

    func list(expectedUserID: String, organizations: Set<UUID>) throws -> [BusinessCloudOnlyReference] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var result: [BusinessCloudOnlyReference] = []
        for path in files where path.pathExtension == "json" {
            guard let id = UUID(uuidString: path.deletingPathExtension().lastPathComponent),
                  path.lastPathComponent == id.uuidString + ".json" else { throw CocoaError(.fileReadCorruptFile) }
            let reference = try readUnlocked(id)
            if reference.userID == expectedUserID && organizations.contains(reference.organizationID) { result.append(reference) }
        }
        return result.sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
    }

    private func readUnlocked(_ id: UUID) throws -> BusinessCloudOnlyReference {
        let path = file(id)
        let size = try path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard size.isRegularFile == true, size.isSymbolicLink != true,
              let count = size.fileSize, (1...16_384).contains(count) else { throw CocoaError(.fileReadCorruptFile) }
        let result = try JSONDecoder().decode(BusinessCloudOnlyReference.self, from: Data(contentsOf: path))
        guard result.id == id, result.valid else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }
}

enum BusinessCloudOnlyCatalog {
    /// A name, location or bare UUID alone can never promote an item. The
    /// author, tenant, provider identity and stamped fingerprint must all fit.
    static func matched(_ references: [BusinessCloudOnlyReference], photos: [BusinessAPIClient.TeamPhoto],
                        userID: String, organizationID: UUID, provider: CloudDeliveryPlan.Provider,
                        storageIdentity: String?) throws -> [BusinessCloudOnlyReference] {
        guard CloudStorageIdentity.compare(storageIdentity, storageIdentity) == .same else { return [] }
        var rows: [UUID: BusinessAPIClient.TeamPhoto] = [:]
        for photo in photos {
            guard let id = UUID(uuidString: photo.captureId) else { throw CocoaError(.fileReadCorruptFile) }
            guard rows.updateValue(photo, forKey: id) == nil else { throw CocoaError(.fileReadCorruptFile) }
        }
        var seen = Set<UUID>(), result: [BusinessCloudOnlyReference] = []
        for reference in references {
            guard reference.valid, reference.userID == userID, reference.organizationID == organizationID,
                  reference.provider == provider,
                  CloudStorageIdentity.compare(reference.storageIdentity, storageIdentity) == .same,
                  seen.insert(reference.id).inserted else { throw CocoaError(.fileReadCorruptFile) }
            guard let photo = rows[reference.id], photo.authorId == userID,
                  photo.byteCount == reference.stamped.byteCount, photo.sha256 == reference.stamped.sha256 else { continue }
            result.append(reference)
        }
        return result
    }
}
