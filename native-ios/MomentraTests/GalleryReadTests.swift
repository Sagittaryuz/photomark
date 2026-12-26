import XCTest
import CryptoKit
@testable import Momentra

final class GalleryReadTests: XCTestCase {
    func testLocalToVerifiedFullBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = CloudArchiveJournal(root: root)
        let id = UUID()
        let account = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "a", count: 64)))
        let other = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "b", count: 64)))
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: false, destinations: [account]))
        try journal.enqueue(id: id, date: Date(), originalExtension: "jpg", plan: plan)
        var receipt = try journal.read(id)
        let url = journal.file(receipt, stamped: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data(repeating: 42, count: 400_000)
        try bytes.write(to: url)
        func open(_ destination: CloudDeliveryPlan.Destination) throws -> GalleryCaptureRead.Result {
            try GalleryCaptureRead.resolve(url: url, stamped: true, inTrash: false, destinations: [destination])
        }
        guard case .local(let data, let pending) = try open(account),
              case .local(_, let otherPending) = try open(other)
        else { return XCTFail("A captura deve permanecer legível no aparelho") }
        XCTAssertTrue(pending)
        XCTAssertFalse(otherPending)
        let cache = root.appendingPathComponent("QuickShareCache").appendingPathComponent(url.lastPathComponent)
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: cache)
        XCTAssertEqual(data, bytes)
        XCTAssertThrowsError(try open(account))
        receipt.original = CloudFileFingerprint(byteCount: 5, sha256: String(repeating: "0", count: 64))
        receipt.stamped = CloudFileFingerprint(byteCount: Int64(bytes.count),
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        receipt.plan.confirm(destination: account, originalID: "raw", stampedID: "processed")
        receipt.cleanupStarted = true
        receipt.finished = true
        try journal.write(receipt)
        XCTAssertThrowsError(try open(other))
        XCTAssertThrowsError(try GalleryCaptureRead.resolve(url: url, stamped: false, inTrash: false, destinations: [account]))
        XCTAssertThrowsError(try GalleryCaptureRead.resolve(url: url, stamped: true, inTrash: true, destinations: [account]))
        for _ in 0..<2 {
            guard case .transferred(let transfer) = try open(account) else { return XCTFail() }
            XCTAssertEqual(transfer.fileID, "processed")
            XCTAssertEqual(GalleryCaptureRead.latestProcessed(transfer, root: root), bytes)
            XCTAssertFalse(transfer.accepts(Data(repeating: 41, count: bytes.count)))
        }
    }

    func testTransientButNeverDenial() async throws {
        var count = 0
        let value = try await GalleryCaptureRead.retryTransient {
            count += 1
            if count == 1 { throw URLError(.networkConnectionLost) }
            return 7
        }
        XCTAssertEqual(value, 7)
        XCTAssertEqual(count, 2)
        do {
            try await GalleryCaptureRead.retryTransient {
                count += 1
                throw GoogleDriveArchive.ArchiveError.http(403)
            }
            XCTFail()
        } catch { XCTAssertEqual(count, 3) }
    }

    func testInformationAndDay() throws {
        let info = GalleryPhotoMetadata(properties: ["PixelWidth": 4000, "PixelHeight": 3000, "Orientation": 6,
            "{TIFF}": ["Make": "Test", "Model": "Optics"],
            "{Exif}": ["FocalLenIn35mmFilm": 24, "FocalLength": 5.4, "FNumber": 2,
                       "ISOSpeedRatings": [160], "ExposureBiasValue": 0, "ExposureTime": 0.004] as [String: Any]],
            bytes: 5_600_000, format: "JPEG")
        XCTAssertEqual(info.summary, "12 MP • 3000 × 4000 • 5,6 MB")
        XCTAssertEqual(info.camera, "Test Optics")
        XCTAssertEqual(info.lens, "24 mm (equiv. em 35 mm)")
        XCTAssertEqual(info.exposure, ["ISO 160", "5,4 mm", "0 EV", "ƒ/2", "1/250 s"])
        XCTAssertNil(info.coordinates)
        XCTAssertTrue(GalleryPhotoMetadata(properties: [:], bytes: 0, format: nil).exposure.isEmpty)
        let calendar = Calendar(identifier: .gregorian)
        let day = try XCTUnwrap(GalleryDateSelection.filter(from: [DateComponents(year: 2026, month: 12, day: 12)], calendar: calendar))
        XCTAssertTrue(day.includes(day.start.addingTimeInterval(86399), calendar: calendar))
        XCTAssertFalse(day.includes(day.start.addingTimeInterval(-1), calendar: calendar))
        XCTAssertFalse(day.includes(day.start.addingTimeInterval(86400), calendar: calendar))
        XCTAssertNil(GalleryDateSelection.filter(from: []))
        XCTAssertEqual(GalleryTimelineOrder.indices(for: [day.start, nil, day.start]), [1,0,2])
    }
}
