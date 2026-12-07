import XCTest
@testable import Momentra

final class LockedCameraLaunchRouteTests: XCTestCase {
    func testOnlyAnExplicitGalleryDestinationOpensGallery() {
        XCTAssertTrue(LockedCameraLaunchRoute.opensGallery([
            LockedCameraLaunchRoute.destinationKey: LockedCameraLaunchRoute.gallery
        ]))
        XCTAssertFalse(LockedCameraLaunchRoute.opensGallery(nil))
        XCTAssertFalse(LockedCameraLaunchRoute.opensGallery([LockedCameraLaunchRoute.destinationKey: "camera"]))
        XCTAssertFalse(LockedCameraLaunchRoute.opensGallery([LockedCameraLaunchRoute.destinationKey: true]))
    }
}
