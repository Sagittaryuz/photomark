import Foundation
import XCTest
@testable import Momentra

final class BusinessVideoJournalTests: XCTestCase {
    func testRecordedVideoSurvivesRestartAndRequiresBothVerifiedReceipts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), org = UUID(), date = Date(timeIntervalSince1970: 1_795_470_002)
        let identity = String(repeating: "a", count: 64)
        let target = BusinessCaptureTarget(organizationID: org, userID: "owner", keepsOriginal: true,
            provider: .googleDrive, storageIdentity: identity)
        let profile = CaptureProfileTag(id: org, name: "Equipe", organizationID: org, scope: "organization")
        let journal = BusinessArchiveJournal(root: root)
        try journal.prepareVideo(id: id, date: date, target: target, profile: profile, needsStamp: true)
        try journal.prepareVideo(id: id, date: date, target: target, profile: profile, needsStamp: true)
        XCTAssertEqual(try journal.ids(), [id])
        XCTAssertTrue(journal.protectsVideoFromTrash(id))
        XCTAssertFalse(try journal.read(id).ready)
        let item = try BusinessArchiveJournal(root: root).read(id)
        XCTAssertEqual(item.organizationID, org)
        XCTAssertEqual(item.userID, "owner")
        XCTAssertEqual(item.storageIdentity, identity)
        XCTAssertTrue(item.stampedName.hasSuffix("-stamped.mov"))
        XCTAssertEqual(CloudArchiveFilename(item.stampedName)?.isVideo, true)
        let access = BusinessVideoAccess.read(root: root)
        XCTAssertTrue(access.allows(isVideo: true, id: id, profile: profile, currentUser: "owner", verified: true, profileUser: "owner", organizations: [org]))
        XCTAssertFalse(access.allows(isVideo: true, id: id, profile: profile, currentUser: "other", verified: true, profileUser: "other", organizations: [org]))
        XCTAssertFalse(access.allows(isVideo: true, id: id, profile: profile, currentUser: "owner", verified: false, profileUser: "owner", organizations: [org]))
        XCTAssertFalse(access.allows(isVideo: true, id: id, profile: profile, currentUser: "owner", verified: true, profileUser: "owner", organizations: []))
        XCTAssertFalse(access.allows(isVideo: true, id: id, profile: .init(id: org, name: "Pessoal", scope: "local"), currentUser: "owner", verified: true, profileUser: "owner", organizations: [org]))
        XCTAssertFalse(access.allows(isVideo: true, id: UUID(), profile: profile, currentUser: "owner", verified: true, profileUser: "owner", organizations: [org]))
        let source = journal.originalURL(item), output = journal.stampedURL(item)
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: source)
        try Data([4, 5, 6]).write(to: output)
        try BusinessArchiveJournal(root: root).markVideoReady(id: id)
        try journal.markVideoReady(id: id)
        XCTAssertEqual(try journal.read(id).original, try CloudFileFingerprint.read(source))
        XCTAssertEqual(try journal.read(id).stamped, try CloudFileFingerprint.read(output))
        XCTAssertTrue(journal.protectsVideoFromTrash(id))
        try journal.markVerified(id, variant: "stamped")
        XCTAssertTrue(journal.protectsVideoFromTrash(id))
        try journal.markVerified(id, variant: "original")
        XCTAssertTrue(try journal.read(id).finished)
        XCTAssertFalse(journal.protectsVideoFromTrash(id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    func testUnstampedVideoDoesNotUploadTwoIdenticalCopiesOrAcceptAnotherScope() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), org = UUID(), date = Date(timeIntervalSince1970: 100)
        let target = BusinessCaptureTarget(organizationID: org, userID: "owner", keepsOriginal: true,
            provider: .oneDrive, storageIdentity: String(repeating: "b", count: 64))
        let journal = BusinessArchiveJournal(root: root)
        XCTAssertThrowsError(try journal.prepareVideo(id: id, date: date, target: target,
            profile: .init(id: org, name: "Pessoal", scope: "local"), needsStamp: false))
        let profile = CaptureProfileTag(id: org, name: "Equipe", organizationID: org, scope: "organization")
        try journal.prepareVideo(id: id, date: date, target: target, profile: profile, needsStamp: false)
        let wrong = BusinessCaptureTarget(organizationID: org, userID: "other", keepsOriginal: true,
            provider: .oneDrive, storageIdentity: String(repeating: "b", count: 64))
        XCTAssertThrowsError(try journal.prepareVideo(id: id, date: date, target: wrong, profile: profile, needsStamp: false))
        let item = try journal.read(id)
        XCTAssertFalse(item.keepsOriginal)
        XCTAssertEqual(journal.originalURL(item), journal.stampedURL(item))
        try FileManager.default.createDirectory(at: journal.originalURL(item).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([8, 9]).write(to: journal.originalURL(item))
        try journal.markVideoReady(id: id)
        try journal.markVerified(id, variant: "stamped")
        XCTAssertTrue(try journal.read(id).finished)
    }
}
