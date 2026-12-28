import Foundation
import CoreLocation
import SwiftUI

extension GalleryItem {
    /// Private owner rows use a separate, authenticated route and never enter this cache.
    private var mapSourceScope: String {
        switch source {
        case .capture, .device: return "local"
        case .cloud(let item):
            let account = "\(item.provider.rawValue)/\(item.destination.accountHash)"
            guard let revision = item.catalogEntry.revision, !revision.isEmpty else { return account }
            return account + "/version/" + revision
        }
    }

    private var mapCaptureIdentity: String {
        guard let tag = profile, let capture = captureIDForUpload,
              (tag.scope == "local" && tag.organizationID == nil ||
               tag.scope == "organization" && tag.organizationID == tag.id) else { return storageID }
        return (isVideo ? "video/" : "") + capture.uuidString
    }

    var mapRecordKey: String {
        return GalleryMapIdentity.key(capture: mapCaptureIdentity,
            profile: profile?.id.uuidString, scope: profile?.scope,
            organization: profile?.organizationID?.uuidString, source: mapSourceScope)
    }

    var mapDisplayKey: String {
        GalleryMapIdentity.displayKey(capture: mapCaptureIdentity,
            profile: profile?.id.uuidString, scope: profile?.scope,
            organization: profile?.organizationID?.uuidString, source: mapSourceScope)
    }
}

