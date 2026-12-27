import XCTest
@testable import Momentra

final class FrontCameraComparisonGeometryTests: XCTestCase {
    func testFieldOfViewUsesActualDistortionCorrectionState() {
        XCTAssertEqual(FrontCameraComparisonGeometry.fieldOfView(uncorrected: 84, corrected: 78, correctionEnabled: true), 78)
        XCTAssertEqual(FrontCameraComparisonGeometry.fieldOfView(uncorrected: 84, corrected: 78, correctionEnabled: false), 84)
        XCTAssertNil(FrontCameraComparisonGeometry.fieldOfView(uncorrected: 84, corrected: 0, correctionEnabled: true))
        XCTAssertNil(FrontCameraComparisonGeometry.fieldOfView(uncorrected: .nan, corrected: 78, correctionEnabled: false))
    }

    func testCenteredCropHandlesSquareAndAlreadyMatchingPictures() {
        XCTAssertEqual(FrontCameraComparisonGeometry.crop4x3(width: 4896, height: 4896, portrait: true),
                       CGRect(x: 612, y: 0, width: 3672, height: 4896))
        XCTAssertEqual(FrontCameraComparisonGeometry.crop4x3(width: 4896, height: 4896, portrait: false),
                       CGRect(x: 0, y: 612, width: 4896, height: 3672))
        XCTAssertEqual(FrontCameraComparisonGeometry.crop4x3(width: 3024, height: 4032, portrait: true),
                       CGRect(x: 0, y: 0, width: 3024, height: 4032))
        XCTAssertNil(FrontCameraComparisonGeometry.crop4x3(width: 0, height: 100, portrait: true))
        XCTAssertNil(FrontCameraComparisonGeometry.crop4x3(width: Int.max, height: 100, portrait: true))
    }

    func testMatchingFieldOfViewAtDifferentZoom() throws {
        let zoom = try XCTUnwrap(FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
            referenceDegrees: 73, referenceZoom: 1.5, candidateDegrees: 84, minimum: 1, maximum: 4))
        let original = 2 * atan(tan(73 * Double.pi / 360) / 1.5)
        let candidate = 2 * atan(tan(84 * Double.pi / 360) / zoom)
        XCTAssertEqual(candidate, original, accuracy: 1e-12)
        XCTAssertGreaterThan(zoom, 1.5)
    }

    func testSameFieldOfViewKeepsZoom() throws {
        let zoom = try XCTUnwrap(FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
            referenceDegrees: 73, referenceZoom: 1.5, candidateDegrees: 73, minimum: 1, maximum: 4))
        XCTAssertEqual(zoom, 1.5, accuracy: 1e-12)
    }

    func testInvalidOrOutOfRangeDoesNotClamp() {
        XCTAssertNil(FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
            referenceDegrees: 0, referenceZoom: 1.5, candidateDegrees: 84, minimum: 1, maximum: 4))
        XCTAssertNil(FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
            referenceDegrees: 73, referenceZoom: 1.5, candidateDegrees: 180, minimum: 1, maximum: 4))
        XCTAssertNil(FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
            referenceDegrees: .nan, referenceZoom: 1.5, candidateDegrees: 84, minimum: 1, maximum: 4))
        XCTAssertNil(FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
            referenceDegrees: 73, referenceZoom: 1.5, candidateDegrees: 84, minimum: 1, maximum: 1.6))
    }
}
