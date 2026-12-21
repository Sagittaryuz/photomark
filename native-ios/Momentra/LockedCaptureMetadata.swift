import Foundation

/// A locked capture uses only the location explicitly retained for that
/// capture. Other gallery operations may opt into existing embedded metadata.
enum CaptureLocationPolicy {
    static func resolve<Value>(confirmed: Value?, allowEmbedded: Bool, embedded: () -> Value?) -> Value? {
        if let confirmed { return confirmed }
        return allowEmbedded ? embedded() : nil
    }
}

/// Small non-secret context stored with a locked capture until the app imports it.
struct LockedCaptureMetadata: Codable {
    struct Location: Codable, Equatable {
        let latitude: Double
        let longitude: Double
        let accuracy: Double
        let timestamp: Date
    }
    static let cloudTaskIdentifier = "br.com.momentra.camera.cloud-processing"
    let captureID: UUID
    let capturedAt: Date
    let profileID: UUID?
    let profileName: String?
    let cloudOwnerHash: String?
    var archivePlan: CloudDeliveryPlan? = nil
    var profileScope: String? = nil
    // Only new captures explicitly flagged by the extension are reviewable;
    // older unscoped captures must not be reclassified by inference.
    var profileReviewRequired: Bool? = nil
    var captureAspect: String? = nil
    var location: Location? = nil

    static func safeProfileName(_ name: String) -> String {
        let result = bounded(name, characters: 60, bytes: 240)
        return result.isEmpty ? "Perfil" : result
    }
    static func safeNote(_ note: String) -> String { bounded(note, characters: 96, bytes: 384) }

    private static func bounded(_ text: String, characters: Int, bytes: Int) -> String {
        var result = String(text.prefix(characters))
        while result.utf8.count > bytes { result.removeLast() }
        return result
    }

    func isValid(for id: UUID) -> Bool {
        guard captureID == id, capturedAt.timeIntervalSince1970.isFinite,
              profileName.map({ !$0.isEmpty && $0.utf8.count <= 240 }) ?? true,
              (profileID == nil) == (profileName == nil),
              profileScope == nil || (profileScope == "local" && profileID != nil) else { return false }
        if let captureAspect, !["4:3", "16:9", "1:1"].contains(captureAspect) { return false }
        if let location {
            guard location.latitude.isFinite, (-90...90).contains(location.latitude),
                  location.longitude.isFinite, (-180...180).contains(location.longitude),
                  location.accuracy.isFinite, location.accuracy >= 0,
                  location.timestamp.timeIntervalSince1970.isFinite,
                  abs(location.timestamp.timeIntervalSince(capturedAt)) <= 60 else { return false }
        }
        if profileReviewRequired == true {
            guard profileID == nil, profileName == nil, cloudOwnerHash == nil,
                  archivePlan == nil, profileScope == nil, captureAspect != nil else { return false }
        }
        if let hash = cloudOwnerHash {
            guard hash.utf8.count == 64,
                  hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return false }
        }
        return archivePlan?.isValidNewPlan ?? true
    }
}
