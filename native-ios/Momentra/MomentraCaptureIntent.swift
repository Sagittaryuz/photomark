import AppIntents
import Foundation

struct MomentraCaptureContext: Codable, Equatable, Sendable {
    let stampEnabled: Bool
    let gpsEnabled: Bool
    let title: String
    let note: String
    let compact: Bool
    let position: String
    let horizontal: String
    let longDate: Bool
    let fontStyle: String
    let aspect: String
    let saveToPhotos: Bool?
    var profileID: UUID? = nil
    var profileName: String? = nil
    var cloudOwnerHash: String? = nil
    var layoutData: Data? = nil
    var hasLogo: Bool? = nil
    var archivePlan: CloudDeliveryPlan? = nil
    var hapticFocusIntensity: Double? = nil
    // Older contexts decode as nil: the extension must treat an unknown state
    // conservatively until the newly updated app has published fresh context.
    var requiresUnlockedProfileResolution: Bool? = nil
}

enum LockedProfileResolutionPolicy {
    static func requiresUnlock(_ context: MomentraCaptureContext?) -> Bool {
        // Old or unavailable contexts do not prove that a profile is safe.
        context?.requiresUnlockedProfileResolution != false
    }
}

/// Shared by the app, capture extension, and control widget targets.
@available(iOS 18.0, *)
struct MomentraCaptureIntent: CameraCaptureIntent {
    typealias AppContext = MomentraCaptureContext
    static let title: LocalizedStringResource = "Abrir câmera do Photomark"
    static let description = IntentDescription("Abrir o Photomark para capturar fotos.")

    @MainActor
    func perform() async throws -> some IntentResult {
        // If the app is already open, leave any presented panel and reveal the camera.
        NotificationCenter.default.post(name: .momentraOpenCamera, object: nil)
        return .result()
    }
}

extension Notification.Name {
    static let momentraOpenCamera = Notification.Name("MomentraOpenCamera")
}
