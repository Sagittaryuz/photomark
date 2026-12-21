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

    func testOnlyAnExplicitSettingsDestinationOpensSettings() {
        XCTAssertTrue(LockedCameraLaunchRoute.opensSettings([
            LockedCameraLaunchRoute.destinationKey: LockedCameraLaunchRoute.settings
        ]))
        for destination in [LockedCameraLaunchRoute.camera, LockedCameraLaunchRoute.gallery, LockedCameraLaunchRoute.video] {
            XCTAssertFalse(LockedCameraLaunchRoute.opensSettings([LockedCameraLaunchRoute.destinationKey: destination]))
        }
        XCTAssertFalse(LockedCameraLaunchRoute.opensSettings(nil))
        XCTAssertFalse(LockedCameraLaunchRoute.opensSettings([LockedCameraLaunchRoute.destinationKey: true]))
    }

    func testLockedShutterRejectsRequestsWhenCaptureIsUnavailable() {
        func allowed(_ ready: Bool = true, _ capturing: Bool = false, _ loaded: Bool = true,
                     _ opening: Bool = false, _ options: Bool = false) -> Bool {
            LockedCameraCapturePolicy.canRequest(ready: ready, capturing: capturing, contextLoaded: loaded,
                                                  openingApplication: opening, showingOptions: options)
        }
        XCTAssertTrue(allowed())
        XCTAssertFalse(allowed(false))
        XCTAssertFalse(allowed(true, true))
        XCTAssertFalse(allowed(true, false, false))
        XCTAssertFalse(allowed(true, false, true, true))
        XCTAssertFalse(allowed(true, false, true, false, true))
        XCTAssertTrue(allowed()) // closing the options restores the shutter
    }

    func testMirroringOnlyAppliesToEnabledFrontCamera() {
        XCTAssertTrue(LockedCameraCapturePolicy.shouldMirrorPhoto(frontFacing: true, enabled: true))
        XCTAssertFalse(LockedCameraCapturePolicy.shouldMirrorPhoto(frontFacing: true, enabled: false))
        XCTAssertFalse(LockedCameraCapturePolicy.shouldMirrorPhoto(frontFacing: false, enabled: true))
        XCTAssertFalse(LockedCameraCapturePolicy.shouldMirrorPhoto(frontFacing: false, enabled: false))
    }
}