/// Serializes cache writes and rejects delayed snapshots from older preparations.
private actor GalleryMapCache {
    private let file: URL?
    private var generation = 0
    private var revision = 0

    init(file: URL?) { self.file = file }

    func begin(_ next: Int) {
        guard next > generation else { return }
        generation = next
        revision = 0
    }

    func read() -> [GalleryMapRecord] {
        guard let file, let data = try? Data(contentsOf: file), data.count <= 32_000_000,
              let values = try? JSONDecoder().decode([GalleryMapRecord].self, from: data) else { return [] }
        return values.filter(\.hasValidCoordinate)
    }

    func save(_ records: [GalleryMapRecord], generation: Int, revision: Int) {
        guard generation == self.generation, revision > self.revision, let file,
              let data = try? JSONEncoder().encode(records) else { return }
        self.revision = revision
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

@MainActor final class GalleryMapStore: ObservableObject {
    @Published private(set) var records: [GalleryMapRecord] = []
    @Published private(set) var loading = false
    @Published private(set) var pendingKeys = Set<String>()
    @Published private(set) var failedKeys = Set<String>()
    private let cache: GalleryMapCache
    private var generation = 0
    private var restored = false

    private static var defaultCacheFile: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FotomarcoMapLocations-v3.json")
    }

    init() { cache = GalleryMapCache(file: Self.defaultCacheFile) }

    init(cacheFile: URL?) { cache = GalleryMapCache(file: cacheFile) }

    #if DEBUG
    init(testRecords: [GalleryMapRecord]) {
        records = testRecords
        restored = true
        cache = GalleryMapCache(file: nil)
    }
    #endif

    func prepare(items: [GalleryItem], priorityKeys: Set<String> = [], lookup suppliedLookup: PhotoProfileLookup? = nil) async {
        generation += 1
        let current = generation
        loading = !items.isEmpty
        pendingKeys = priorityKeys
        defer { if generation == current { loading = false; pendingKeys = [] } }
        await cache.begin(current)
        guard generation == current, !Task.isCancelled else { return }
        if !restored {
            let cached = await cache.read()
            guard generation == current, !Task.isCancelled else { return }
            restored = true
            if !cached.isEmpty { records = cached }
        }
        guard !items.isEmpty else { return }

        // Original and processed variants can have the same scoped identity but
        // different metadata. Keep every proven variant as a location source.
        // Unscoped captures are deliberately not joined by UUID alone.
        var photos: [(item: GalleryItem, sources: [GalleryItem.Source])] = []
        var offsets: [String: Int] = [:]
        for item in items.reversed() {
            let key = item.mapRecordKey
            if let index = offsets[key] {
                let prior = photos[index].item
                if let tag = item.profile, let oldTag = prior.profile,
                   let capture = item.captureIDForUpload, capture == prior.captureIDForUpload,
                   tag.id == oldTag.id, tag.scope == oldTag.scope, tag.organizationID == oldTag.organizationID,
                   (tag.scope == "local" && tag.organizationID == nil ||
                    tag.scope == "organization" && tag.organizationID == tag.id) {
                    photos[index].sources.append(contentsOf: [item.source] + item.copies)
                }
            } else {
                offsets[key] = photos.count
                photos.append((item, [item.source] + item.copies))
            }
        }
        let ordered = photos.filter { priorityKeys.contains($0.item.mapRecordKey) } +
                      photos.filter { !priorityKeys.contains($0.item.mapRecordKey) }
        failedKeys.subtract(ordered.map { $0.item.mapRecordKey })
        let lookup: PhotoProfileLookup
        if let suppliedLookup { lookup = suppliedLookup }
        else { lookup = await Task.detached(priority: .utility) { PhotoProfileIndex.load() }.value }
        guard generation == current, !Task.isCancelled else { return }

        var known = Dictionary(records.filter(\.hasValidCoordinate).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        var local: [(String, [URL])] = []
        var cloud: [(String, [GalleryCloudItem])] = []
        var visiblePending = priorityKeys
        var changed = false
        for group in ordered {
            let item = group.item
            let key = item.mapRecordKey
            let sources = group.sources
            var point: CLLocationCoordinate2D?
            if let id = item.captureIDForUpload, let tag = item.profile, let recorded = lookup.captures[id],
               tag.id == recorded.id, tag.scope == recorded.scope, tag.organizationID == recorded.organizationID {
                point = lookup.locations[id]
            }
            if point == nil {
                point = sources.compactMap { source -> CLLocationCoordinate2D? in
                    if case .device(let asset) = source { return asset.location?.coordinate }
                    return nil
                }.first
            }
            if let point, CLLocationCoordinate2DIsValid(point) {
                let current = GalleryMapRecord(id: key, latitude: point.latitude, longitude: point.longitude)
                if known[key] != current { known[key] = current; changed = true }
                visiblePending.remove(key)
                continue
            }
            // A PhotoKit asset is authoritative for its own current location.
            // If that location was removed, discard the prior cached point;
            // another verified file can still be inspected below.
            let hasDeviceSource = sources.contains { if case .device = $0 { return true }; return false }
            if hasDeviceSource, known.removeValue(forKey: key) != nil { changed = true }
            if known[key] != nil { visiblePending.remove(key); continue }
            // A movie has no JPEG EXIF to scan. Only a recorded capture or
            // PhotoKit location can position it; never infer from nearby photos.
            if item.isVideo { visiblePending.remove(key); continue }
            let urls = sources.compactMap { source -> URL? in
                if case .capture(let file) = source { return file.url }; return nil
            }
            let providers = sources.compactMap { source -> GalleryCloudItem? in
                if case .cloud(let item) = source { return item }; return nil
            }
            if !urls.isEmpty { local.append((key, urls)) }
            if !providers.isEmpty { cloud.append((key, providers)) }
            if urls.isEmpty && providers.isEmpty { visiblePending.remove(key) }
        }
        pendingKeys = visiblePending

        var revision = 0
        var pending = 0
        var immediate = 0
        var flushTask: Task<Void, Never>?
        func publish() {
            guard generation == current else { return }
            pending = 0
            records = Array(known.values)
            revision += 1
            let snapshot = records, version = revision, cache = cache
            Task(priority: .utility) { await cache.save(snapshot, generation: current, revision: version) }
        }
        func accept(_ record: GalleryMapRecord) {
            guard generation == current, record.hasValidCoordinate else { return }
            known[record.id] = record
            failedKeys.remove(record.id)
            if visiblePending.remove(record.id) != nil { pendingKeys = visiblePending }
            pending += 1
            if immediate < 6 || pending >= 24 {
                immediate += 1
                flushTask?.cancel(); flushTask = nil
                publish()
            } else if flushTask == nil {
                flushTask = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                    guard generation == current, !Task.isCancelled else { return }
                    flushTask = nil
                    if pending > 0 { publish() }
                }
            }
        }
        defer {
            flushTask?.cancel()
            if generation == current && pending > 0 { publish() }
        }
        if changed {
            publish()
        } else if !records.isEmpty {
            // A preceding preparation may have been cancelled before its
            // asynchronous checkpoint reached disk. Preserve its results.
            revision += 1
            let snapshot = records, version = revision, cache = cache
            Task(priority: .utility) { await cache.save(snapshot, generation: current, revision: version) }
        }

        let cloudKeys = Set(cloud.map(\.0))
        func readLocal(_ entries: [(String, [URL])]) async {
            await GalleryMapWork.run(count: entries.count, resolve: { index in
                let (key, urls) = entries[index]
                for url in urls {
                    guard !Task.isCancelled else { return nil }
                    let point = await Task.detached(priority: .utility) { GalleryFileInformation(url: url).location?.coordinate }.value
                    if let point, CLLocationCoordinate2DIsValid(point) {
                        return .init(id: key, latitude: point.latitude, longitude: point.longitude)
                    }
                }
                return nil
            }, found: accept, finished: { index in
                let key = entries[index].0
                if (known[key] != nil || !cloudKeys.contains(key)), visiblePending.remove(key) != nil {
                    self.pendingKeys = visiblePending
                }
            })
        }
        func readCloud(_ entries: [(String, [GalleryCloudItem])]) async {
            let unresolved = entries.filter { known[$0.0] == nil }
            await GalleryMapWork.run(count: unresolved.count, resolve: { index in
                let (key, providers) = unresolved[index]
                var failed = false
                for provider in providers {
                    guard !Task.isCancelled, self.generation == current else { return nil }
                    do {
                        if let point = try await provider.mapLocation(), CLLocationCoordinate2DIsValid(point) {
                            return .init(id: key, latitude: point.latitude, longitude: point.longitude)
                        }
                    } catch { failed = true }
                }
                if failed && !Task.isCancelled && self.generation == current { self.failedKeys.insert(key) }
                return nil
            }, found: accept, finished: { index in
                if visiblePending.remove(unresolved[index].0) != nil { self.pendingKeys = visiblePending }
            })
        }
        func checkpoint() {
            if pending > 0 { flushTask?.cancel(); flushTask = nil; publish() }
        }

        await readLocal(local.filter { priorityKeys.contains($0.0) })
        guard generation == current, !Task.isCancelled else { return }
        checkpoint()
        await readCloud(cloud.filter { priorityKeys.contains($0.0) })
        guard generation == current, !Task.isCancelled else { return }
        checkpoint()
        await readLocal(local.filter { !priorityKeys.contains($0.0) })
        guard generation == current, !Task.isCancelled else { return }
        checkpoint()
        await readCloud(cloud.filter { !priorityKeys.contains($0.0) })
    }
}

struct GalleryMapGroup: Codable, Identifiable {
    let id: String
    let latitude: Double
    let longitude: Double
    let itemIDs: [String]
}

struct GalleryMapIndex: Codable {
    let records: [GalleryMapRecord]
    let levels: [[GalleryMapGroup]]

    static func zoom(for span: Double) -> Int {
        guard span.isFinite, span > 0 else { return 0 }
        return max(0, min(20, Int(floor(log2(360 / span)))))
    }

    static func build(_ input: [GalleryMapRecord]) -> GalleryMapIndex {
        let records = input.filter {
            CLLocationCoordinate2DIsValid(.init(latitude: $0.latitude, longitude: $0.longitude))
        }.sorted { $0.id < $1.id }
        let levels = (0...20).map { zoom -> [GalleryMapGroup] in
            let divisions = pow(2.0, Double(zoom))
            let groups = Dictionary(grouping: records) { record in
                let x = Int(floor((record.longitude + 180) / 360 * divisions))
                let y = Int(floor((record.latitude + 90) / 180 * divisions))
                return "\(zoom):\(x):\(y)"
            }
            return groups.map { key, values in
                let count = Double(values.count)
                return GalleryMapGroup(id: key, latitude: values.reduce(0) { $0 + $1.latitude } / count,
                    longitude: values.reduce(0) { $0 + $1.longitude } / count, itemIDs: values.map(\.id))
            }.sorted { $0.id < $1.id }
        }
        return GalleryMapIndex(records: records, levels: levels)
    }
}
