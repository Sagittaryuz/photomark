import Foundation

/// Keep the display awake only for an active camera or an ongoing recording.
enum CameraAwakePolicy {
    static func keepsDisplayAwake(sceneActive: Bool, cameraVisible: Bool, recording: Bool) -> Bool {
        sceneActive && (cameraVisible || recording)
    }
}
