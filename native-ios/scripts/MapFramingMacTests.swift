import XCTest
import MapKit
@testable import Momentra

final class MapFramingMacTests: XCTestCase {
    func testOnlyFilteredPhotosDefineTheFrame() throws {
        let six = (0..<6).map { index in
            CLLocationCoordinate2D(latitude: -17.0 + Double(index) * 0.001,
                                   longitude: -51.0 + Double(index) * 0.001)
        }
        let region = try XCTUnwrap(GalleryMapFraming.region(for: six))
        XCTAssertEqual(region.center.latitude, -16.9975, accuracy: 0.000001)
        XCTAssertEqual(region.center.longitude, -50.9975, accuracy: 0.000001)
        XCTAssertGreaterThan(region.span.latitudeDelta, 0.005)
        XCTAssertLessThan(region.span.longitudeDelta, 0.02)
        let single = try XCTUnwrap(GalleryMapFraming.region(for: [six[0]]))
        XCTAssertGreaterThan(single.span.latitudeDelta, 0)
        XCTAssertLessThan(single.span.latitudeDelta, 0.02)
        XCTAssertNil(GalleryMapFraming.region(for: []))
    }
}
