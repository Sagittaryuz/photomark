import XCTest
import MapKit
@testable import Momentra

final class GalleryMapTests: XCTestCase {
    @MainActor func testLocatedVariantRemainsVisibleWhenPreferredCopyHasNoLocation() throws {
        let capture = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        let profile = CaptureProfileTag(id: UUID(), name: "Synthetic", scope: "local")
        let original = GalleryItem(source: .capture(OriginalFile(
            url: URL(fileURLWithPath: "/Originals/\(capture.uuidString).jpg"),
            isVideo: false, isProcessed: false, date: date)), date: date, profile: profile)
        let destination = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive,
                                                                      accountHash: String(repeating: "a", count: 64)))
        let account = CloudArchiveAccounts.Account(id: destination, label: "Synthetic", enabled: true)
        let name = CloudArchiveFilename.make(captureID: capture, capturedAt: date, profile: nil, originalExtension: nil)
        let entry = CloudGalleryCatalog.Entry(id: "synthetic", name: name, date: date, revision: nil)
        let cloud = try XCTUnwrap(GalleryCloudItem.cachedPage([entry], for: account).items.first)
        let processed = GalleryItem(source: .cloud(cloud), date: date, profile: profile)
        XCTAssertEqual(original.mapDisplayKey, processed.mapDisplayKey)
        XCTAssertNotEqual(original.mapRecordKey, processed.mapRecordKey)
        let location = GalleryMapRecord(id: original.mapRecordKey, latitude: -17, longitude: -51)
        for photos in [[original, processed], [processed, original]] {
            let markers = GalleryMapMarker.forDisplay(photos, records: [location])
            XCTAssertEqual(markers.map(\.item.storageID), [original.storageID])
        }
        XCTAssertTrue(GalleryMapMarker.forDisplay([processed], records: [location]).isEmpty)
        XCTAssertTrue(GalleryMapMarker.forDisplay([original, processed], records: []).isEmpty)
    }

    func testAreaPhotosAreFilteredAndSortedFromOldestToNewest() {
        let center = CLLocationCoordinate2D(latitude: -17.88, longitude: -51.71)
        func marker(_ day: TimeInterval, latitude: Double) -> GalleryMapMarker {
            let id = UUID()
            let date = Date(timeIntervalSince1970: day)
            let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/\(id.uuidString).jpg"),
                                    isVideo: false, isProcessed: true, date: date)
            return GalleryMapMarker(id: id.uuidString, coordinate: .init(latitude: latitude, longitude: center.longitude),
                                    item: GalleryItem(source: .capture(file), date: date, profile: nil))
        }
        let newest = marker(300, latitude: center.latitude)
        let oldest = marker(100, latitude: center.latitude)
        let outside = marker(200, latitude: center.latitude + 1)
        let result = GalleryCaptureMap.photos(in: [newest, outside, oldest], center: center, radius: 100)
        XCTAssertEqual(result.map(\.id), [oldest.item.id, newest.item.id])
        XCTAssertTrue(GalleryCaptureMap.photos(in: [oldest], center: center, radius: 0).isEmpty)
    }

    func testAreaKeepsStampedCopyWhenOriginalAndProcessedShareCapture() {
        let center = CLLocationCoordinate2D(latitude: -17.88, longitude: -51.71)
        let id = UUID(), date = Date(timeIntervalSince1970: 100)
        let profile = CaptureProfileTag(id: UUID(), name: "Padrão", scope: "local")
        func marker(processed: Bool) -> GalleryMapMarker {
            let folder = processed ? "/Processed/" : "/Originals/"
            let file = OriginalFile(url: URL(fileURLWithPath: folder + id.uuidString + ".jpg"),
                                    isVideo: false, isProcessed: processed, date: date)
            return GalleryMapMarker(id: id.uuidString, coordinate: center,
                                    item: GalleryItem(source: .capture(file), date: date, profile: profile))
        }
        let original = marker(processed: false), stamped = marker(processed: true)
        let photos = GalleryCaptureMap.photos(in: [original, stamped], center: center, radius: 100)
        XCTAssertEqual(photos.map(\.id), [stamped.item.id])
    }
    func testMarkerHitAreasDetectOverlappingThumbnails() {
        let origin = CGPoint(x: 100, y: 100)
        XCTAssertTrue(GalleryMapHitTesting.overlaps(origin, CGPoint(x: 171, y: 187)))
        XCTAssertTrue(GalleryMapHitTesting.overlaps(origin, origin))
        XCTAssertFalse(GalleryMapHitTesting.overlaps(origin, CGPoint(x: 172, y: 100)))
        XCTAssertFalse(GalleryMapHitTesting.overlaps(origin, CGPoint(x: 100, y: 188)))
    }
    func testFramingCoversPhotosAndUsesAUsefulZoomForOneLocation() throws {
        let points = [CLLocationCoordinate2D(latitude: -17.9, longitude: -51.8),
                      CLLocationCoordinate2D(latitude: -17.7, longitude: -51.4)]
        let region = try XCTUnwrap(GalleryMapFraming.region(for: points))
        XCTAssertEqual(region.center.latitude, -17.8, accuracy: 0.00001)
        XCTAssertEqual(region.center.longitude, -51.6, accuracy: 0.00001)
        XCTAssertGreaterThan(region.span.latitudeDelta, 0.2)
        XCTAssertGreaterThan(region.span.longitudeDelta, 0.4)
        let single = try XCTUnwrap(GalleryMapFraming.region(for: [points[0]]))
        XCTAssertGreaterThan(single.span.latitudeDelta, 0)
        XCTAssertLessThan(single.span.latitudeDelta, 0.02)
        XCTAssertNil(GalleryMapFraming.region(for: []))
    }

    func testFramingUsesShortRouteAcrossDateLineAndRejectsInvalidCoordinates() throws {
        let region = try XCTUnwrap(GalleryMapFraming.region(for: [
            .init(latitude: 0, longitude: 179), .init(latitude: 0, longitude: -179),
            .init(latitude: .nan, longitude: 0)]))
        XCTAssertEqual(abs(region.center.longitude), 180, accuracy: 0.00001)
        XCTAssertLessThan(region.span.longitudeDelta, 5)
    }

    func testFramingDoesNotExcludePhotosNearBothPoles() throws {
        let region = try XCTUnwrap(GalleryMapFraming.region(for: [
            .init(latitude: 88, longitude: 0), .init(latitude: -88, longitude: 0)]))
        XCTAssertGreaterThanOrEqual(region.span.latitudeDelta, 176)
    }
    func testPhotosAtIdenticalCoordinatesRemainDistinctAndInOrder() {
        let first = UUID(), second = UUID(), missing = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func photo(_ id: UUID) -> GalleryItem {
            let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/\(id.uuidString).jpg"),
                                    isVideo: false, isProcessed: true, date: date)
            return GalleryItem(source: .capture(file), date: date, profile: nil)
        }
        let photos = [photo(first), photo(second), photo(missing)]
        let records = [GalleryMapRecord(id: photos[0].mapRecordKey, latitude: -17.88, longitude: -51.71),
                       GalleryMapRecord(id: photos[1].mapRecordKey, latitude: -17.88, longitude: -51.71)]
        let markers = GalleryMapMarker.project(photos, records: records)
        XCTAssertEqual(markers.map(\.id), [photos[0].mapRecordKey, photos[1].mapRecordKey])
        XCTAssertEqual(markers.map(\.item.id), [photos[0].id, photos[1].id])
        XCTAssertEqual(markers[0].coordinate.latitude, markers[1].coordinate.latitude)
        XCTAssertEqual(markers[0].coordinate.longitude, markers[1].coordinate.longitude)
    }

    func testFramingUsesOnlyPhotosInTheCurrentFilteredProjection() throws {
        let kept = UUID(), excluded = UUID()
        func photo(_ id: UUID) -> GalleryItem {
            let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/\(id.uuidString).jpg"),
                                    isVideo: false, isProcessed: true, date: .now)
            return GalleryItem(source: .capture(file), date: .now, profile: nil)
        }
        let keptPhoto = photo(kept), excludedPhoto = photo(excluded)
        let records = [GalleryMapRecord(id: keptPhoto.mapRecordKey, latitude: -17.88, longitude: -51.71),
                       GalleryMapRecord(id: excludedPhoto.mapRecordKey, latitude: 40.71, longitude: -74.00)]
        let markers = GalleryMapMarker.project([keptPhoto], records: records)
        let region = try XCTUnwrap(GalleryMapFraming.region(for: markers.map(\.coordinate)))
        XCTAssertEqual(markers.map(\.id), [keptPhoto.mapRecordKey])
        XCTAssertEqual(region.center.latitude, -17.88, accuracy: 0.00001)
        XCTAssertEqual(region.center.longitude, -51.71, accuracy: 0.00001)
        XCTAssertLessThan(region.span.latitudeDelta, 0.02)
    }

    func testIndexPrecomputesZoomLevelsAndKeepsEveryPhoto() throws {
        let records = [GalleryMapRecord(id: "a", latitude: -17.88, longitude: -51.71),
                       GalleryMapRecord(id: "b", latitude: -17.879, longitude: -51.709)]
        let index = GalleryMapIndex.build(records)
        XCTAssertEqual(index.levels.count, 21)
        XCTAssertEqual(index.levels[0].first?.itemIDs.count, 2)
        XCTAssertEqual(index.levels[20].count, 2)
        XCTAssertEqual(GalleryMapIndex.zoom(for: 360), 0)
        let restored = try JSONDecoder().decode(GalleryMapIndex.self, from: JSONEncoder().encode(index))
        XCTAssertEqual(restored.records, index.records)
        XCTAssertEqual(restored.levels[0].first?.itemIDs.count, 2)
    }
    func testNearbyPhotosSeparateWhenZoomingIn() {
        let farA = GalleryMapBinning.key(latitude: -17.88, longitude: -51.71, span: 40)
        let farB = GalleryMapBinning.key(latitude: -17.87, longitude: -51.70, span: 40)
        let nearA = GalleryMapBinning.key(latitude: -17.88, longitude: -51.71, span: 0.01)
        let nearB = GalleryMapBinning.key(latitude: -17.87, longitude: -51.70, span: 0.01)
        XCTAssertEqual(farA, farB)
        XCTAssertNotEqual(nearA, nearB)
    }
}
