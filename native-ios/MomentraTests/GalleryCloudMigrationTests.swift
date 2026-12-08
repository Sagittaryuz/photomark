import XCTest
@testable import Momentra

final class GalleryCloudMigrationTests: XCTestCase {
    @MainActor
    func testDestinationNamePreservesCaptureProfileTimeAndVariant() throws {
        let capture = UUID()
        let date = Date(timeIntervalSince1970: 1_796_674_342)
        let profile = CaptureProfileTag(id: UUID(), name: "Campo")
        let base = CloudArchiveFilename.make(captureID: capture, capturedAt: date,
                                             profile: profile, originalExtension: "heic")
        let driveName = try XCTUnwrap(
            CloudArchiveFilename.renamed(base, provider: .googleDrive, timeZone: .current))
        let oneDriveName = GalleryCloudMigration.targetName(driveName, provider: .oneDrive,
                                                            knownCaptureDate: .distantFuture)
        XCTAssertTrue(oneDriveName.contains(" - OneDrive - "))
        XCTAssertTrue(oneDriveName.hasSuffix(base))
        let result = try XCTUnwrap(CloudArchiveFilename(oneDriveName))
        XCTAssertEqual(result.captureID, capture)
        XCTAssertEqual(result.capturedAt, date)
        XCTAssertEqual(result.profile, profile)
        XCTAssertTrue(result.isOriginal)
    }

    @MainActor
    func testLegacyCaptureWithoutKnownDateIsNotAssignedAnInventedDate() throws {
        let capture = UUID()
        let source = "\(capture.uuidString)-stamped.jpg"
        let name = GalleryCloudMigration.targetName(source, provider: .googleDrive, knownCaptureDate: nil)
        XCTAssertEqual(name, source)
        XCTAssertNil(CloudArchiveFilename(name)?.capturedAt)
    }

    @MainActor
    func testKnownProviderCaptureDateCanRestoreLegacyFilenameDate() throws {
        let capture = UUID()
        let source = "\(capture.uuidString)-stamped.jpg"
        let date = Date(timeIntervalSince1970: 1_796_674_342)
        let name = GalleryCloudMigration.targetName(source, provider: .googleDrive, knownCaptureDate: date)
        let result = try XCTUnwrap(CloudArchiveFilename(name))
        XCTAssertEqual(result.captureID, capture)
        XCTAssertEqual(result.capturedAt, date)
        XCTAssertFalse(result.isOriginal)
    }

    func testContentComparisonNeedsNoFilenameAndRequiresSizeAndSHA256ForMatch() {
        let digest = String(repeating: "ab", count: 32)
        let expected = CloudFileFingerprint(byteCount: 1024, sha256: digest)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: 1024, sha256: digest.uppercased(), expected: expected), .same)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: 1025, sha256: digest, expected: expected), .different)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: 1024, sha256: String(repeating: "0", count: 64), expected: expected), .different)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: 1024, sha256: nil, expected: expected), .needsDownload)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: 1024, sha256: "unrecognized", expected: expected), .needsDownload)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: nil, sha256: digest, expected: expected), .needsDownload)
        XCTAssertEqual(GalleryCloudMigration.classify(byteCount: nil, sha256: nil, expected: expected), .needsDownload)
    }

    func testOrganizationAssociationBlocksPersonalBatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let captureID = UUID(), profile = CaptureProfileTag(id: UUID(), name: "Pessoal")
        XCTAssertFalse(PhotoProfileIndex.permitsPersonalBatch(captureID: captureID, profileID: profile.id, requireRecord: true, root: root))
        try PhotoProfileIndex.register(captureID: captureID, profile: profile, root: root)
        XCTAssertTrue(PhotoProfileIndex.permitsPersonalBatch(captureID: captureID, profileID: profile.id, root: root))
        XCTAssertFalse(PhotoProfileIndex.permitsPersonalBatch(captureID: captureID, profileID: UUID(), root: root))
        let org = UUID()
        try PhotoProfileIndex.associateLegacyCapture(captureID, captureDate: Date(), organizationID: org, name: "Equipe", before: .distantFuture, root: root)
        XCTAssertFalse(PhotoProfileIndex.permitsPersonalBatch(captureID: captureID, profileID: profile.id, root: root))
        XCTAssertFalse(PhotoProfileIndex.permitsPersonalBatch(captureID: captureID, profileID: org, root: root))
    }
}
