import ImageIO
import UIKit

/// Only bytes supplied by the current locked capture are eligible. This helper
/// never reads the photo library, previous sessions, or another app container.
enum LockedCaptureThumbnail {
    static func make(from data: Data, maximumPixels: Int = 160) -> UIImage? {
        guard !data.isEmpty, maximumPixels > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixels
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
