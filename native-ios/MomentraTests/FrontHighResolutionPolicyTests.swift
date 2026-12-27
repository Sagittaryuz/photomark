import XCTest
@testable import Momentra

final class FrontHighResolutionPolicyTests: XCTestCase {
    func testRequiresPhotoModeStandardAspectAndPhotosCopy() {
        XCTAssertTrue(FrontHighResolutionPolicy.allows(photoMode: true, standardAspect: true, photosCopy: true))
        XCTAssertFalse(FrontHighResolutionPolicy.allows(photoMode: false, standardAspect: true, photosCopy: true))
        XCTAssertFalse(FrontHighResolutionPolicy.allows(photoMode: true, standardAspect: false, photosCopy: true))
        XCTAssertFalse(FrontHighResolutionPolicy.allows(photoMode: true, standardAspect: true, photosCopy: false))
    }

    func testOnlySquareFourByThreeFormatWithMoreNativePixelsQualifies() {
        XCTAssertTrue(FrontHighResolutionPolicy.isCandidate(videoWidth: 4032, videoHeight: 4032,
            supportsStandardAspect: true, photoWidth: 4896, photoHeight: 4896))
        XCTAssertFalse(FrontHighResolutionPolicy.isCandidate(videoWidth: 4032, videoHeight: 3024,
            supportsStandardAspect: true, photoWidth: 4896, photoHeight: 4896))
        XCTAssertFalse(FrontHighResolutionPolicy.isCandidate(videoWidth: 4032, videoHeight: 4032,
            supportsStandardAspect: false, photoWidth: 4896, photoHeight: 4896))
        XCTAssertFalse(FrontHighResolutionPolicy.isCandidate(videoWidth: 4032, videoHeight: 4032,
            supportsStandardAspect: true, photoWidth: 4032, photoHeight: 4032))
    }

    func testCloserZoomRemainsWithinTheDeviceRange() {
        XCTAssertEqual(FrontHighResolutionPolicy.closerZoom(matched: 1.366, minimum: 1, maximum: 2)!, 1.5026, accuracy: 0.0001)
        XCTAssertEqual(FrontHighResolutionPolicy.closerZoom(matched: 1.9, minimum: 1, maximum: 2), 2)
        XCTAssertNil(FrontHighResolutionPolicy.closerZoom(matched: .nan, minimum: 1, maximum: 2))
    }

    func testCloserZoomPreservesRequestedFramingBeyondVideoUpscaleLimit() {
        let zoom = FrontHighResolutionPolicy.closerZoom(matched: 1.366, minimum: 1, maximum: 2)
        XCTAssertNotNil(zoom)
        if let zoom {
            XCTAssertEqual(zoom, 1.5026, accuracy: 0.0001)
            XCTAssertGreaterThan(zoom, 1.214) // The known limit applies to video, not proven final optical detail.
        }
        XCTAssertNil(FrontHighResolutionPolicy.closerZoom(matched: 0.9, minimum: 1, maximum: 2))
        XCTAssertNil(FrontHighResolutionPolicy.closerZoom(matched: 1.5, minimum: 1, maximum: .infinity))
    }
}
