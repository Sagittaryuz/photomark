import XCTest
@testable import Momentra

final class GalleryOwnerArchiveTests: XCTestCase {
    func testOwnerFavoriteKeySeparatesAccountsOrganizationsAndFiles() {
        let capture = UUID()
        let original = row(1, id: capture)
        let otherOwner = row(1, owner: "other", id: capture)
        let otherOrganization = row(1, organization: other, id: capture)
        let otherFile = row(2, id: capture)
        XCTAssertEqual(Set([original.favoriteKey, otherOwner.favoriteKey,
                            otherOrganization.favoriteKey, otherFile.favoriteKey]).count, 4)
        XCTAssertEqual(original.favoriteKey, row(1, id: capture).favoriteKey)
    }

    private let org = UUID(), other = UUID()
    private func request(_ selected: UUID? = nil, corporate: Bool = true, user: String? = "owner",
                         verified: Bool = true, eligible: Bool = true) -> GalleryArchiveRequest? {
        GalleryArchiveRequest(user: user, verified: verified, profileUser: "owner", profiles: [org],
                              selected: selected, corporate: corporate, eligible: eligible, refresh: 0, activation: 0)
    }
    private func row(_ index: Int, owner: String = "owner", organization: UUID? = nil,
                     id: UUID = UUID()) -> GalleryOwnerPhoto {
        GalleryOwnerPhoto(organization: (organization ?? org).uuidString, owner: owner,
            photo: .init(id: id.uuidString, fileID: "file-\(index)", bytes: 100,
                         sha256: String(repeating: "a", count: 64), createdAt: Int64(index * 1000)))
    }

    func testTransientRefreshRetainsOnlyCurrentScopeAndNeverAcceptsLateList() throws {
        let current = try XCTUnwrap(request())
        func refreshed(_ owner: String, _ organization: UUID, _ activation: Int) throws -> GalleryArchiveRequest {
            try XCTUnwrap(GalleryArchiveRequest(user: owner, verified: true, profileUser: owner, profiles: [organization],
                selected: organization, corporate: true, eligible: true, refresh: 1, activation: activation))
        }
        let retry = try refreshed("owner", org, 0)
        let late = UUID(), latest = UUID()
        let verified = (0..<783).map { row($0) }
        func count(_ next: GalleryArchiveRequest?, retaining: GalleryArchiveRequest?) -> Int {
            55 + (next?.canRetain(retaining) == true ? verified.filter { $0.allowed(by: next) }.count : 0)
        }
        XCTAssertEqual(count(current, retaining: nil), 55)
        XCTAssertEqual(count(current, retaining: current), 838)
        XCTAssertEqual(count(retry, retaining: current), 838)
        XCTAssertFalse(retry.accepts(current, currentLoad: latest, responseLoad: late))
        XCTAssertFalse(retry.accepts(retry, currentLoad: latest, responseLoad: late))
        XCTAssertTrue(retry.accepts(retry, currentLoad: latest, responseLoad: latest))
        XCTAssertEqual(count(try refreshed("owner", other, 0), retaining: current), 55)
        XCTAssertEqual(count(try refreshed("other", org, 0), retaining: current), 55)
        XCTAssertEqual(count(nil, retaining: current), 55)
        let back = try refreshed("owner", org, 1)
        XCTAssertTrue(back.sharesScope(with: current))
        XCTAssertFalse(try refreshed("other", org, 1).sharesScope(with: current))
        XCTAssertFalse(try refreshed("owner", other, 1).sharesScope(with: current))
        XCTAssertEqual(count(back, retaining: current), 55)
        XCTAssertEqual(count(back, retaining: back), 838)
    }

