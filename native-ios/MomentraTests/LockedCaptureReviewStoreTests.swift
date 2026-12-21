import XCTest
import UIKit
@testable import Momentra

final class LockedCaptureReviewStoreTests: XCTestCase {
    private func image(_ color: UIColor) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 64), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 64))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
    }

    private func fixture(root: URL) throws -> (UUID, Date, Data, Data) {
        let id = UUID(), date = Date(timeIntervalSince1970: 1234)
        let original = try image(.blue), processed = try image(.green)
        for directory in ["Originals", "Processed"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        try original.write(to: LockedCaptureReviewStore.originalURL(id, root: root))
        try processed.write(to: LockedCaptureReviewStore.processedURL(id, root: root))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: date, profileID: nil, profileName: nil,
            cloudOwnerHash: nil, profileReviewRequired: true, captureAspect: "4:3")
        try LockedCaptureReviewStore.record(metadata,
            original: CloudFileFingerprint.read(LockedCaptureReviewStore.originalURL(id, root: root)),
            processed: CloudFileFingerprint.read(LockedCaptureReviewStore.processedURL(id, root: root)), root: root)
        return (id, date, original, processed)
    }

    func testPersonalDefaultRemainsUnstampedAndLocal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, date, original, processed) = try fixture(root: root)
        let personal = StampProfile(name: "Padrão")
        let choice = LockedCaptureReviewStore.Decision(profile: personal, scope: "local", stamp: false, target: nil)
        _ = try LockedCaptureReviewStore.begin(id, decision: choice, personalID: personal.id, root: root)
        _ = try LockedCaptureReviewStore.stage(id, bytes: processed, root: root)
        _ = try LockedCaptureReviewStore.applyStaged(id, root: root)
        let tag = CaptureProfileTag(id: personal.id, name: personal.name, scope: "local")
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: date, root: root, location: nil)
        try LockedCaptureReviewStore.complete(id, root: root)
        try LockedCaptureReviewStore.complete(id, root: root)
        XCTAssertTrue(try LockedCaptureReviewStore.pending(root: root).isEmpty)
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
        XCTAssertTrue(try CloudArchiveJournal(root: root).ids().isEmpty)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
    }

    @available(iOS 18.0, *)
    func testOrganizationReviewFreezesScopeAndSurvivesRetries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, date, original, processed) = try fixture(root: root)
        let organization = StampProfile(name: "Equipe sintética")
        let target = BusinessCaptureTarget(organizationID: organization.id, userID: "owner-a", keepsOriginal: true,
                                           provider: .googleDrive, storageIdentity: String(repeating: "a", count: 64))
        let choice = LockedCaptureReviewStore.Decision(profile: organization, scope: "organization", stamp: true, target: target)
        // Same UUID in different scopes is not evidence of the same profile.
        let personalID = organization.id
        let first = try LockedCaptureReviewStore.begin(id, decision: choice, personalID: personalID, root: root)
        XCTAssertEqual(try LockedCaptureReviewStore.begin(id, decision: choice, personalID: personalID, root: root), first)
        let different = LockedCaptureReviewStore.Decision(profile: StampProfile(name: "Outra"), scope: "local", stamp: true, target: nil)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: different, personalID: personalID, root: root))
        let stamped = try image(.red)
        _ = try LockedCaptureReviewStore.stage(id, bytes: stamped, root: root)
        let reviewed = try LockedCaptureReviewStore.applyStaged(id, root: root)
        _ = try LockedCaptureReviewStore.applyStaged(id, root: root)
        XCTAssertTrue(LockedCaptureReviewStore.sourceProcessedIsPreserved(reviewed, root: root))
        let tag = CaptureProfileTag(id: organization.id, name: organization.name, organizationID: organization.id, scope: "organization")
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: date, root: root, location: nil)
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: date, root: root, location: nil)
        let journal = BusinessArchiveJournal(root: root)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", source: LockedCaptureReviewStore.originalURL(id, root: root), target: target, profile: tag)
        try journal.markReady(id: id, stampedSource: LockedCaptureReviewStore.processedURL(id, root: root))
        try LockedCaptureReviewStore.complete(id, root: root)
        XCTAssertEqual(try journal.ids(), [id])
        XCTAssertEqual(PhotoProfileIndex.load(root: root).captures[id]?.scope, "organization")
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), stamped)
        XCTAssertNotEqual(processed, stamped)
        let session = root.appendingPathComponent("SyntheticSession")
        try FileManager.default.createDirectory(at: session.appendingPathComponent("Metadata"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: session.appendingPathComponent("Processed"), withIntermediateDirectories: true)
        let name = id.uuidString + ".jpg"
        try original.write(to: session.appendingPathComponent(name))
        try processed.write(to: session.appendingPathComponent("Processed").appendingPathComponent(name))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: date, profileID: nil, profileName: nil,
            cloudOwnerHash: nil, profileReviewRequired: true, captureAspect: "4:3")
        try JSONEncoder().encode(metadata).write(to: session.appendingPathComponent("Metadata").appendingPathComponent(id.uuidString + ".json"))
        XCTAssertTrue(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: nil))
        try Data("corrupt synthetic backup".utf8).write(to: root.appendingPathComponent("LockedCaptureReviews").appendingPathComponent(id.uuidString + "-before.jpg"))
        XCTAssertFalse(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: nil))
    }

    func testDefaultCannotBeStampedAndDifferentScopeCannotTakeOver() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, date, _, _) = try fixture(root: root)
        let personal = StampProfile(name: "Padrão")
        let invalid = LockedCaptureReviewStore.Decision(profile: personal, scope: "local", stamp: true, target: nil)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: invalid, personalID: personal.id, root: root))
        let foreign = CaptureProfileTag(id: UUID(), name: "Outro", scope: "local")
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: foreign, captureDate: date, root: root, location: nil)
        let choice = LockedCaptureReviewStore.Decision(profile: personal, scope: "local", stamp: false, target: nil)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: choice, personalID: personal.id, root: root))
    }

    func testDamagedReviewIsNotReportedAsAnEmptyList() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, _, original, processed) = try fixture(root: root)
        let marker = root.appendingPathComponent("LockedCaptureReviews").appendingPathComponent(id.uuidString + ".json")
        try Data("damaged".utf8).write(to: marker)
        XCTAssertThrowsError(try LockedCaptureReviewStore.pending(root: root))
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
    }

    @MainActor func testValidationFailureNeverRoutesAndRetryFinishesOnce() async throws {
        enum Denied: Error { case revoked }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, _, original, processed) = try fixture(root: root)
        let profile = StampProfile(name: "Padrão")
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "local", stamp: false, target: nil)
        var checks = 0
        do {
            try await LockedCaptureReviewCoordinator.resolve(id, choice: choice, personalID: profile.id, root: root) { _ in
                checks += 1
                if checks == 2 { throw Denied.revoked }
            }
            XCTFail("A revoked authorization cannot be committed")
        } catch Denied.revoked {} catch { XCTFail("Unexpected failure: \(error)") }
        XCTAssertNil(PhotoProfileIndex.load(root: root).captures[id])
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
        XCTAssertTrue(try CloudArchiveJournal(root: root).ids().isEmpty)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
        try await LockedCaptureReviewCoordinator.resolve(id, choice: choice, personalID: profile.id, root: root) { _ in }
        try await LockedCaptureReviewCoordinator.resolve(id, choice: choice, personalID: profile.id, root: root) { _ in }
        XCTAssertTrue(try LockedCaptureReviewStore.pending(root: root).isEmpty)
        XCTAssertEqual(PhotoProfileIndex.load(root: root).captures[id]?.scope, "local")
    }

    @MainActor func testRevokedOrganizationCannotPublishAndDifferentOwnerCannotTakeOver() async throws {
        enum Denied: Error { case revoked }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (id, _, original, processed) = try fixture(root: root)
        let profile = StampProfile(name: "Equipe sintética")
        let destination = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-a", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "b", count: 64))
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "organization", stamp: false, target: destination)
        var checks = 0
        do {
            try await LockedCaptureReviewCoordinator.resolve(id, choice: choice, personalID: UUID(), root: root) { _ in
                checks += 1
                if checks == 2 { throw Denied.revoked }
            }
            XCTFail("A revoked organization cannot be committed")
        } catch Denied.revoked {} catch { XCTFail("Unexpected failure: \(error)") }
        XCTAssertNil(PhotoProfileIndex.load(root: root).captures[id])
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
        XCTAssertTrue(try CloudArchiveJournal(root: root).ids().isEmpty)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.originalURL(id, root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LockedCaptureReviewStore.processedURL(id, root: root)), processed)
        let foreign = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-b", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: String(repeating: "c", count: 64))
        let different = LockedCaptureReviewStore.Decision(profile: profile, scope: "organization", stamp: false, target: foreign)
        XCTAssertThrowsError(try LockedCaptureReviewStore.begin(id, decision: different, personalID: UUID(), root: root))
    }

    @MainActor func testFreshOrganizationAuthorizationRejectsAmbiguousOrForeignDestination() throws {
        let profile = StampProfile(name: "Equipe sintética")
        let hash = String(repeating: "a", count: 64)
        let target = BusinessCaptureTarget(organizationID: profile.id, userID: "owner-a", keepsOriginal: true,
                                           provider: .googleDrive, storageIdentity: hash)
        let choice = LockedCaptureReviewStore.Decision(profile: profile, scope: "organization", stamp: true, target: target)
        func organization(_ id: UUID, role: String = "member", ready: Bool = true,
                          provider: String = "googleDrive", storage: String? = nil) throws -> BusinessAPIClient.OrganizationSummary {
            let object: [String: Any] = ["id": id.uuidString, "name": "Equipe sintética", "role": role,
                "photoAssetId": "", "profileReady": true, "captureReady": ready,
                "storageProvider": provider, "storageIdentity": storage ?? hash]
            return try JSONDecoder().decode(BusinessAPIClient.OrganizationSummary.self,
                                            from: JSONSerialization.data(withJSONObject: object))
        }
        let valid = try organization(profile.id)
        func permits(user: String? = "owner-a", verified: Bool = true, profileUser: String? = "owner-a",
                     profiles: [UUID]? = nil, organizations: [BusinessAPIClient.OrganizationSummary]) -> Bool {
            LockedCaptureReviewCoordinator.permitsOrganization(choice, currentUser: user, verified: verified,
                profileUser: profileUser, profileIDs: profiles ?? [profile.id], organizations: organizations)
        }
        XCTAssertTrue(permits(organizations: [valid]))
        XCTAssertFalse(permits(user: "owner-b", organizations: [valid]))
        XCTAssertFalse(permits(verified: false, organizations: [valid]))
        XCTAssertFalse(permits(profileUser: "owner-b", organizations: [valid]))
        XCTAssertFalse(permits(profiles: [profile.id, profile.id], organizations: [valid]))
        XCTAssertFalse(permits(organizations: [valid, valid]))
        XCTAssertFalse(permits(organizations: []))
        XCTAssertFalse(permits(organizations: [try organization(UUID())]))
        XCTAssertFalse(permits(organizations: [try organization(profile.id, role: "unknown")]))
        XCTAssertFalse(permits(organizations: [try organization(profile.id, ready: false)]))
        XCTAssertFalse(permits(organizations: [try organization(profile.id, provider: "oneDrive")]))
        XCTAssertFalse(permits(organizations: [try organization(profile.id, storage: String(repeating: "b", count: 64))]))
    }
}
