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
    // Older contexts decode as nil: only an explicitly resolved profile
    // can authorize stamping or delivery from the locked session.
    var requiresUnlockedProfileResolution: Bool? = nil
    // Missing scope is a legacy context; never infer an origin for it.
    var profileScope: String? = nil
    // Missing on older snapshots: do not silently publish an incomplete stamp.
    var requiresUnlockedStampCompletion: Bool? = nil
    // Non-sensitive appearance choices may be used even when profile context
    // cannot be trusted for attribution or cloud delivery.
    var showsGrid: Bool? = nil
    var mirrorFrontPhoto: Bool? = nil
}

enum LockedProfileResolutionPolicy {
    static func verifiedCaptureContext(_ context: MomentraCaptureContext?) -> MomentraCaptureContext? {
        // An unresolved business/location profile never prevents saving the
        // original. It does prevent attributing or routing that capture.
        guard let context, context.requiresUnlockedProfileResolution == false,
              context.requiresUnlockedStampCompletion == false,
              context.profileScope == nil || (context.profileScope == "local" && context.profileID != nil && context.profileName != nil) else { return nil }
        return context
    }
}

enum LockedCameraLaunchRoute {
    static let destinationKey = "photomark.capture.destination"
    static let gallery = "gallery"
    static let camera = "camera"
    static let video = "video"
    static let settings = "settings"

    static func opensGallery(_ userInfo: [AnyHashable: Any]?) -> Bool {
        userInfo?[destinationKey] as? String == gallery
    }

    static func opensVideo(_ userInfo: [AnyHashable: Any]?) -> Bool {
        userInfo?[destinationKey] as? String == video
    }

    static func opensSettings(_ userInfo: [AnyHashable: Any]?) -> Bool {
        userInfo?[destinationKey] as? String == settings
    }
}

/// Hardware and on-screen shutter requests follow the same availability rules.
enum LockedCameraCapturePolicy {
    static func canRequest(ready: Bool, capturing: Bool, contextLoaded: Bool,
                           openingApplication: Bool, showingOptions: Bool) -> Bool {
        ready && !capturing && contextLoaded && !openingApplication && !showingOptions
    }

    static func shouldMirrorPhoto(frontFacing: Bool, enabled: Bool) -> Bool {
        frontFacing && enabled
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
