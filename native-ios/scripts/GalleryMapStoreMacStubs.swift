import Foundation
import CoreLocation

// These fixtures exist only in the isolated Swift package used by the CI script.
struct MapFixtureAsset { let location: CLLocation? }
struct OriginalFile { let url: URL }
struct GalleryFileInformation {
    init(url: URL) { if url.lastPathComponent.hasPrefix("slow-") { Thread.sleep(forTimeInterval: 0.8) } }
    var location: CLLocation? { nil }
}
struct MapFixtureProvider { let rawValue = "google" }
struct MapFixtureDestination { let accountHash: String }
struct MapFixtureCatalogEntry { let revision: String? }
struct GalleryCloudItem {
    let account: String
    let read: @MainActor () async throws -> CLLocationCoordinate2D?
    var revision: String? = nil
    var provider: MapFixtureProvider { .init() }
    var destination: MapFixtureDestination { .init(accountHash: account) }
    var catalogEntry: MapFixtureCatalogEntry { .init(revision: revision) }
    @MainActor func mapLocation() async throws -> CLLocationCoordinate2D? { try await read() }
}
struct GalleryItem {
    enum Source { case capture(OriginalFile), device(MapFixtureAsset), cloud(GalleryCloudItem) }
    let id: String
    let source: Source
    var date: Date? = nil
    var profile: CaptureProfileTag? = nil
    var captureIDForUpload: UUID? = nil
    var copies: [Source] = []
    var isVideo = false
    var storageID: String { id }
}
