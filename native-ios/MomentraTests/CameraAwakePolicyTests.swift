import XCTest
@testable import Momentra

final class CameraAwakePolicyTests: XCTestCase {
    func testActiveCameraKeepsDisplayAwakeBeforeAndDuringRecording() {
        XCTAssertTrue(CameraAwakePolicy.keepsDisplayAwake(sceneActive: true, cameraVisible: true, recording: false))
        XCTAssertTrue(CameraAwakePolicy.keepsDisplayAwake(sceneActive: true, cameraVisible: true, recording: true))
    }

    func testRecordingKeepsDisplayAwakeEvenWhenControlsAreCovered() {
        XCTAssertTrue(CameraAwakePolicy.keepsDisplayAwake(sceneActive: true, cameraVisible: false, recording: true))
        XCTAssertFalse(CameraAwakePolicy.keepsDisplayAwake(sceneActive: true, cameraVisible: false, recording: false))
    }

    func testInactiveSceneNeverHoldsDisplayAwakeAndResumingCameraDoes() {
        for camera in [false, true] {
            for recording in [false, true] {
                XCTAssertFalse(CameraAwakePolicy.keepsDisplayAwake(sceneActive: false, cameraVisible: camera, recording: recording))
            }
        }
        XCTAssertTrue(CameraAwakePolicy.keepsDisplayAwake(sceneActive: true, cameraVisible: true, recording: false))
    }
}
