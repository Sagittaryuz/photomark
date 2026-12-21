import XCTest
@testable import Momentra

final class BusinessGalleryScopeTests: XCTestCase {
    private func scope(role: String = "owner", org: String = "org", linked: Bool = true,
                       provider: CloudDeliveryPlan.Provider = .googleDrive, captureReady: Bool = true) -> BusinessGalleryScope {
        let record = BusinessAPIClient.OrganizationSummary(id: org, name: "Same name", role: role, photoAssetId: "",
            captureReady: captureReady, ownerArchiveReady: linked, profileReady: true, storageIdentity: nil, storageProvider: provider)
        return BusinessGalleryScope(organization: record, viewerID: "owner")
    }

    func testReentryAndAuthorFilter() {
        let archive = (0..<783).map { i in
            BusinessAPIClient.ArchivePhoto(id: UUID().uuidString, fileID: "file\(i)", bytes: 100,
                sha256: String(repeating: "a", count: 64), createdAt: Int64(i))
        }
        let gallery = scope()
        let first = gallery.items(currentUser: "owner", author: nil, team: [], personalArchive: archive + archive)
        let second = scope().items(currentUser: "owner", author: "owner", team: [], personalArchive: archive.reversed())
        XCTAssertEqual(first.count, 783)
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        let afterSwitch = scope(provider: .oneDrive, captureReady: false)
            .items(currentUser: "owner", author: nil, team: [], personalArchive: archive)
        XCTAssertEqual(afterSwitch.map(\.id), first.map(\.id))
        XCTAssertTrue(first.allSatisfy { if case .owner = $0.source { return true }; return false })
        for other in [scope(role: "administrator"), scope(role: "member"), scope(org: "other", linked: false)] {
            XCTAssertTrue(other.items(currentUser: "owner", author: nil, team: [], personalArchive: archive).isEmpty)
        }
        XCTAssertTrue(gallery.items(currentUser: "owner", author: "other", team: [], personalArchive: archive).isEmpty)
        XCTAssertTrue(gallery.items(currentUser: "other", author: nil, team: [], personalArchive: archive).isEmpty)
        XCTAssertTrue(gallery.items(currentUser: nil, author: nil, team: [], personalArchive: archive).isEmpty)
    }

    func testScopedCollisionAndOrder() {
        let capture = UUID().uuidString
        let photo = BusinessAPIClient.ArchivePhoto(id: capture.lowercased(), fileID: "private",
            bytes: 100, sha256: String(repeating: "a", count: 64), createdAt: 10)
        let team = ["other", "owner"].map {
            BusinessAPIClient.TeamPhoto(captureId: capture, authorId: $0, filename: "team.jpg", createdAt: 20, byteCount: 100)
        }
        let gallery = scope()
        let rows = gallery.items(currentUser: "owner", author: nil, team: [team[0]], personalArchive: [photo])
        XCTAssertEqual(rows.map(\.id.author), ["owner", "other"])
        let repeated = gallery.items(currentUser: "owner", author: nil, team: team + team, personalArchive: [photo])
        XCTAssertEqual(repeated.count, 2)
        XCTAssertTrue(repeated.allSatisfy { if case .team = $0.source { return true }; return false })
        XCTAssertEqual(gallery.items(currentUser: "owner", author: "other", team: team, personalArchive: [photo]).count, 1)
    }
}
