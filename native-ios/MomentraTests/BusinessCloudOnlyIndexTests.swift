import XCTest
@testable import Momentra

final class BusinessCloudOnlyIndexTests: XCTestCase {
    func testReferenceIsIdempotentAndScopedToTheVerifiedOwnerAndOrganization() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let reference = makeReference(), index = BusinessCloudOnlyIndex(root: root)
        try index.store(reference)
        try index.store(reference)
        let reopened = BusinessCloudOnlyIndex(root: root)
        XCTAssertEqual(try reopened.read(reference.id, expectedUserID: reference.userID,
                                         organizationID: reference.organizationID), reference)
        XCTAssertEqual(try reopened.list(expectedUserID: reference.userID, organizations: [reference.organizationID]), [reference])
        XCTAssertTrue(try reopened.list(expectedUserID: "another-user", organizations: [reference.organizationID]).isEmpty)
        XCTAssertTrue(try reopened.list(expectedUserID: reference.userID, organizations: [UUID()]).isEmpty)
        XCTAssertThrowsError(try reopened.read(reference.id, expectedUserID: "another-user", organizationID: reference.organizationID))
        XCTAssertThrowsError(try reopened.read(reference.id, expectedUserID: reference.userID, organizationID: UUID()))
        let conflict = makeReference(id: reference.id, organization: reference.organizationID, user: "another-user")
        XCTAssertThrowsError(try reopened.store(conflict))
        XCTAssertEqual(try reopened.read(reference.id, expectedUserID: reference.userID,
                                         organizationID: reference.organizationID), reference)
    }

    func testAmbiguousOriginAndDamagedMetadataFailClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let reference = makeReference(), index = BusinessCloudOnlyIndex(root: root)
        let invalid = BusinessCloudOnlyReference(id: UUID(), organizationID: reference.organizationID, userID: reference.userID,
            provider: .googleDrive, storageIdentity: reference.storageIdentity, createdAt: reference.createdAt,
            profile: .init(id: reference.organizationID, name: "Equipe", scope: "local"),
            original: reference.original, stamped: reference.stamped)
        XCTAssertThrowsError(try index.store(invalid))
        try index.store(reference)
        let metadata = root.appendingPathComponent("BusinessCloudOnly").appendingPathComponent(reference.id.uuidString + ".json")
        try Data("{}".utf8).write(to: metadata)
        XCTAssertThrowsError(try index.read(reference.id, expectedUserID: reference.userID, organizationID: reference.organizationID))
        XCTAssertThrowsError(try index.list(expectedUserID: reference.userID, organizations: [reference.organizationID]))
    }

    func testOnlyExactAuthorOrganizationStorageAndFingerprintMatch() throws {
        let reference = makeReference()
        func photo(_ user: String, digest: String) -> BusinessAPIClient.TeamPhoto {
            .init(captureId: reference.id.uuidString, authorId: user, filename: "fixture.jpg", createdAt: 200,
                  byteCount: reference.stamped.byteCount, sha256: digest)
        }
        let good = photo(reference.userID, digest: reference.stamped.sha256)
        func match(_ photos: [BusinessAPIClient.TeamPhoto], provider: CloudDeliveryPlan.Provider = .googleDrive,
                   identity: String? = nil) throws -> [BusinessCloudOnlyReference] {
            try BusinessCloudOnlyCatalog.matched([reference], photos: photos, userID: reference.userID,
                organizationID: reference.organizationID, provider: provider, storageIdentity: identity ?? reference.storageIdentity)
        }
        XCTAssertEqual(try match([good]), [reference])
        XCTAssertTrue(try match([photo("other", digest: reference.stamped.sha256)]).isEmpty)
        XCTAssertTrue(try match([photo(reference.userID, digest: String(repeating: "d", count: 64))]).isEmpty)
        XCTAssertThrowsError(try match([good, good]))
        XCTAssertThrowsError(try match([good], provider: .oneDrive))
        XCTAssertThrowsError(try match([good], identity: String(repeating: "e", count: 64)))
    }

    private func makeReference(id: UUID = UUID(), organization: UUID = UUID(), user: String = "owner") -> BusinessCloudOnlyReference {
        let original = CloudFileFingerprint(byteCount: 10, sha256: String(repeating: "a", count: 64))
        let stamped = CloudFileFingerprint(byteCount: 20, sha256: String(repeating: "b", count: 64))
        return .init(id: id, organizationID: organization, userID: user, provider: .googleDrive,
                     storageIdentity: String(repeating: "c", count: 64), createdAt: Date(timeIntervalSince1970: 100),
                     profile: .init(id: organization, name: "Equipe", organizationID: organization, scope: "organization"),
                     original: original, stamped: stamped)
    }
}
