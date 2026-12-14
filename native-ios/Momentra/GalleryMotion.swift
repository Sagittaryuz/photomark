import Foundation

enum CameraHorizontalSwipe: Equatable {
    case openGallery

    static func progress(_ translation: CGSize, startX: CGFloat, width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0, startX.isFinite, translation.width.isFinite,
              translation.height.isFinite, startX >= 0,
              startX <= width else { return 0 }
        let distance = translation.width
        guard distance > 0, distance > abs(translation.height) * 1.35 else { return 0 }
        return min(1, distance / width)
    }

    static func route(_ translation: CGSize, startX: CGFloat, width: CGFloat) -> Self? {
        let distance = translation.width
        guard progress(translation, startX: startX, width: width) > 0, distance >= 82 else { return nil }
        return .openGallery
    }

    static func entryOffset(width: CGFloat, progress: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        return -width * (1 - min(1, max(0, progress.isFinite ? progress : 0)))
    }
}

enum GalleryInformationSwipe {
    static func shouldOpen(_ translation: CGSize, zoomed: Bool) -> Bool {
        guard !zoomed, translation.width.isFinite, translation.height.isFinite else { return false }
        return translation.height < -70 && -translation.height > abs(translation.width) * 1.5
    }
}

enum GalleryTimelineOrder {
    static func indices(for dates: [Date?]) -> [Int] {
        dates.indices.sorted { left, right in
            let a = dates[left] ?? .distantPast, b = dates[right] ?? .distantPast
            return a == b ? left < right : a < b
        }
    }
    static func sameDay(_ first: Date?, _ second: Date?) -> Bool {
        guard let first, let second else { return first == nil && second == nil }
        return Calendar.current.isDate(first, inSameDayAs: second)
    }
}

enum GalleryFraming {
    static func size(image: CGSize, viewport: CGSize, entire: Bool, scale: CGFloat) -> CGSize {
        guard [image.width, image.height, viewport.width, viewport.height, scale].allSatisfy({ $0 > 0 && $0.isFinite }) else { return .zero }
        let x = viewport.width / image.width, y = viewport.height / image.height
        let factor = (entire ? min(x, y) : max(x, y)) * scale
        return CGSize(width: image.width * factor, height: image.height * factor)
    }

    static func bounded(_ offset: CGSize, rendered: CGSize, viewport: CGSize) -> CGSize {
        let x = max(0, (rendered.width - viewport.width) / 2)
        let y = max(0, (rendered.height - viewport.height) / 2)
        return CGSize(width: max(-x, min(x, offset.width)), height: max(-y, min(y, offset.height)))
    }
}
