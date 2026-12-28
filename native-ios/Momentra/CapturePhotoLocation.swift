import Foundation
import CoreLocation

/// Freeze only a recent location that the user enabled for this capture.
enum CapturePhotoLocation {
    static func selected(_ location: CLLocation?, gpsEnabled: Bool, at date: Date) -> CLLocation? {
        guard gpsEnabled, let location, location.horizontalAccuracy.isFinite,
              location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate),
              location.coordinate.latitude.isFinite, location.coordinate.longitude.isFinite,
              abs(location.timestamp.timeIntervalSince(date)) <= 60 else { return nil }
        return location
    }
}
