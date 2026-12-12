import Foundation

enum PhotoResolution {
    // Never manufacture a dimension or combine the width and height of different modes.
    static func largest<T>(_ supported: [T], ceiling: T? = nil,
                           dimensions: (T) -> (Int32, Int32)) -> T? {
        let limit = ceiling.map(dimensions) ?? (Int32.max, Int32.max)
        func area(_ value: T) -> Int64 {
            let (w, h) = dimensions(value)
            return Int64(w) * Int64(h)
        }
        return supported.filter {
            let (w, h) = dimensions($0)
            return w > 0 && h > 0 && w <= limit.0 && h <= limit.1
        }.max { area($0) < area($1) }
    }
}

#if canImport(AVFoundation)
import AVFoundation
import OSLog

extension PhotoResolution {
    static let log = Logger(subsystem: "br.com.momentra", category: "PhotoResolution")

    // Keep the photo preset's format, field of view and virtual camera. A manual
    // activeFormat switch would put the shared session in input-priority mode.
    static func configure(_ output: AVCapturePhotoOutput, for device: AVCaptureDevice) {
        output.maxPhotoQualityPrioritization = .quality
        if let maximum = largest(device.activeFormat.supportedMaxPhotoDimensions,
                                 dimensions: { ($0.width, $0.height) }) {
            output.maxPhotoDimensions = maximum
        }
    }

    static func prepare(_ settings: AVCapturePhotoSettings, output: AVCapturePhotoOutput, device: AVCaptureDevice?) {
        settings.photoQualityPrioritization = output.maxPhotoQualityPrioritization
        if let device, let target = largest(device.activeFormat.supportedMaxPhotoDimensions,
            ceiling: output.maxPhotoDimensions, dimensions: { ($0.width, $0.height) }) {
            settings.maxPhotoDimensions = target
            log.debug("requested \(target.width)x\(target.height) front \(device.position == .front) zoom \(Double(device.videoZoomFactor))")
        }
    }

    static func resolved(_ photo: AVCapturePhoto) {
        let actual = photo.resolvedSettings.photoDimensions
        log.debug("resolved \(actual.width)x\(actual.height)")
    }
}
#endif
