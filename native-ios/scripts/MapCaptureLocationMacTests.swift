import XCTest
import CoreLocation
import CoreGraphics
import ImageIO
@testable import Momentra

final class MapCaptureLocationMacTests: XCTestCase {
    @MainActor func testSixUnstampedCapturesFlowFromRecordedGPSIntoMap() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = CaptureProfileTag(id: UUID(), name: "Synthetic", scope: "local")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let point = CLLocation(coordinate: .init(latitude: -17, longitude: -51), altitude: 0,
                               horizontalAccuracy: 12, verticalAccuracy: -1, timestamp: date)
        let location = try XCTUnwrap(CapturePhotoLocation.selected(point, gpsEnabled: true, at: date))
        var items: [GalleryItem] = []
        for _ in 0..<6 {
            let capture = UUID()
            try PhotoProfileIndex.register(captureID: capture, profile: profile, captureDate: date, root: root, location: location)
            items.append(GalleryItem(id: capture.uuidString,
                source: .capture(.init(url: URL(fileURLWithPath: "/synthetic/\(capture).jpg"))),
                profile: profile, captureIDForUpload: capture))
        }
        let store = GalleryMapStore(cacheFile: nil)
        await store.prepare(items: items, priorityKeys: Set(items.map(\.mapRecordKey)), lookup: PhotoProfileIndex.load(root: root))
        XCTAssertEqual(store.records.count, 6)
        XCTAssertTrue(store.records.allSatisfy { $0.latitude == -17 && $0.longitude == -51 })
        let properties = PhotoMetadata.properties(original: [:], snapshot: nil, size: .init(width: 400, height: 300),
                                                  locationSource: .capture(location))
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary as String] as? [String: Any])
        XCTAssertEqual(gps[kCGImagePropertyGPSLatitude as String] as? Double, 17)
        XCTAssertEqual(gps[kCGImagePropertyGPSLongitudeRef as String] as? String, "W")
    }

    func testDisabledLocationNeverFallsBackToAStampSnapshot() {
        let point = CLLocation(latitude: -17, longitude: -51)
        let snapshot = StampSnapshot(gpsEnabled: true, location: point, forecast: nil, layout: .init())
        let result = PhotoMetadata.properties(original: [:], snapshot: snapshot, size: .init(width: 400, height: 300),
                                              locationSource: .capture(nil))
        XCTAssertNil(result[kCGImagePropertyGPSDictionary as String])
    }
}
