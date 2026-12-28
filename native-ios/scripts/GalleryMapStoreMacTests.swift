import XCTest
import CoreLocation
@testable import Momentra

final class GalleryMapStoreMacTests: XCTestCase {
    @MainActor func testRemoteRevisionDoesNotReusePreviousCoordinates() async {
        let store = GalleryMapStore(cacheFile: nil)
        let old = GalleryItem(id: "cloud", source: .cloud(.init(account: "a", read: {
            .init(latitude: -17, longitude: -51)
        }, revision: "one")))
        let changed = GalleryItem(id: "cloud", source: .cloud(.init(account: "a", read: {
            .init(latitude: -18, longitude: -52)
        }, revision: "two")))
        await store.prepare(items: [old], lookup: PhotoProfileLookup())
        await store.prepare(items: [changed], lookup: PhotoProfileLookup())
        XCTAssertNotEqual(old.mapRecordKey, changed.mapRecordKey)
        XCTAssertEqual(store.records.first(where: { $0.id == changed.mapRecordKey })?.latitude, -18)
    }

    @MainActor func testChangedPhotoLibraryLocationReplacesCachedPoint() async {
        let store = GalleryMapStore(cacheFile: nil)
        let old = GalleryItem(id: "same-photo", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))))
        let changed = GalleryItem(id: "same-photo", source: .device(.init(location: CLLocation(latitude: -18, longitude: -52))))
        await store.prepare(items: [old], lookup: PhotoProfileLookup())
        XCTAssertEqual(store.records.first?.latitude, -17)
        await store.prepare(items: [changed], lookup: PhotoProfileLookup())
        XCTAssertEqual(store.records.first?.latitude, -18)
        XCTAssertEqual(store.records.first?.longitude, -52)
    }

    @MainActor func testRemovedPhotoLibraryLocationDoesNotKeepCachedPoint() async {
        let store = GalleryMapStore(cacheFile: nil)
        let old = GalleryItem(id: "same-photo", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))))
        let removed = GalleryItem(id: "same-photo", source: .device(.init(location: nil)))
        await store.prepare(items: [old], lookup: PhotoProfileLookup())
        XCTAssertTrue(store.records.contains { $0.id == old.mapRecordKey })
        await store.prepare(items: [removed], lookup: PhotoProfileLookup())
        XCTAssertFalse(store.records.contains { $0.id == removed.mapRecordKey })
    }

    @MainActor func testKnownLocationAppearsBeforeSlowCloudAndSurvivesCancellation() async throws {
        let store = GalleryMapStore(cacheFile: nil)
        let local = GalleryItem(id: "today", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))))
        let slow = GalleryItem(id: "old", source: .cloud(.init(account: "one", read: {
            try await Task.sleep(nanoseconds: 800_000_000)
            return nil
        })))
        let task = Task { await store.prepare(items: [slow, local], priorityKeys: [local.mapRecordKey],
                                              lookup: PhotoProfileLookup()) }
        for _ in 0..<100 where store.records.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(store.records.map(\.id), [local.mapRecordKey])
        XCTAssertFalse(store.pendingKeys.contains(local.mapRecordKey))
        XCTAssertTrue(store.loading)
        task.cancel()
        await task.value
        XCTAssertEqual(store.records.map(\.id), [local.mapRecordKey])
    }

    @MainActor func testActiveFilterIsPrioritizedBeforeSlowHistory() async throws {
        let store = GalleryMapStore(cacheFile: nil)
        let today = GalleryItem(id: "today", source: .cloud(.init(account: "one", read: {
            CLLocationCoordinate2D(latitude: -17, longitude: -51)
        })))
        let old = (0..<783).map { index in
            GalleryItem(id: "old-\(index)", source: .cloud(.init(account: "one", read: {
                try await Task.sleep(nanoseconds: 800_000_000)
                return nil
            })))
        }
        let task = Task { await store.prepare(items: [today] + old,
                                              priorityKeys: [today.mapRecordKey], lookup: PhotoProfileLookup()) }
        for _ in 0..<100 where !store.records.contains(where: { $0.id == today.mapRecordKey }) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(store.records.contains { $0.id == today.mapRecordKey })
        XCTAssertFalse(store.pendingKeys.contains(today.mapRecordKey))
        task.cancel()
        await task.value
    }

    @MainActor func testTransientFailureCanRetryAndASecondProviderCanResolve() async {
        let store = GalleryMapStore(cacheFile: nil)
        let unavailable = GalleryItem(id: "photo", source: .cloud(.init(account: "one", read: {
            throw URLError(.timedOut)
        })))
        await store.prepare(items: [unavailable], lookup: PhotoProfileLookup())
        XCTAssertTrue(store.failedKeys.contains(unavailable.mapRecordKey))
        XCTAssertFalse(store.loading)
        let retry = GalleryItem(id: "photo", source: .cloud(.init(account: "one", read: {
            throw URLError(.timedOut)
        })), copies: [.cloud(.init(account: "two", read: {
            CLLocationCoordinate2D(latitude: -17, longitude: -51)
        }))])
        await store.prepare(items: [retry], lookup: PhotoProfileLookup())
        XCTAssertTrue(store.records.contains { $0.id == retry.mapRecordKey })
        XCTAssertFalse(store.failedKeys.contains(retry.mapRecordKey))
    }

    @MainActor func testVisibleCloudPhotoDoesNotWaitForUnrelatedSlowLocalHistory() async throws {
        let store = GalleryMapStore(cacheFile: nil)
        let today = GalleryItem(id: "today", source: .cloud(.init(account: "one", read: {
            CLLocationCoordinate2D(latitude: -17, longitude: -51)
        })))
        let old = (0..<16).map { index in
            GalleryItem(id: "old-\(index)", source: .capture(.init(url: URL(fileURLWithPath: "/slow-\(index).jpg"))))
        }
        let task = Task { await store.prepare(items: [today] + old,
                                              priorityKeys: [today.mapRecordKey], lookup: PhotoProfileLookup()) }
        for _ in 0..<100 where !store.records.contains(where: { $0.id == today.mapRecordKey }) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(store.records.contains { $0.id == today.mapRecordKey })
        task.cancel()
        await task.value
    }

    @MainActor func testLateResponseCannotReplaceNewerPreparation() async throws {
        let store = GalleryMapStore(cacheFile: nil)
        let stale = GalleryItem(id: "photo", source: .cloud(.init(account: "one", read: {
            try? await Task.sleep(nanoseconds: 300_000_000)
            return CLLocationCoordinate2D(latitude: 40, longitude: -74)
        })))
        let fresh = GalleryItem(id: "photo", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))))
        let old = Task { await store.prepare(items: [stale], lookup: PhotoProfileLookup()) }
        try await Task.sleep(nanoseconds: 30_000_000)
        await store.prepare(items: [fresh], lookup: PhotoProfileLookup())
        await old.value
        XCTAssertTrue(store.records.contains { $0.id == fresh.mapRecordKey && $0.latitude == -17 })
        XCTAssertFalse(store.records.contains { $0.id == stale.mapRecordKey })
    }

    @MainActor func testCoordinatesAreRestoredFromPrivateCache() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("map-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = GalleryMapStore(cacheFile: file)
        let photo = GalleryItem(id: "today", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))))
        await first.prepare(items: [photo], lookup: PhotoProfileLookup())
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: file.path) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let second = GalleryMapStore(cacheFile: file)
        await second.prepare(items: [], lookup: PhotoProfileLookup())
        XCTAssertEqual(second.records.map(\.id), [photo.mapRecordKey])
    }

    @MainActor func testSameCaptureIdentifierKeepsProfilesAndAccountsSeparate() async {
        let store = GalleryMapStore(cacheFile: nil)
        let capture = UUID(), organization = UUID(), personal = UUID()
        let local = GalleryItem(id: "personal", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))),
                                profile: .init(id: personal, name: "Pessoal", scope: "local"), captureIDForUpload: capture)
        let team = GalleryItem(id: "business", source: .device(.init(location: CLLocation(latitude: -18, longitude: -52))),
                               profile: .init(id: organization, name: "Empresa", organizationID: organization, scope: "organization"),
                               captureIDForUpload: capture)
        let firstAccount = GalleryItem(id: "cloud-one", source: .cloud(.init(account: "one", read: { nil })), captureIDForUpload: capture)
        let secondAccount = GalleryItem(id: "cloud-two", source: .cloud(.init(account: "two", read: { nil })), captureIDForUpload: capture)
        XCTAssertEqual(Set([local.mapRecordKey, team.mapRecordKey, firstAccount.mapRecordKey, secondAccount.mapRecordKey]).count, 4)
        await store.prepare(items: [local, team], lookup: PhotoProfileLookup())
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.records.first(where: { $0.id == local.mapRecordKey })?.latitude, -17)
        XCTAssertEqual(store.records.first(where: { $0.id == team.mapRecordKey })?.latitude, -18)
    }

    func testMapProjectionUsesOnlyTheFilteredPhotos() {
        let today = GalleryItem(id: "today", source: .device(.init(location: nil)))
        let old = GalleryItem(id: "old", source: .device(.init(location: nil)))
        let records = [GalleryMapRecord(id: today.mapRecordKey, latitude: -17, longitude: -51),
                       GalleryMapRecord(id: old.mapRecordKey, latitude: 40, longitude: -74)]
        let markers = GalleryMapMarker.project([today], records: records)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers.first?.item.id, "today")
        XCTAssertEqual(markers.first?.coordinate.latitude, -17)
    }

    @MainActor func testLocatedVideoAppearsWithoutSharingLocationAcrossProfilesOrWithPhotos() async {
        let store = GalleryMapStore(cacheFile: nil)
        let capture = UUID(), personal = UUID(), company = UUID()
        let personalTag = CaptureProfileTag(id: personal, name: "Pessoal", scope: "local")
        let companyTag = CaptureProfileTag(id: company, name: "Empresa", organizationID: company, scope: "organization")
        let video = GalleryItem(id: "video", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))),
                                profile: personalTag, captureIDForUpload: capture, isVideo: true)
        let otherVideo = GalleryItem(id: "other-video", source: .device(.init(location: nil)),
                                     profile: companyTag, captureIDForUpload: capture, isVideo: true)
        let photo = GalleryItem(id: "photo", source: .device(.init(location: nil)),
                                profile: personalTag, captureIDForUpload: capture)
        await store.prepare(items: [video, otherVideo, photo], lookup: PhotoProfileLookup())
        XCTAssertNotEqual(video.mapRecordKey, photo.mapRecordKey)
        XCTAssertNotEqual(video.mapRecordKey, otherVideo.mapRecordKey)
        XCTAssertEqual(GalleryMapMarker.forDisplay([video, otherVideo, photo], records: store.records).map(\.item.id), ["video"])
        XCTAssertTrue(GalleryMapMarker.forDisplay([otherVideo, photo], records: store.records).isEmpty)
    }

    func testNearbyPhotosKeepDistinctProfilesAndPreferProcessedCopy() {
        let id = UUID(), personal = UUID(), organization = UUID()
        let origin = CLLocationCoordinate2D(latitude: -17, longitude: -51)
        let personalTag = CaptureProfileTag(id: personal, name: "Pessoal", scope: "local")
        let businessTag = CaptureProfileTag(id: organization, name: "Empresa", organizationID: organization, scope: "organization")
        let original = GalleryItem(id: "photo/original", source: .device(.init(location: nil)),
                                   profile: personalTag, captureIDForUpload: id)
        let processed = GalleryItem(id: "photo/processed", source: .device(.init(location: nil)),
                                    profile: personalTag, captureIDForUpload: id)
        let company = GalleryItem(id: "company/processed", source: .device(.init(location: nil)),
                                  profile: businessTag, captureIDForUpload: id)
        let markers = [original, processed, company].map {
            GalleryMapMarker(id: $0.mapRecordKey, coordinate: origin, item: $0)
        }
        let result = GalleryMapAreaFixture.photos(in: markers, center: origin, radius: 100)
        XCTAssertEqual(Set(result.map(\.id)), Set([processed.id, company.id]))
    }
}


