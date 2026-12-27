import Foundation

/// Immutable context captured before the shutter, rather than the currently
/// selected profile or storage accounts when deferred processing finishes.
struct DeferredPhotoRecipe: Codable, Equatable, Sendable {
    let id: UUID
    let capturedAt: Date
    let profile: CaptureProfileTag
    let personalProfileID: UUID
    let archivePlan: CloudDeliveryPlan?
    let businessTarget: BusinessCaptureTarget?
    let saveToPhotos: Bool
    let aspect: String
    let style: String
    let tone: Double
    let color: Double
    let palette: Double
    /// SHA-256 of the separately protected capture-time stamp recipe, if any.
    let stampSnapshotHash: String?
    let sessionID: UUID?

    private static func isHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    var isValid: Bool {
        guard (0...253_402_300_799).contains(capturedAt.timeIntervalSince1970),
              !profile.name.isEmpty, profile.name.count <= 60,
              !profile.name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
              aspect == "4:3", !style.isEmpty, style.utf8.count <= 64,
              tone.isFinite, color.isFinite, palette.isFinite,
              stampSnapshotHash.map(Self.isHash) ?? true,
              let archivePlan, archivePlan.isValidNewPlan else { return false }

        switch profile.scope {
        case "local":
            return profile.organizationID == nil && businessTarget == nil && archivePlan.organizationDedup == nil &&
                (profile.id != personalProfileID || stampSnapshotHash == nil)
        case "organization":
            guard let target = businessTarget, profile.id == profile.organizationID,
                  profile.id == target.organizationID,
                  !target.userID.isEmpty, target.userID.utf8.count <= 128,
                  target.userID.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
                  let identity = target.storageIdentity, Self.isHash(identity),
                  archivePlan.organizationDedup?.organizationID == target.organizationID,
                  archivePlan.organizationDedup?.userID == target.userID else { return false }
            if target.keepDeviceCopy == false {
                guard target.keepsOriginal, target.expectsPersonalQueue != nil,
                      target.expectsPhotoLibraryCopy == saveToPhotos else { return false }
            }
            return true
        default:
            return false
        }
    }

    static func decodeValidated(_ bytes: Data) throws -> Self {
        guard !bytes.isEmpty, bytes.count <= 64_000 else { throw CocoaError(.fileReadCorruptFile) }
        let recipe = try JSONDecoder().decode(Self.self, from: bytes)
        guard recipe.isValid else { throw CocoaError(.fileReadCorruptFile) }
        return recipe
    }
}
