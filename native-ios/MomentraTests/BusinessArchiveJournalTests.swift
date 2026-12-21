import XCTest
@testable import Momentra

final class BusinessArchiveJournalTests: XCTestCase {
    func testCloudOnlyPolicyIsFrozenAndLegacyRecordsKeepDeviceCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.jpg")
        try Data([1, 2, 3]).write(to: source)
        let org = UUID(), date = Date(timeIntervalSince1970: 1_795_470_002), journal = BusinessArchiveJournal(root: root)
        let profile = CaptureProfileTag(id: org, name: "Equipe")
        let legacyID = UUID()
        try journal.enqueue(id: legacyID, date: date, originalExtension: "jpg", source: source,
            target: .init(organizationID: org, userID: "owner", keepsOriginal: true), profile: profile)
        XCTAssertNil(try journal.read(legacyID).keepDeviceCopy)

        let id = UUID(), identity = String(repeating: "a", count: 64)
        let target = BusinessCaptureTarget(organizationID: org, userID: "owner", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: identity, keepDeviceCopy: false, expectsPersonalQueue: false, expectsPhotoLibraryCopy: false)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: source, target: target, profile: profile)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: source, target: target, profile: profile)
        let reopened = try BusinessArchiveJournal(root: root).read(id)
        XCTAssertEqual(reopened.keepDeviceCopy, false)
        XCTAssertEqual(reopened.expectsPersonalQueue, false)
        XCTAssertEqual(reopened.expectsPhotoLibraryCopy, false)
        var different = target
        different.expectsPersonalQueue = true
        XCTAssertThrowsError(try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: source,
                                                  target: different, profile: profile))

        var missingProof = target
        missingProof.expectsPersonalQueue = nil
        XCTAssertThrowsError(try journal.enqueue(id: UUID(), date: date, originalExtension: "jpg", source: source,
                                                  target: missingProof, profile: profile))
        missingProof = target
        missingProof.storageIdentity = nil
        XCTAssertThrowsError(try journal.enqueue(id: UUID(), date: date, originalExtension: "jpg", source: source,
                                                  target: missingProof, profile: profile))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testDeviceCleanupCannotStartBeforeBothReceiptsAndCanResumeAfterInterruption() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.jpg"), stamped = root.appendingPathComponent("stamped.jpg")
        try Data([1, 2, 3]).write(to: source)
        try Data([4, 5, 6]).write(to: stamped)
        let org = UUID(), id = UUID(), journal = BusinessArchiveJournal(root: root)
        let target = BusinessCaptureTarget(organizationID: org, userID: "owner", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "a", count: 64),
            keepDeviceCopy: false, expectsPersonalQueue: false, expectsPhotoLibraryCopy: false)
        try journal.enqueue(id: id, date: Date(timeIntervalSince1970: 100), originalExtension: "jpg", source: source,
                            target: target, profile: .init(id: org, name: "Equipe"))
        try journal.markReady(id: id, stampedSource: stamped)
        XCTAssertThrowsError(try journal.beginDeviceCleanup(journal.read(id)))
        try journal.markVerified(id, variant: "original")
        XCTAssertThrowsError(try journal.beginDeviceCleanup(journal.read(id)))
        try journal.markVerified(id, variant: "stamped")
        let prepared = try journal.read(id)
        let started = try journal.beginDeviceCleanup(prepared)
        XCTAssertEqual(started.deviceCleanupStarted, true)
        XCTAssertEqual(try journal.beginDeviceCleanup(prepared).deviceCleanupStarted, true)
        try journal.completeDeviceCleanup(prepared)
        XCTAssertEqual(try BusinessArchiveJournal(root: root).read(id).deviceCleanupCompleted, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stamped.path))
    }

    func testGoogleDestinationIsDurableAndLegacyQueuesRemainOneDrive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.jpg"), stamped = root.appendingPathComponent("stamped.jpg")
        try Data([1, 2, 3]).write(to: source)
        try Data([4, 5, 6]).write(to: stamped)
        let id = UUID(), organization = UUID()
        let journal = BusinessArchiveJournal(root: root)
        let identity = String(repeating: "a", count: 64)
        let target = BusinessCaptureTarget(organizationID: organization, userID: "member", keepsOriginal: false, provider: .googleDrive, storageIdentity: identity)
        try journal.enqueue(id: id, date: Date(), originalExtension: "jpg", source: source, target: target,
                            profile: .init(id: organization, name: "Equipe"))
        try journal.markReady(id: id, stampedSource: stamped)
        try journal.markVerified(id, variant: "stamped")
        let saved = try BusinessArchiveJournal(root: root).read(id)
        XCTAssertEqual(saved.effectiveProvider, .googleDrive)
        XCTAssertTrue(saved.stampedName.contains("Google Drive"))
        let fingerprint = try CloudFileFingerprint.read(stamped)
        XCTAssertTrue(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member", stamped: fingerprint,
                                              original: nil, keepsOriginal: false, provider: .googleDrive))
        XCTAssertFalse(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member", stamped: fingerprint,
                                               original: nil, keepsOriginal: false, provider: .oneDrive))
        XCTAssertTrue(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member", stamped: fingerprint,
                                              original: nil, keepsOriginal: false, provider: .googleDrive, storageIdentity: identity))
        XCTAssertFalse(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member", stamped: fingerprint,
                                               original: nil, keepsOriginal: false, provider: .googleDrive, storageIdentity: String(repeating: "b", count: 64)))
        let metadata = root.appendingPathComponent("BusinessArchivePending").appendingPathComponent(id.uuidString + ".json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any])
        object.removeValue(forKey: "provider")
        try JSONSerialization.data(withJSONObject: object).write(to: metadata)
        XCTAssertEqual(try journal.read(id).effectiveProvider, .oneDrive)
    }
    func testProcessedOnlyTeamCaptureCanConfirmDuplicateWithoutOriginal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.jpg"), stamped = root.appendingPathComponent("stamped.jpg")
        try Data([1, 2, 3]).write(to: source)
        try Data([4, 5, 6]).write(to: stamped)
        let id = UUID(), organization = UUID()
        let journal = BusinessArchiveJournal(root: root)
        try journal.enqueue(id: id, date: Date(), originalExtension: "jpg", source: source,
            target: .init(organizationID: organization, userID: "member-uid", keepsOriginal: false),
            profile: .init(id: organization, name: "Equipe"))
        try journal.markReady(id: id, stampedSource: stamped)
        try journal.markVerified(id, variant: "stamped")
        XCTAssertTrue(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member-uid",
            stamped: try CloudFileFingerprint.read(stamped), original: nil, keepsOriginal: false))
    }

    func testTeamCaptureUsesDurableCopiesAndFrozenIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.heic")
        let stamped = root.appendingPathComponent("stamped.jpg")
        try Data([1, 2, 3]).write(to: source)
        try Data([4, 5, 6, 7]).write(to: stamped)
        let id = UUID(), organization = UUID(), date = Date(timeIntervalSince1970: 1_795_470_002)
        let target = BusinessCaptureTarget(organizationID: organization, userID: "member-uid", keepsOriginal: true)
        let profile = CaptureProfileTag(id: organization, name: "Equipe")
        let journal = BusinessArchiveJournal(root: root)
        try journal.enqueue(id: id, date: date, originalExtension: "heic", source: source, target: target, profile: profile)
        var capture = try journal.read(id)
        XCTAssertFalse(capture.ready)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.originalURL(capture).path))
        XCTAssertTrue(capture.originalName.contains("OneDrive"))
        XCTAssertEqual(CloudArchiveFilename(capture.stampedName)?.profile?.id, organization)
        try journal.markReady(id: id, stampedSource: stamped)
        capture = try journal.read(id)
        XCTAssertTrue(capture.ready)
        XCTAssertFalse(capture.finished)
        let originalFingerprint = try CloudFileFingerprint.read(source)
        let stampedFingerprint = try CloudFileFingerprint.read(stamped)
        XCTAssertFalse(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member-uid",
            stamped: stampedFingerprint, original: originalFingerprint, keepsOriginal: true))
        try journal.markVerified(id, variant: "original")
        XCTAssertFalse(try journal.read(id).finished)
        try journal.markVerified(id, variant: "stamped")
        capture = try BusinessArchiveJournal(root: root).read(id)
        XCTAssertTrue(capture.finished)
        XCTAssertTrue(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member-uid",
            stamped: stampedFingerprint, original: originalFingerprint, keepsOriginal: true))
        XCTAssertFalse(journal.confirmsDelivery(id: id, organizationID: organization, userID: "other",
            stamped: stampedFingerprint, original: originalFingerprint, keepsOriginal: true))
        XCTAssertFalse(journal.confirmsDelivery(id: id, organizationID: UUID(), userID: "member-uid",
            stamped: stampedFingerprint, original: originalFingerprint, keepsOriginal: true))
        XCTAssertFalse(journal.confirmsDelivery(id: id, organizationID: organization, userID: "member-uid",
            stamped: originalFingerprint, original: originalFingerprint, keepsOriginal: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.stampedURL(capture).path))
        XCTAssertThrowsError(try journal.enqueue(id: id, date: date, originalExtension: "heic", source: source,
            target: BusinessCaptureTarget(organizationID: organization, userID: "other", keepsOriginal: true), profile: profile))
    }
}