extension GalleryMapStoreMacTests {
    func testMapChoosesLocatedSourceBeforeDeduplicatingTheSameCapture() {
        let capture = UUID(), profile = CaptureProfileTag(id: UUID(), name: "Synthetic", scope: "local")
        let local = GalleryItem(id: "original", source: .device(.init(location: nil)),
                                profile: profile, captureIDForUpload: capture)
        let cloud = GalleryItem(id: "processed", source: .cloud(.init(account: "one", read: { nil })),
                                profile: profile, captureIDForUpload: capture)
        XCTAssertEqual(local.mapDisplayKey, cloud.mapDisplayKey)
        XCTAssertNotEqual(local.mapRecordKey, cloud.mapRecordKey)
        let record = GalleryMapRecord(id: local.mapRecordKey, latitude: -17, longitude: -51)
        for items in [[local, cloud], [cloud, local]] {
            let displayed = GalleryMapMarker.forDisplay(items, records: [record])
            XCTAssertEqual(displayed.map(\.item.id), [local.id])
        }
        XCTAssertTrue(GalleryMapMarker.forDisplay([local, cloud], records: []).isEmpty)
    }

    func testMapDoesNotTransferCoordinatesBetweenPersonalAndOrganization() {
        let capture = UUID(), profileID = UUID()
        let personal = GalleryItem(id: "personal", source: .device(.init(location: nil)),
            profile: .init(id: profileID, name: "Personal", scope: "local"), captureIDForUpload: capture)
        let business = GalleryItem(id: "business", source: .device(.init(location: nil)),
            profile: .init(id: profileID, name: "Business", organizationID: profileID, scope: "organization"),
            captureIDForUpload: capture)
        let record = GalleryMapRecord(id: personal.mapRecordKey, latitude: -17, longitude: -51)
        XCTAssertTrue(GalleryMapMarker.forDisplay([business], records: [record]).isEmpty)
        XCTAssertEqual(GalleryMapMarker.forDisplay([personal, business], records: [record]).map(\.item.id), [personal.id])
    }

