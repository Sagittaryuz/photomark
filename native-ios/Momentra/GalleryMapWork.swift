import Foundation

struct GalleryMapRecord: Codable, Equatable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double

    var hasValidCoordinate: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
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
