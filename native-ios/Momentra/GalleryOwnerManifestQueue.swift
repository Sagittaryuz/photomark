import CryptoKit
import Foundation

/// Share only an in-flight authorization check. Completed manifests are never
/// cached here: every later read revalidates membership, folder and version.
@MainActor final class GalleryOwnerManifestQueue {
    static let shared = GalleryOwnerManifestQueue()

    struct Key: Hashable {
        let owner: String
        let organization: String
        let credentialDigest: String

        init(owner: String, organization: String, credential: String) {
            self.owner = owner
            self.organization = organization.lowercased()
            credentialDigest = SHA256.hash(data: Data(credential.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    typealias Loader = @MainActor () async throws -> [BusinessAPIClient.ArchivePhoto]
    private var active: [Key: Task<[BusinessAPIClient.ArchivePhoto], Error>] = [:]

    func fetch(_ key: Key, load: @escaping Loader) async throws -> [BusinessAPIClient.ArchivePhoto] {
        try Task.checkCancellation()
        if let existing = active[key] {
            let result = try await existing.value
            try Task.checkCancellation()
            return result
        }
        let task = Task { try await load() }
        active[key] = task
        defer { active[key] = nil }
        let result = try await task.value
        try Task.checkCancellation()
        return result
    }
}