    @MainActor func testSixLocatedCopiesRemainVisibleWhenPreferredCloudCopiesHaveNoLocation() async {
        let profile = CaptureProfileTag(id: UUID(), name: "Synthetic", scope: "local")
        var sources: [GalleryItem] = []
        for index in 0..<6 {
            let capture = UUID()
            let local = GalleryItem(id: "local-\(index)",
                source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))),
                profile: profile, captureIDForUpload: capture)
            let cloud = GalleryItem(id: "cloud-\(index)", source: .cloud(.init(account: "one", read: { nil })),
                profile: profile, captureIDForUpload: capture)
            sources.append(contentsOf: [local, cloud])
        }
        for ordered in [sources, Array(sources.reversed())] {
            let store = GalleryMapStore(cacheFile: nil)
            await store.prepare(items: ordered, priorityKeys: Set(ordered.map(\.mapRecordKey)), lookup: PhotoProfileLookup())
            let displayed = GalleryMapMarker.forDisplay(ordered, records: store.records)
            XCTAssertEqual(displayed.count, 6)
            XCTAssertTrue(displayed.allSatisfy { $0.item.id.hasPrefix("local-") })
        }
    }

    @MainActor func testSixCapturesUseLocationFromTheirVerifiedPhotoCopyInEitherOrder() async {
        let profile = CaptureProfileTag(id: UUID(), name: "Synthetic", scope: "local")
        var items: [GalleryItem] = []
        for index in 0..<6 {
            let capture = UUID()
            let stored = GalleryItem(id: "processed-\(index)", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))), profile: profile, captureIDForUpload: capture)
            let raw = GalleryItem(id: "original-\(index)", source: .capture(.init(url: URL(fileURLWithPath: "/original-\(index).jpg"))), profile: profile, captureIDForUpload: capture)
            XCTAssertEqual(stored.mapRecordKey, raw.mapRecordKey)
            items.append(contentsOf: [stored, raw])
        }
        for order in [items, Array(items.reversed())] {
            let store = GalleryMapStore(cacheFile: nil)
            await store.prepare(items: order, priorityKeys: Set(items.map(\.mapRecordKey)), lookup: PhotoProfileLookup())
            XCTAssertEqual(store.records.count, 6)
        }
    }

    @MainActor func testUnscopedCopiesAreNotJoinedByCaptureIdentifierAlone() async {
        let id = UUID()
        let gps = GalleryItem(id: "gps", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))), captureIDForUpload: id)
        let unknown = GalleryItem(id: "unknown", source: .capture(.init(url: URL(fileURLWithPath: "/unknown.jpg"))), captureIDForUpload: id)
        XCTAssertNotEqual(gps.mapRecordKey, unknown.mapRecordKey)
        let store = GalleryMapStore(cacheFile: nil)
        await store.prepare(items: [gps, unknown], lookup: PhotoProfileLookup())
        XCTAssertEqual(store.records.map(\.id), [gps.mapRecordKey])
        XCTAssertFalse(store.records.contains { $0.id == unknown.mapRecordKey })
    }
}


extension GalleryMapStoreMacTests {
    @MainActor func testSameCaptureIDNeverMovesLocationBetweenPersonalAndOrganization() async {
        let capture = UUID(), profileID = UUID()
        let personal = CaptureProfileTag(id: profileID, name: "Personal", scope: "local")
        let company = CaptureProfileTag(id: profileID, name: "Business", organizationID: profileID, scope: "organization")
        let withoutGPS = GalleryItem(id: "personal", source: .capture(.init(url: URL(fileURLWithPath: "/personal.jpg"))),
                                     profile: personal, captureIDForUpload: capture)
        let withGPS = GalleryItem(id: "company", source: .device(.init(location: CLLocation(latitude: -17, longitude: -51))),
                                  profile: company, captureIDForUpload: capture)
        let store = GalleryMapStore(cacheFile: nil)
        await store.prepare(items: [withoutGPS, withGPS], lookup: PhotoProfileLookup())
        XCTAssertEqual(store.records.map(\.id), [withGPS.mapRecordKey])
        XCTAssertNotEqual(withoutGPS.mapRecordKey, withGPS.mapRecordKey)
    }
}
