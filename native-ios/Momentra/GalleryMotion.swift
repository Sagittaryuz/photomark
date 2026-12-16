import Foundation

/// Measure in the fixed coordinate space, even when the view moves under the finger.
enum GalleryPull {
    enum Direction { case right, down, up }

    static func translation(_ point: CGPoint) -> CGSize {
        CGSize(width: point.x, height: point.y)
    }

    static func distance(_ value: CGSize, toward direction: Direction) -> CGFloat {
        guard value.width.isFinite, value.height.isFinite else { return 0 }
        let along = direction == .right ? value.width : (direction == .down ? value.height : -value.height)
        let across = direction == .right ? value.height : value.width
        let dominance: CGFloat = direction == .up ? 1.5 : (direction == .down ? 1.4 : 1.35)
        return along > abs(across) * dominance ? along : 0
    }

    /// A short flick needs deliberate travel first. Reversing before lift can cancel a long pull.
    static func commits(_ value: CGSize, predicted: CGSize?, toward direction: Direction, threshold: CGFloat = 82) -> Bool {
        let travel = distance(value, toward: direction)
        guard travel >= 32, threshold.isFinite, threshold > 0 else { return false }
        guard let predicted else { return travel >= threshold }
        let endpoint = distance(predicted, toward: direction)
        if travel >= threshold { return endpoint >= threshold * 0.65 }
        return endpoint >= threshold && endpoint > travel
    }

    /// UIKit reports points per second. The grid uses the fast scroll deceleration rate.
    static func projected(_ value: CGSize, velocity: CGPoint, deceleration: CGFloat) -> CGSize {
        guard deceleration > 0, deceleration < 1, velocity.x.isFinite, velocity.y.isFinite else { return value }
        let duration = deceleration / (1 - deceleration) / 1000
        return CGSize(width: value.width + velocity.x * duration, height: value.height + velocity.y * duration)
    }
}

enum CameraModeDrag {
    static let threshold: CGFloat = 6

    static func target(_ movement: CGSize, predicted: CGSize, selectedRight: Bool) -> Bool? {
        guard movement.width.isFinite, movement.height.isFinite, predicted.width.isFinite,
              abs(movement.width) >= threshold, abs(movement.width) > abs(movement.height),
              abs(predicted.width) >= threshold, (movement.width > 0) == (predicted.width > 0),
              (movement.width > 0) != selectedRight else { return nil }
        return movement.width > 0
    }
}

enum CameraHorizontalSwipe: Equatable {
    case openGallery

    static func progress(_ translation: CGSize, startX: CGFloat, width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0, startX.isFinite, translation.width.isFinite,
              translation.height.isFinite, startX >= 0,
              startX <= width else { return 0 }
        return min(1, GalleryPull.distance(translation, toward: .right) / width)
    }

    static func route(_ translation: CGSize, startX: CGFloat, width: CGFloat, predicted: CGSize? = nil) -> Self? {
        guard progress(translation, startX: startX, width: width) > 0,
              GalleryPull.commits(translation, predicted: predicted, toward: .right) else { return nil }
        return .openGallery
    }

    static func entryOffset(width: CGFloat, progress: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        return -width * (1 - min(1, max(0, progress.isFinite ? progress : 0)))
    }
}

enum GalleryInformationSwipe {
    static func shouldOpen(_ translation: CGSize, zoomed: Bool, predicted: CGSize? = nil) -> Bool {
        !zoomed && GalleryPull.commits(translation, predicted: predicted, toward: .up, threshold: 70)
    }
}

/// Keep only positions and presentation metadata. Never retain images or a previous account's items.
struct GalleryFilmstripTimeline<ID: Hashable> {
    struct Entry: Identifiable, Equatable {
        let id: ID
        let itemIndex: Int
        let position: Int
        let date: Date?
    }
    let entries: [Entry]
    private let positions: [ID: Int]

    init<Item: Identifiable>(_ items: [Item], date: (Item) -> Date?) where Item.ID == ID {
        let dates = items.map(date)
        let indices = GalleryTimelineOrder.indices(for: dates)
        var lookup = [ID: Int](minimumCapacity: items.count)
        var ordered: [Entry] = []
        ordered.reserveCapacity(items.count)
        for (position, index) in indices.enumerated() {
            let id = items[index].id
            ordered.append(Entry(id: id, itemIndex: index, position: position, date: dates[index]))
            lookup[id] = position
        }
        entries = ordered
        positions = lookup
    }

    func startsDay(_ entry: Entry) -> Bool {
        entry.position > 0 && !GalleryTimelineOrder.sameDay(entries[entry.position - 1].date, entry.date)
    }

    func entry(for id: ID?) -> Entry? {
        if let id, let position = positions[id] { return entries[position] }
        return entries.first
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

    /// Preserve the point between the fingers, relative to the viewport centre.
    static func anchored(_ offset: CGSize, factor: CGFloat, at point: CGPoint,
                         rendered: CGSize, viewport: CGSize) -> CGSize {
        guard factor.isFinite, factor > 0, point.x.isFinite, point.y.isFinite else { return .zero }
        let next = CGSize(width: offset.width * factor + (viewport.width / 2 - point.x) * (factor - 1),
                          height: offset.height * factor + (viewport.height / 2 - point.y) * (factor - 1))
        return bounded(next, rendered: rendered, viewport: viewport)
    }

    static func pan(_ offset: CGSize, rendered: CGSize, viewport: CGSize, resisting: Bool) -> CGSize {
        let limit = bounded(offset, rendered: rendered, viewport: viewport)
        guard resisting else { return limit }
        func resistance(_ extra: CGFloat, length: CGFloat) -> CGFloat {
            let margin = min(48, max(1, length / 8))
            return extra * 0.55 * margin / (margin + abs(extra) * 0.55)
        }
        return CGSize(width: limit.width + resistance(offset.width - limit.width, length: viewport.width),
                      height: limit.height + resistance(offset.height - limit.height, length: viewport.height))
    }

    static func bounded(_ offset: CGSize, rendered: CGSize, viewport: CGSize) -> CGSize {
        let x = max(0, (rendered.width - viewport.width) / 2)
        let y = max(0, (rendered.height - viewport.height) / 2)
        return CGSize(width: max(-x, min(x, offset.width)), height: max(-y, min(y, offset.height)))
    }
}
