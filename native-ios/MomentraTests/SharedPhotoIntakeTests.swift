import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Momentra

final class SharedPhotoIntakeTests: XCTestCase {
    func testStagesCopyWithoutChangingSourceAndValidatesIntegrity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("photo.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let bytes = output as Data
        try bytes.write(to: source)
        let intake = root.appendingPathComponent("intake"), profile = UUID()
        let request = try SharedPhotoIntake.enqueue(source: source, profileID: profile, ownerUserID: "owner", root: intake)
        let (reopened, staged) = try SharedPhotoIntake.read(request.id, root: intake)
        XCTAssertEqual(request, reopened)
        XCTAssertEqual(reopened.profileID, profile)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try Data(contentsOf: staged), bytes)
        let capturedAt = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(try SharedPhotoIntake.freezeCaptureDate(capturedAt, id: request.id, root: intake).captureDate, capturedAt)
        XCTAssertThrowsError(try SharedPhotoIntake.freezeCaptureDate(capturedAt.addingTimeInterval(1), id: request.id, root: intake))
        var tampered = bytes
        tampered[tampered.count - 1] ^= 1
        try tampered.write(to: staged)
        XCTAssertThrowsError(try SharedPhotoIntake.read(request.id, root: intake))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testRejectsEmptySourceAndInvalidOwnerWithoutPublishingRequest() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("photo.jpg")
        try Data().write(to: source)
        let intake = root.appendingPathComponent("intake")
        XCTAssertThrowsError(try SharedPhotoIntake.enqueue(source: source, profileID: UUID(), ownerUserID: nil, root: intake))
        try Data([1]).write(to: source)
        XCTAssertThrowsError(try SharedPhotoIntake.enqueue(source: source, profileID: UUID(), ownerUserID: "\n", root: intake))
        XCTAssertFalse(FileManager.default.fileExists(atPath: intake.path))
    }
}
