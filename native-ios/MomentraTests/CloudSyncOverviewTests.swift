import XCTest
@testable import Momentra

final class CloudSyncOverviewTests: XCTestCase {
    func testOrganizationTitlesRequireVerifiedMatchingIdentity() {
        let first = UUID(), second = UUID()
        let profiles = [StampProfile(id: first, name: "JMD Hamoa"), StampProfile(id: second, name: "Outra equipe")]
        func title(_ id: UUID, owner: String?, user: String?, verified: Bool) -> String {
            CloudSyncSnapshot.organizationTitle(id: id, provider: .oneDrive, profiles: profiles,
                profileUserID: owner, currentUserID: user, verified: verified)
        }
        XCTAssertEqual(title(first, owner: "A", user: "A", verified: true), "OneDrive · JMD Hamoa")
        XCTAssertEqual(title(second, owner: "A", user: "A", verified: true), "OneDrive · Outra equipe")
        XCTAssertEqual(title(first, owner: "A", user: "B", verified: true), "OneDrive · organização")
        XCTAssertEqual(title(first, owner: "A", user: "A", verified: false), "OneDrive · organização")
        XCTAssertEqual(title(first, owner: nil, user: nil, verified: true), "OneDrive · organização")
    }

    func testPerDestinationCountsOnlyVerifiedReceiptsAndRetainsUncertainUploads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .oneDrive, accountHash: String(repeating: "a", count: 64)))
        let google = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "b", count: 64)))
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [one, google], keepOriginal: false))
        let journal = CloudArchiveJournal(root: root), id = UUID()
        try journal.enqueue(id: id, date: Date(), originalExtension: "jpg", plan: plan)
        var capture = try journal.read(id)
        capture.plan.confirm(destination: one, originalID: nil, stampedID: "verified-file")
        capture.plan.markUncertain(destination: google)
        try journal.write(capture)

        let snapshot = CloudSyncSnapshot.read(root: root, userID: nil)
        let oneRow = try XCTUnwrap(snapshot.rows.first(where: { $0.id == .personal(one) }))
        let googleRow = try XCTUnwrap(snapshot.rows.first(where: { $0.id == .personal(google) }))
        XCTAssertEqual(oneRow.verified, 1)
        XCTAssertEqual(oneRow.pending, 0)
        XCTAssertEqual(googleRow.verified, 0)
        XCTAssertEqual(googleRow.pending, 1)
        XCTAssertEqual(googleRow.uncertain, 1)
        XCTAssertEqual(snapshot.unreadable, 0)
    }

    func testOrganizationCountsOnlyCurrentUsersCaptures() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = BusinessArchiveJournal(root: root), organization = UUID()
        let source = root.appendingPathComponent("source.jpg")
        try Data([1, 2, 3]).write(to: source)
        for user in ["member-A", "member-B"] {
            try journal.enqueue(id: UUID(), date: Date(), originalExtension: "jpg", source: source,
                target: .init(organizationID: organization, userID: user, keepsOriginal: false),
                profile: .init(id: organization, name: "Equipe"))
        }
        let snapshot = CloudSyncSnapshot.read(root: root, userID: "member-A")
        let row = try XCTUnwrap(snapshot.rows.first)
        XCTAssertEqual(row.pending, 1)
        XCTAssertEqual(row.verified, 0)
        XCTAssertTrue(CloudSyncSnapshot.read(root: root, userID: nil).rows.isEmpty)
    }
}
