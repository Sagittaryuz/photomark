import Foundation

/// Applies only to the opt-in Photos-backed front-photo path. Other modes keep
/// the existing camera and destination behavior.
enum FrontHighResolutionPolicy {
    static func allows(photoMode: Bool, standardAspect: Bool, photosCopy: Bool) -> Bool {
        photoMode && standardAspect && photosCopy
    }

    static func isCandidate(videoWidth: Int32, videoHeight: Int32, supportsStandardAspect: Bool,
                            photoWidth: Int32, photoHeight: Int32,
                            baselinePixels: Int64 = 4032 * 3024) -> Bool {
        guard supportsStandardAspect, videoWidth > 0, videoWidth == videoHeight,
              photoWidth > 0, photoWidth == photoHeight, photoWidth <= 100_000,
              baselinePixels > 0 else { return false }
        return Int64(photoWidth) * Int64(photoHeight) * 3 / 4 > baselinePixels
    }

    /// The user asked for a slightly tighter view than the comparison frame.
    /// The actual field of view remains a device-dependent hardware result.
    static func closerZoom(matched: Double, minimum: Double, maximum: Double, videoUpscaleLimit: Double) -> Double? {
        guard [matched, minimum, maximum, videoUpscaleLimit].allSatisfy(\.isFinite), minimum > 0,
              maximum >= minimum, matched >= minimum, matched <= maximum, videoUpscaleLimit >= minimum else { return nil }
        let target = min(maximum, matched * 1.1)
        // This is the documented limit for the video format; it is not proof
        // of independent optical pixels in the later processed photo.
        guard target <= videoUpscaleLimit else { return nil }
        return target
    }
}
