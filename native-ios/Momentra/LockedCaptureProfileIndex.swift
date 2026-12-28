import CoreLocation
import Foundation

/// Import only the profile and location explicitly recorded with this capture.
enum LockedCaptureProfileIndex {
    static func register(_ metadata: LockedCaptureMetadata, root: URL) throws {
        guard metadata.isValid(for: metadata.captureID),
              let profileID = metadata.profileID, let profileName = metadata.profileName,
              !profileName.isEmpty else { return }
        let location = metadata.location.map {
            CLLocation(coordinate: .init(latitude: $0.latitude, longitude: $0.longitude),
                       altitude: 0, horizontalAccuracy: $0.accuracy, verticalAccuracy: -1,
                       timestamp: $0.timestamp)
        }
        try PhotoProfileIndex.register(captureID: metadata.captureID,
            profile: CaptureProfileTag(id: profileID, name: profileName, scope: metadata.profileScope),
            captureDate: metadata.capturedAt, root: root, location: location)
    }
}
