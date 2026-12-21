import CoreLocation
import XCTest
@testable import Momentra

final class LocationServiceTests: XCTestCase {
    @MainActor func testSyntheticLocationCallbacksKeepOnlyUsableRecentFixes() {
        let service = LocationService()
        let manager = CLLocationManager()
        let now = Date()
        let recent = CLLocation(coordinate: CLLocationCoordinate2D(latitude: -17, longitude: -51),
                                altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1, timestamp: now)
        service.locationManager(manager, didUpdateLocations: [recent])
        XCTAssertEqual(service.location?.coordinate.latitude, -17)
        XCTAssertEqual(service.location?.coordinate.longitude, -51)
        let stale = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 5, longitude: 6),
                               altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1,
                               timestamp: now.addingTimeInterval(-120))
        service.locationManager(manager, didUpdateLocations: [stale])
        XCTAssertEqual(service.location?.coordinate.latitude, -17)
        let invalid = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 5, longitude: 6),
                                 altitude: 0, horizontalAccuracy: -1, verticalAccuracy: -1, timestamp: now)
        service.locationManager(manager, didUpdateLocations: [invalid])
        XCTAssertEqual(service.location?.coordinate.latitude, -17)
        service.locationManager(manager, didFailWithError: NSError(domain: "synthetic", code: 1))
        XCTAssertNil(service.location)
    }
}
