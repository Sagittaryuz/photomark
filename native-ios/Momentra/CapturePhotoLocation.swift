import Foundation
import CoreLocation

/// Freeze only a recent location that the user enabled for this capture.
enum CapturePhotoLocation {
    enum Status { case disabled, unavailable, approximate, ready }

    static func status(_ location: CLLocation?, gpsEnabled: Bool, at date: Date) -> Status {
        guard gpsEnabled else { return .disabled }
        guard let location = selected(location, gpsEnabled: true, at: date) else { return .unavailable }
        return location.horizontalAccuracy > 100 ? .approximate : .ready
    }

    static func selected(_ location: CLLocation?, gpsEnabled: Bool, at date: Date) -> CLLocation? {
        guard gpsEnabled, let location, location.horizontalAccuracy.isFinite,
              location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate),
              location.coordinate.latitude.isFinite, location.coordinate.longitude.isFinite,
              abs(location.timestamp.timeIntervalSince(date)) <= 60 else { return nil }
        return location
    }
}
