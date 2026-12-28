import CoreLocation
import XCTest
@testable import Momentra

final class CapturePhotoLocationTests: XCTestCase {
    func testCaptureUsesOnlyEnabledRecentValidFix() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func fix(latitude: Double = -17, accuracy: Double = 12, age: TimeInterval = 0) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: -51), altitude: 0,
                       horizontalAccuracy: accuracy, verticalAccuracy: -1,
                       timestamp: date.addingTimeInterval(age))
        }
        let location = fix()
        XCTAssertEqual(CapturePhotoLocation.selected(location, gpsEnabled: true, at: date)?.coordinate.latitude, -17)
        XCTAssertNil(CapturePhotoLocation.selected(location, gpsEnabled: false, at: date))
        XCTAssertNil(CapturePhotoLocation.selected(nil, gpsEnabled: true, at: date))
        XCTAssertNil(CapturePhotoLocation.selected(fix(age: -61), gpsEnabled: true, at: date))
        XCTAssertNil(CapturePhotoLocation.selected(fix(age: 61), gpsEnabled: true, at: date))
        XCTAssertNil(CapturePhotoLocation.selected(fix(accuracy: -1), gpsEnabled: true, at: date))
        XCTAssertNil(CapturePhotoLocation.selected(fix(latitude: 91), gpsEnabled: true, at: date))
    }
}
