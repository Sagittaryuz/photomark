import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Momentra

final class SharedPhotoImportTests: XCTestCase {
    func testMissingCaptureDateIsNotReplacedByCurrentTime() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try createImage(in: root)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        XCTAssertNil(SharedPhotoReviewView.captureDate(source))
    }

    func testFinishesLocalStampedCopyAndKeepsSharedSource() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try createImage(in: base), inbox = base.appendingPathComponent("inbox"), app = base.appendingPathComponent("app")
        var profile = StampProfile(name: "Pessoal")
        profile.layout.showsMap = false
        profile.layout.showsAddress = false
        profile.layout.showsLogo = false
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let request = try SharedPhotoIntake.enqueue(source: source, profileID: profile.id, ownerUserID: nil, root: inbox)
        XCTAssertEqual(try SharedPhotoIntake.pending(root: inbox).map(\.id), [request.id])
        let staged = try SharedPhotoImport.stage(id: request.id, intakeRoot: inbox, appRoot: app, profile: profile, date: date, plan: nil, target: nil)
        let finished = try await SharedPhotoImport.finish(staged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.path))
        XCTAssertTrue(try SharedPhotoIntake.pending(root: inbox).isEmpty)
        XCTAssertEqual(PhotoProfileIndex.load(root: app).captures[request.id]?.id, profile.id)
        let repeated = try await SharedPhotoImport.finish(staged)
        XCTAssertEqual(repeated.path, finished.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.original.path))
    }

    func testImportStagesSamePhotoAndQueueIdempotently() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try createImage(in: base), inbox = base.appendingPathComponent("inbox"), app = base.appendingPathComponent("app")
        let profile = StampProfile(name: "Pessoal"), date = Date(timeIntervalSince1970: 1_700_000_000)
        let request = try SharedPhotoIntake.enqueue(source: source, profileID: profile.id, ownerUserID: nil, root: inbox)
        let destination = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "a", count: 64)))
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [destination], keepOriginal: true))
        let first = try SharedPhotoImport.stage(id: request.id, intakeRoot: inbox, appRoot: app, profile: profile, date: date, plan: plan, target: nil)
        let again = try SharedPhotoImport.stage(id: request.id, intakeRoot: inbox, appRoot: app, profile: profile, date: date, plan: plan, target: nil)
        XCTAssertEqual(first.original, again.original)
        XCTAssertEqual(try CloudFileFingerprint.read(first.original).sha256, request.sha256)
        XCTAssertTrue(first.personalQueued)
        XCTAssertEqual(try CloudArchiveJournal(root: app).ids(), [request.id])
        XCTAssertEqual(PhotoProfileIndex.load(root: app).captures[request.id]?.id, profile.id)
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: first.original))
        XCTAssertThrowsError(try SharedPhotoImport.stage(id: request.id, intakeRoot: inbox, appRoot: app,
            profile: profile, date: date.addingTimeInterval(60), plan: plan, target: nil))
    }

    func testOrganizationRequestCannotBeRedirectedToAnotherUser() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = try createImage(in: base), inbox = base.appendingPathComponent("inbox"), app = base.appendingPathComponent("app")
        let organization = StampProfile(name: "Equipe")
        let request = try SharedPhotoIntake.enqueue(source: source, profileID: organization.id, ownerUserID: "member-A", root: inbox)
        let target = BusinessCaptureTarget(organizationID: organization.id, userID: "member-B", keepsOriginal: true)
        XCTAssertThrowsError(try SharedPhotoImport.stage(id: request.id, intakeRoot: inbox, appRoot: app,
            profile: organization, date: Date(), plan: nil, target: target))
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.path))
        XCTAssertNoThrow(try SharedPhotoIntake.read(request.id, root: inbox))
    }

    private func createImage(in root: URL) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage()), data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = root.appendingPathComponent("source.png")
        try (data as Data).write(to: source)
        return source
    }
}
