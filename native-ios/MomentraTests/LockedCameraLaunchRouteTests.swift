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
        XCTAssertFalse(LockedCameraLaunchRoute.opensGallery([LockedCameraLaunchRoute.destinationKey: LockedCameraLaunchRoute.video]))
    }

    func testOnlyAnExplicitVideoDestinationOpensVideo() {
        XCTAssertTrue(LockedCameraLaunchRoute.opensVideo([
            LockedCameraLaunchRoute.destinationKey: LockedCameraLaunchRoute.video
        ]))
        XCTAssertFalse(LockedCameraLaunchRoute.opensVideo(nil))
        XCTAssertFalse(LockedCameraLaunchRoute.opensVideo([LockedCameraLaunchRoute.destinationKey: LockedCameraLaunchRoute.camera]))
        XCTAssertFalse(LockedCameraLaunchRoute.opensVideo([LockedCameraLaunchRoute.destinationKey: LockedCameraLaunchRoute.gallery]))
        XCTAssertFalse(LockedCameraLaunchRoute.opensVideo([LockedCameraLaunchRoute.destinationKey: true]))
    }
}
