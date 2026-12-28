import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Momentra

final class LockedCaptureReviewMacTests: XCTestCase {
    func testOnlyAnExactVerifiedAccountAndFileReceiptEstablishesACopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = CloudArchiveJournal(root: root)
        let account = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive,
            accountHash: String(repeating: "a", count: 64)))
        let other = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive,
            accountHash: String(repeating: "b", count: 64)))
        let profile = CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func record(_ id: UUID, verified: Bool) throws {
            try PhotoProfileIndex.register(captureID: id, profile: profile, captureDate: date, root: root)
            let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [account], keepOriginal: false))
            try journal.enqueue(id: id, date: date, originalExtension: "jpg", plan: plan, profile: profile)
            var item = try journal.read(id)
            let fingerprint = CloudFileFingerprint(byteCount: 4, sha256: String(repeating: "a", count: 64))
            item.original = fingerprint; item.stamped = fingerprint
            if verified { item.plan.confirm(destination: account, originalID: nil, stampedID: "file-id") }
            try journal.write(item)
        }
        let first = UUID(), pending = UUID()
        try record(first, verified: true)
        try record(pending, verified: false)
        let firstKey = "\(account.provider.rawValue)/\(account.accountHash)/file-id"
        let otherKey = "\(other.provider.rawValue)/\(other.accountHash)/file-id"
        XCTAssertEqual(PhotoProfileIndex.load(root: root).verifiedArchiveCopies[firstKey], first)
        XCTAssertNil(PhotoProfileIndex.load(root: root).verifiedArchiveCopies[otherKey])
        try record(UUID(), verified: true)
        XCTAssertNil(PhotoProfileIndex.load(root: root).verifiedArchiveCopies[firstKey])
    }

    func testVerifiedUnstampedCaptureIndexesOnlyItsRecordedLocation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), profile = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: date, profileID: profile,
            profileName: "Padrão", cloudOwnerHash: nil, profileScope: "local",
            location: .init(latitude: -17, longitude: -51, accuracy: 12, timestamp: date))
        try LockedCaptureProfileIndex.register(metadata, root: root)
        try LockedCaptureProfileIndex.register(metadata, root: root)
        let saved = PhotoProfileIndex.load(root: root)
        XCTAssertEqual(saved.captures[id]?.scope, "local")
        XCTAssertEqual(saved.locations[id]?.latitude, -17)
        XCTAssertEqual(saved.locations[id]?.longitude, -51)
        XCTAssertTrue(try CloudArchiveJournal(root: root).ids().isEmpty)
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
    }

    func testLockedReviewNeverFallsBackToUnconfirmedEmbeddedLocation() {
        var reads = 0
        let missing: Int? = CaptureLocationPolicy.resolve(confirmed: nil, allowEmbedded: false) {
            reads += 1; return 99
        }
        XCTAssertNil(missing)
        XCTAssertEqual(reads, 0)
        let known = CaptureLocationPolicy.resolve(confirmed: 42, allowEmbedded: false) {
            reads += 1; return 99
        }
        XCTAssertEqual(known, 42)
        XCTAssertEqual(reads, 0)
        let ordinary = CaptureLocationPolicy.resolve(confirmed: nil, allowEmbedded: true) {
            reads += 1; return 99
        }
        XCTAssertEqual(ordinary, 99)
        XCTAssertEqual(reads, 1)
    }

    private func jpeg(_ value: UInt8) throws -> Data {
        let width = 12, height = 16
        let pixels = Data(repeating: value, count: width * height * 4)
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let buffer = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(buffer as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return buffer as Data
    }

    private func makeCapture(root: URL) throws -> (UUID, Date, Data, Data) {
        let id = UUID(), date = Date(timeIntervalSince1970: 1234)
        let original = try jpeg(30), processed = try jpeg(80)
        for directory in ["Originals", "Processed"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        let source = LockedCaptureReviewStore.originalURL(id, root: root)
        let output = LockedCaptureReviewStore.processedURL(id, root: root)
        try original.write(to: source)
        try processed.write(to: output)
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: date, profileID: nil, profileName: nil,
            cloudOwnerHash: nil, profileReviewRequired: true, captureAspect: "4:3")
        try LockedCaptureReviewStore.record(metadata, original: CloudFileFingerprint.read(source),
                                            processed: CloudFileFingerprint.read(output), root: root)
        return (id, date, original, processed)
    }

    func testDefaultProfileNeverReceivesAStampOrAnUpload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, date, original, processed) = try makeCapture(root: root)
        let profile = StampProfile(name: "Padrão")
        let invalid = LockedCaptureReviewStore.Decision(profile: profile, scope: "local", stamp: true, target: nil)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: invalid, personalID: profile.id, root: root))
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "local", stamp: false, target: nil)
        _ = try LockedCaptureReviewStore.begin(id, decision: choice, personalID: profile.id, root: root)
        _ = try LockedCaptureReviewStore.stage(id, bytes: processed, root: root)
        try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root)
        let tag = CaptureProfileTag(id: profile.id, name: profile.name, scope: "local")
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: date, root: root, location: nil)
        _ = try LockedCaptureReviewStore.applyStaged(id, root: root)
        try LockedCaptureReviewStore.complete(id, root: root)
        try LockedCaptureReviewStore.complete(id, root: root)
        XCTAssertTrue(try LockedCaptureReviewStore.pending(root: root).isEmpty)
        XCTAssertTrue(try CloudArchiveJournal(root: root).ids().isEmpty)
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
    }

    func testOrganizationReviewIsIdempotentAndDoesNotMergeScopes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, date, original, processed) = try makeCapture(root: root)
        let profile = StampProfile(name: "Equipe sintética")
        let target = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-a", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "a", count: 64))
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "organization", stamp: true, target: target)
        let first = try LockedCaptureReviewStore.begin(id, decision: choice, personalID: profile.id, root: root)
        XCTAssertEqual(try LockedCaptureReviewStore.begin(id, decision: choice, personalID: profile.id, root: root), first)
        let foreign = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-b", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "b", count: 64))
        let different = LockedCaptureReviewStore.Decision(profile: profile, scope: "organization", stamp: true, target: foreign)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: different, personalID: profile.id, root: root))
        let output = try jpeg(160)
        _ = try LockedCaptureReviewStore.stage(id, bytes: output, root: root)
        try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root)
        let tag = CaptureProfileTag(id: profile.id, name: profile.name, organizationID: profile.id, scope: "organization")
        let journal = BusinessArchiveJournal(root: root)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: LockedCaptureReviewStore.originalURL(id, root: root), target: target, profile: tag)
        try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root)
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: date, root: root, location: nil)
        let staged = try LockedCaptureReviewStore.applyStaged(id, root: root)
        _ = try LockedCaptureReviewStore.applyStaged(id, root: root)
        XCTAssertTrue(LockedCaptureReviewStore.sourceProcessedIsPreserved(staged, root: root))
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: date, root: root, location: nil)
        try journal.markReady(id: id, stampedSource: LockedCaptureReviewStore.processedURL(id, root: root))
        try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root)
        let queued = journal.stampedURL(try journal.read(id))
        let queuedBytes = try Data(contentsOf: queued)
        try Data("corrupt".utf8).write(to: queued)
        XCTAssertThrowsError(try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root))
        XCTAssertThrowsError(try LockedCaptureReviewStore.complete(id, root: root))
        XCTAssertEqual(try LockedCaptureReviewStore.pending(root: root).map(\.id), [id])
        try queuedBytes.write(to: queued)
        try LockedCaptureReviewStore.complete(id, root: root)
        XCTAssertEqual(try journal.ids(), [id])
        XCTAssertEqual(PhotoProfileIndex.load(root: root).captures[id]?.scope, "organization")
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertNotEqual(output, processed)
    }

    func testDamagedRecordIsNotTreatedAsAnEmptyQueue() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, _, original, _) = try makeCapture(root: root)
        let marker = root.appendingPathComponent("LockedCaptureReviews").appendingPathComponent(id.uuidString + ".json")
        try Data("corrupt".utf8).write(to: marker)
        XCTAssertThrowsError(try LockedCaptureReviewStore.pending(root: root))
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
    }

    func testDamagedProfileIndexBlocksReviewBeforeAnyFileChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, _, original, processed) = try makeCapture(root: root)
        let directory = root.appendingPathComponent("CaptureProfiles", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("corrupt".utf8).write(to: directory.appendingPathComponent(id.uuidString + ".json"))
        let profile = StampProfile(name: "Perfil sintético")
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "local", stamp: false, target: nil)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: choice, personalID: profile.id, root: root))
        XCTAssertNil(try LockedCaptureReviewStore.read(id, root: root).decision)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)

        // A record may also appear after the choice was frozen but before
        // rendering. Retrying or changing that choice must still fail closed.
        let (secondID, _, secondOriginal, secondProcessed) = try makeCapture(root: root)
        _ = try LockedCaptureReviewStore.begin(secondID, decision: choice, personalID: profile.id, root: root)
        try Data("corrupt".utf8).write(to: directory.appendingPathComponent(secondID.uuidString + ".json"))
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(secondID, decision: choice, personalID: profile.id, root: root))
        XCTAssertThrowsError(try LockedCaptureReviewStore.clearUnstartedDecision(secondID, root: root))
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(secondID, root: root)), secondOriginal)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(secondID, root: root)), secondProcessed)
    }

    func testChoiceCanChangeOnlyBeforeAnyResultOrDelivery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, _, original, processed) = try makeCapture(root: root)
        let first = StampProfile(name: "Primeiro perfil")
        let second = StampProfile(name: "Segundo perfil")
        let personalID = UUID()
        let firstChoice = LockedCaptureReviewStore.Decision(profile: first, scope: "local", stamp: true, target: nil)
        let secondChoice = LockedCaptureReviewStore.Decision(profile: second, scope: "local", stamp: false, target: nil)
        _ = try LockedCaptureReviewStore.begin(id, decision: firstChoice, personalID: personalID, root: root)
        XCTAssertNil(try LockedCaptureReviewStore.clearUnstartedDecision(id, root: root).decision)
        XCTAssertNil(try LockedCaptureReviewStore.clearUnstartedDecision(id, root: root).decision)
        _ = try LockedCaptureReviewStore.begin(id, decision: secondChoice, personalID: personalID, root: root)
        _ = try LockedCaptureReviewStore.stage(id, bytes: processed, root: root)
        XCTAssertThrowsError(try LockedCaptureReviewStore.clearUnstartedDecision(id, root: root))
        XCTAssertEqual(try LockedCaptureReviewStore.read(id, root: root).decision, secondChoice)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
    }

    func testConflictingDeliveryBlocksBeforeChangingTheVisiblePhoto() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, date, original, processed) = try makeCapture(root: root)
        let profile = StampProfile(name: "Equipe sintética")
        let target = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-a", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "a", count: 64))
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "organization", stamp: true, target: target)
        _ = try LockedCaptureReviewStore.begin(id, decision: choice, personalID: UUID(), root: root)
        _ = try LockedCaptureReviewStore.stage(id, bytes: try jpeg(160), root: root)
        let foreign = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-b", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "b", count: 64))
        let tag = CaptureProfileTag(id: profile.id, name: profile.name, organizationID: profile.id, scope: "organization")
        let journal = BusinessArchiveJournal(root: root)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: LockedCaptureReviewStore.originalURL(id, root: root), target: foreign, profile: tag)
        XCTAssertThrowsError(try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root))
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
        XCTAssertEqual(try journal.ids(), [id])
    }
}
