import XCTest
@testable import Momentra

@MainActor final class BusinessCloudOnlyCleanerTests: XCTestCase {
    private struct Fixture {
        let root: URL
        let journal: BusinessArchiveJournal
        let item: BusinessArchiveJournal.Capture
        let reference: BusinessCloudOnlyReference
        let original: URL
        let stamped: URL
    }

    private func fixture(personalQueue: Bool = false, photoLibraryCopy: Bool = false) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let originals = root.appendingPathComponent("Originals"), processed = root.appendingPathComponent("Processed")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
        let org = UUID(), id = UUID(), date = Date(timeIntervalSince1970: 100)
        let original = originals.appendingPathComponent(id.uuidString + ".jpg")
        let stamped = processed.appendingPathComponent(id.uuidString + ".jpg")
        try Data([1, 2, 3]).write(to: original)
        try Data([4, 5, 6]).write(to: stamped)
        let tag = CaptureProfileTag(id: org, name: "Equipe", organizationID: org, scope: "organization")
        try PhotoProfileIndex.register(captureID: id, profile: tag, captureDate: date, root: root)
        let target = BusinessCaptureTarget(organizationID: org, userID: "owner", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "a", count: 64),
            keepDeviceCopy: false, expectsPersonalQueue: personalQueue, expectsPhotoLibraryCopy: photoLibraryCopy)
        let journal = BusinessArchiveJournal(root: root)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: original, target: target, profile: tag)
        try journal.markReady(id: id, stampedSource: stamped)
        try journal.markVerified(id, variant: "original")
        try journal.markVerified(id, variant: "stamped")
        if personalQueue {
            let destination = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .oneDrive, accountHash: String(repeating: "b", count: 64)))
            let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [destination],
                organizationDedup: .init(organizationID: org, userID: "owner")))
            let personal = CloudArchiveJournal(root: root)
            try personal.enqueue(id: id, date: date, originalExtension: "jpg", plan: plan, profile: tag)
            try personal.markReady(id: id)
        }
        let item = try journal.read(id)
        let reference = BusinessCloudOnlyReference(id: id, organizationID: org, userID: "owner", provider: .googleDrive,
            storageIdentity: String(repeating: "a", count: 64), createdAt: date, profile: tag,
            original: try XCTUnwrap(item.original), stamped: try XCTUnwrap(item.stamped))
        return Fixture(root: root, journal: journal, item: item, reference: reference, original: original, stamped: stamped)
    }

    func testDeferredCaptureCannotBeCleanedBeforeFinalDelivery() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try DeferredPhotoJournal(root: f.root).prepare(id: f.item.id, recipe: Data("owner".utf8), capturedAt: f.item.createdAt)
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.validatedDependencies(f.item, root: f.root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.stamped.path))
    }

    func testAfterVerifiedReadbackReleaseCreatesScopedReferenceAndPreservesOtherFiles() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let unrelated = f.root.appendingPathComponent("untouched.jpg")
        try Data([9]).write(to: unrelated)
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs, root: f.root, authorize: {})
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.stamped.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertEqual(try f.journal.read(f.item.id).deviceCleanupCompleted, true)
        XCTAssertEqual(try BusinessCloudOnlyIndex(root: f.root).read(f.item.id, expectedUserID: "owner",
            organizationID: f.item.organizationID), f.reference)
        let scope = GalleryCaptureRead.BusinessScope(userID: "owner", organizationID: f.item.organizationID)
        guard case .business(let reopened, let stamped) = try GalleryCaptureRead.resolve(url: f.stamped, stamped: true,
            inTrash: false, destinations: [], businessScope: scope) else { return XCTFail("Viewer did not resolve the cloud copy") }
        XCTAssertEqual(reopened, f.reference)
        XCTAssertTrue(stamped)
        let otherUser = GalleryCaptureRead.BusinessScope(userID: "other", organizationID: f.item.organizationID)
        XCTAssertThrowsError(try GalleryCaptureRead.resolve(url: f.stamped, stamped: true, inTrash: false,
                                                            destinations: [], businessScope: otherUser))
        XCTAssertThrowsError(try GalleryCaptureRead.resolve(url: f.stamped, stamped: true, inTrash: true,
                                                            destinations: [], businessScope: scope))
    }

    func testChangedFileOrAuthorizationFailureCannotRemoveAnySource() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs,
            root: f.root, authorize: { throw CocoaError(.userCancelled) }))
        try Data([7, 8, 9, 10]).write(to: f.stamped)
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs,
                                                                  root: f.root, authorize: {}))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.stamped.path))
        XCTAssertNil(try f.journal.read(f.item.id).deviceCleanupStarted)
    }

    func testSameSizeChangeWithRestoredModificationTimeCannotBeReleased() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        let attributes = try FileManager.default.attributesOfItem(atPath: f.stamped.path)
        let originalTime = try XCTUnwrap(attributes[.modificationDate] as? Date)
        try Data([7, 8, 9]).write(to: f.stamped)
        try FileManager.default.setAttributes([.modificationDate: originalTime], ofItemAtPath: f.stamped.path)
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs,
                                                                  root: f.root, authorize: {}))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.stamped.path))
        XCTAssertNil(try f.journal.read(f.item.id).deviceCleanupStarted)
    }

    func testPendingPersonalDeliveryStopsCleanup() throws {
        let f = try fixture(personalQueue: true)
        defer { try? FileManager.default.removeItem(at: f.root) }
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs,
                                                                  root: f.root, authorize: {}))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.stamped.path))
        XCTAssertNil(try f.journal.read(f.item.id).deviceCleanupStarted)
    }

    func testVerifiedPersonalDeliveryAllowsReleaseWithoutChangingItsReceipt() throws {
        let f = try fixture(personalQueue: true)
        defer { try? FileManager.default.removeItem(at: f.root) }
        let personal = CloudArchiveJournal(root: f.root)
        var receipt = try personal.read(f.item.id)
        let destination = try XCTUnwrap(receipt.plan.deliveries.first?.destination)
        receipt.plan.confirm(destination: destination, originalID: "raw", stampedID: "stamped")
        receipt.finished = true
        try personal.write(receipt)
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs, root: f.root, authorize: {})
        let after = try personal.read(f.item.id)
        XCTAssertTrue(after.finished)
        XCTAssertEqual(after.plan.deliveries.first?.originalID, "raw")
        XCTAssertEqual(after.plan.deliveries.first?.stampedID, "stamped")
    }

    func testRequestedPhotosLibraryCopyMustBeConfirmedBeforeCleanup() throws {
        let f = try fixture(photoLibraryCopy: true)
        defer { try? FileManager.default.removeItem(at: f.root) }
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs,
                                                                  root: f.root, authorize: {}))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.stamped.path))
        try PhotoProfileIndex.bindLocal(captureID: f.item.id, assetID: "synthetic-photos-asset", root: f.root)
        try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs, root: f.root, authorize: {})
        XCTAssertEqual(try f.journal.read(f.item.id).deviceCleanupCompleted, true)
    }

    func testBusyPersonalFileTransactionDefersCleanup() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let proofs = try BusinessCloudOnlyCleaner.inspect(f.item, root: f.root)
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        let root = f.root
        DispatchQueue.global().async {
            CloudArchiveJournal(root: root).serializeCleanup {
                entered.signal()
                release.wait()
            }
            finished.signal()
        }
        guard entered.wait(timeout: .now() + 3) == .success else { release.signal(); return XCTFail("Lock not acquired") }
        XCTAssertThrowsError(try BusinessCloudOnlyCleaner.finish(f.item, reference: f.reference, proofs: proofs,
                                                                  root: f.root, authorize: {}))
        release.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 3), .success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.original.path))
        XCTAssertNil(try f.journal.read(f.item.id).deviceCleanupStarted)
    }

    func testInterruptedCleanupCanResumeWithoutReupload() throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        _ = try f.journal.beginDeviceCleanup(f.item)
        try FileManager.default.removeItem(at: f.original)
        let resumed = try f.journal.read(f.item.id)
        let proofs = try BusinessCloudOnlyCleaner.inspect(resumed, root: f.root)
        try BusinessCloudOnlyCleaner.finish(resumed, reference: f.reference, proofs: proofs, root: f.root, authorize: {})
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.stamped.path))
        XCTAssertEqual(try f.journal.read(f.item.id).deviceCleanupCompleted, true)
    }
}
