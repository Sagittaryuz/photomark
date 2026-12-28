import Foundation

struct GalleryMapRecord: Codable, Equatable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double

    var hasValidCoordinate: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

/// The information panel and map use the same scoped point when available.
enum GalleryInformationLocation {
    static func resolve(indexed: GalleryMapRecord?, latitude: Double?, longitude: Double?) -> GalleryMapRecord? {
        if let indexed, indexed.hasValidCoordinate { return indexed }
        guard let latitude, let longitude else { return nil }
        let embedded = GalleryMapRecord(id: "embedded", latitude: latitude, longitude: longitude)
        return embedded.hasValidCoordinate ? embedded : nil
    }

    static func label(_ location: GalleryMapRecord) -> String {
        let style = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "pt_BR"))
            .precision(.fractionLength(6))
        let latitude = abs(location.latitude).formatted(style)
        let longitude = abs(location.longitude).formatted(style)
        return "\(latitude)° \(location.latitude < 0 ? "S" : "N") · \(longitude)° \(location.longitude < 0 ? "W" : "E")"
    }
}

enum GalleryMapStatus {
    struct Counts: Equatable {
        let located: Int
        let pending: Int
        let failed: Int
        let missing: Int
    }

    static func counts(all: Set<String>, located: Set<String>, pending: Set<String>, failed: Set<String>) -> Counts {
        let found = all.intersection(located)
        let waiting = all.intersection(pending).subtracting(found)
        let errors = all.intersection(failed).subtracting(found).subtracting(waiting)
        return Counts(located: found.count, pending: waiting.count, failed: errors.count,
                      missing: all.subtracting(found).subtracting(waiting).subtracting(errors).count)
    }
}

/// A capture identifier is not a profile or account identity on its own.
enum GalleryMapIdentity {
    static func key(capture: String, profile: String?, scope: String?, organization: String?, source: String) -> String {
        let fields: [String]
        if let profile {
            fields = ["profile", scope ?? "unscoped", organization ?? "", profile, source, capture]
        } else {
            fields = ["source", source, capture]
        }
        return fields.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }

    static func displayKey(capture: String, profile: String?, scope: String?, organization: String?, source: String) -> String {
        let scoped = profile != nil && ((scope == "local" && organization == nil) ||
            (scope == "organization" && organization == profile))
        return key(capture: capture, profile: scoped ? profile : nil, scope: scope,
                   organization: organization, source: scoped ? "verified-profile" : source)
    }
}

/// Limits outstanding metadata reads. Each finished result is delivered without
/// waiting for unrelated cloud requests; cancellation never publishes a late result.
@MainActor enum GalleryMapWork {
    private final class Cursor {
        var next = 0
        func take(limit: Int) -> Int? {
            guard next < limit else { return nil }
            defer { next += 1 }
            return next
        }
    }

    static func run(count: Int, concurrency: Int = 4,
                    resolve: @escaping @MainActor (Int) async -> GalleryMapRecord?,
                    found: @escaping @MainActor (GalleryMapRecord) -> Void,
                    finished: @escaping @MainActor (Int) -> Void = { _ in }) async {
        guard count > 0 else { return }
        let cursor = Cursor()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<min(count, max(1, concurrency)) {
                group.addTask { @MainActor in
                    while !Task.isCancelled, let index = cursor.take(limit: count) {
                        let result = await resolve(index)
                        guard !Task.isCancelled else { return }
                        if let result, result.hasValidCoordinate { found(result) }
                        finished(index)
                    }
                }
            }
            await group.waitForAll()
        }
    }
}


/// Filter changes frame its photos; a manual pan/search is respected until then.
enum GalleryMapFramingPolicy {
    enum Action: Equatable { case fitPhotos, centerOnUser, wait }

    static func action(hasPhotos: Bool, hasUserLocation: Bool, force: Bool,
                       positionedByUser: Bool, searched: Bool, alreadyCentered: Bool,
                       pendingRecenter: Bool) -> Action {
        if pendingRecenter { return hasUserLocation ? .centerOnUser : .wait }
        if !force && (positionedByUser || searched) { return .wait }
        if hasPhotos { return .fitPhotos }
        if hasUserLocation && (force || !alreadyCentered) { return .centerOnUser }
        return .wait
    }
}
