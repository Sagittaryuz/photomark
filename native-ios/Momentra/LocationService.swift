import CoreLocation
import Foundation

// Core Location delivers delegate callbacks on the run loop where the manager
// was created. This manager and its state are created on the main actor; the
// conformance also enforces that contract at runtime under Swift concurrency.
@MainActor
final class LocationService: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var heading: CLHeading?
    private let manager = CLLocationManager()
    @Published private(set) var canResolveProfile = true
    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        canResolveProfile = status != .denied && status != .restricted
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled else {
            manager.stopUpdatingLocation()
            manager.stopUpdatingHeading()
            location = nil
            heading = nil
            return
        }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        if (manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways),
           let recent = manager.location,
           recent.horizontalAccuracy >= 0, recent.horizontalAccuracy <= 100,
           abs(recent.timestamp.timeIntervalSinceNow) <= 10,
           recent.timestamp >= (location?.timestamp ?? .distantPast) {
            location = recent
        }
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let value = locations.last, value.horizontalAccuracy >= 0,
              abs(value.timestamp.timeIntervalSinceNow) <= 60 else { return }
        location = value
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        heading = newHeading
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        location = nil
    }
}