    func testAllAndCorporateCountsPaginationAndReentry() throws {
        let archived = (0..<783).map { row($0) }
        let list = try GalleryOwnerPhoto.unique(archived + [archived[0]])
        let ordinary = (0..<55).map { i in
            let date = Date(timeIntervalSince1970: TimeInterval(1000 + i))
            let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/\(UUID().uuidString).jpg"),
                                    isVideo: false, isProcessed: true, date: date)
            return GalleryItem(source: .capture(file), date: date,
                profile: CaptureProfileTag(id: org, name: "Same label", scope: i == 0 ? nil : "local"))
        }
        let all = GalleryCaptureRow.merge(ordinary, archive: list.filter { $0.allowed(by: request()) })
        XCTAssertEqual(all.count, 838)
        XCTAssertEqual(all.compactMap(\.ordinaryItem).count, 55)
        let scoped = GalleryItem.grouped(ordinary, origin: nil, profile: org, profileScope: "organization")
        XCTAssertTrue(scoped.isEmpty)
        let business = GalleryCaptureRow.merge(scoped, archive: list.filter { $0.allowed(by: request(org)) })
        XCTAssertEqual(business.count, 783)
        XCTAssertEqual(Set(business.map(\.id)).count, 783)
        for limit in stride(from: 90, through: 900, by: 90) {
            XCTAssertEqual(GalleryCaptureRow.visible(all, limit: limit).count, min(limit, 838))
            XCTAssertEqual(GalleryCaptureRow.visible(business, limit: limit).map(\.id), Array(business.suffix(limit)).map(\.id))
        }
        XCTAssertEqual(GalleryCaptureRow.merge([], archive: list.reversed()).map(\.id), business.map(\.id))
    }

    func testOwnerAndScopeGates() {
        let current = row(1)
        XCTAssertTrue(current.allowed(by: request()))
        XCTAssertFalse(current.allowed(by: request(org, corporate: false)))
        XCTAssertFalse(current.allowed(by: request(other)))
        XCTAssertFalse(current.allowed(by: request(user: nil)))
        XCTAssertFalse(current.allowed(by: request(user: "other")))
        XCTAssertFalse(current.allowed(by: request(verified: false)))
        XCTAssertFalse(current.allowed(by: request(eligible: false)))
        XCTAssertFalse(row(2, owner: "other").allowed(by: request()))
        XCTAssertFalse(row(3, organization: other).allowed(by: request()))
        func permits(_ role: String, _ enabled: Bool) -> Bool {
            let organization = BusinessAPIClient.OrganizationSummary(id: org.uuidString, name: "Same label",
                role: role, photoAssetId: "", captureReady: true, ownerArchiveReady: enabled, profileReady: true,
                storageIdentity: nil, storageProvider: .googleDrive)
            return request()?.permits(organization) == true
        }
        XCTAssertTrue(permits("owner", true))
        XCTAssertFalse(permits("admin", true))
        XCTAssertFalse(permits("member", true))
        XCTAssertFalse(permits("owner", false))
        XCTAssertFalse(GalleryProfileVisibility.showsRemovedFilter(scope: nil))
        XCTAssertTrue(GalleryProfileVisibility.showsRemovedFilter(scope: "local"))
        XCTAssertFalse(GalleryProfileVisibility.showsRemovedFilter(scope: "local", label: "old", organizations: ["Old"]))
        XCTAssertEqual(GalleryProfileVisibility.organizationIcon, "building.2.fill")
    }

    func testMapOnlyUsesIndependentlyAvailableStampedCopyFromTheSameOrganization() {
        let id = UUID()
        let archived = row(1, id: id)
        func item(_ organization: UUID, processed: Bool = true, capture: UUID? = nil) -> GalleryItem {
            let file = OriginalFile(url: URL(fileURLWithPath: "/Captures/\((capture ?? id).uuidString).jpg"),
                isVideo: false, isProcessed: processed, date: archived.photo.date)
            return GalleryItem(source: .capture(file), date: file.date,
                profile: CaptureProfileTag(id: organization, name: "Mesmo nome",
                                           organizationID: organization, scope: "organization"))
        }
        let correct = item(org)
        let candidates = [item(other), item(org, processed: false), item(org, capture: UUID()), correct]
        let selected = archived.localStampedCopy(in: candidates, request: request()) { _ in true }
        XCTAssertEqual(selected?.storageID, correct.storageID)
        XCTAssertTrue(selected?.copies.isEmpty == true)
        XCTAssertNil(archived.localStampedCopy(in: candidates, request: request(user: "other")) { _ in true })
        XCTAssertNil(archived.localStampedCopy(in: candidates, request: request()) { _ in false })
    }

    func testConflictingAndScopedIdentities() throws {
        let id = UUID()
        let a = row(1, id: id)
        XCTAssertThrowsError(try GalleryOwnerPhoto.unique([a, row(2, id: id)]))
        XCTAssertThrowsError(try GalleryOwnerPhoto.unique([a, row(1)]))
        XCTAssertEqual(try GalleryOwnerPhoto.unique([a, row(2, organization: other, id: id),
                                                     row(3, owner: "other", id: id)]).count, 3)
        func copy(_ scope: String?, _ directory: String) -> GalleryItem {
            let date = Date(timeIntervalSince1970: 100)
            let file = OriginalFile(url: URL(fileURLWithPath: "/\(directory)/\(id.uuidString).jpg"),
                                    isVideo: false, isProcessed: true, date: date)
            return GalleryItem(source: .capture(file), date: date,
                profile: CaptureProfileTag(id: org, name: "Same label",
                                           organizationID: scope == "organization" ? org : nil, scope: scope))
        }
        let known = copy("organization", "org"), unknown = copy(nil, "unknown")
        let personal = copy("local", "personal")
        let business = GalleryItem.grouped([unknown, personal, known], origin: nil, profile: org, profileScope: "organization")
        XCTAssertEqual(business.map(\.storageID), [known.storageID])
        XCTAssertTrue(business.first?.copies.isEmpty == true)
        let local = GalleryItem.grouped([known, personal], origin: nil, profile: org, profileScope: "local")
        XCTAssertEqual(local.map(\.storageID), [personal.storageID])
        XCTAssertTrue(local.first?.copies.isEmpty == true)
        XCTAssertEqual(GalleryCaptureRow.merge([personal], archive: [a]).count, 2)
    }
}
