import XCTest
@testable import Momentra

final class SharedPhotoCatalogTests: XCTestCase {
    func testOrganizationProfileIsPublishedOnlyForItsVerifiedIdentity() {
        let personal = StampProfile(name: "Pessoal"), business = StampProfile(name: "JMD Hamoa")
        let allowed = SharedPhotoCatalogBuilder.make(personal: [personal], organizations: [business], selectedID: business.id,
            currentUserID: "member", verified: true, organizationUserID: "member", selectedOrganization: true)
        XCTAssertEqual(allowed.profiles.map(\.id), [personal.id, business.id])
        XCTAssertEqual(allowed.profiles.last?.organizationOwnerUserID, "member")
        for verified in [false, true] {
            let other = SharedPhotoCatalogBuilder.make(personal: [personal], organizations: [business], selectedID: business.id,
                currentUserID: "other", verified: verified, organizationUserID: "member")
            XCTAssertEqual(other.profiles.map(\.id), [personal.id])
            XCTAssertNil(other.selectedID)
        }
        let unverified = SharedPhotoCatalogBuilder.make(personal: [personal], organizations: [business], selectedID: business.id,
            currentUserID: "member", verified: false, organizationUserID: "member")
        XCTAssertEqual(unverified.profiles.map(\.id), [personal.id])
        XCTAssertNil(unverified.selectedID)
    }

    func testRoundTripPreservesSeparateOrganizationIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let personal = SharedPhotoCatalog.Profile(id: UUID(), name: "Pessoal", organizationOwnerUserID: nil)
        let business = SharedPhotoCatalog.Profile(id: UUID(), name: "JMD Hamoa", organizationOwnerUserID: "member-id")
        let catalog = SharedPhotoCatalog(profiles: [personal, business], selectedID: business.id, selectedOwnerUserID: "member-id")
        try catalog.save(root: root)
        XCTAssertEqual(try SharedPhotoCatalog.load(root: root), catalog)
        let bytes = try Data(contentsOf: root.appendingPathComponent("profiles.json"))
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertFalse(text.localizedCaseInsensitiveContains("token"))
    }

    func testRejectsDuplicateProfilesAndUnknownSelection() throws {
        let profile = SharedPhotoCatalog.Profile(id: UUID(), name: "Pessoal", organizationOwnerUserID: nil)
        XCTAssertFalse(SharedPhotoCatalog(profiles: [profile, profile], selectedID: nil).isValid)
        XCTAssertFalse(SharedPhotoCatalog(profiles: [profile], selectedID: UUID()).isValid)
        let invalid = SharedPhotoCatalog.Profile(id: UUID(), name: "Empresa", organizationOwnerUserID: "")
        XCTAssertFalse(SharedPhotoCatalog(profiles: [invalid], selectedID: nil).isValid)
    }

    func testSameUUIDIsSeparateAcrossScopesAndDefaultIsExcluded() throws {
        let id = UUID(), defaultID = UUID()
        let local = StampProfile(id: id, name: "Obra")
        let business = StampProfile(id: id, name: "Obra")
        let defaultProfile = StampProfile(id: defaultID, name: "Padrão")
        let catalog = SharedPhotoCatalogBuilder.make(personal: [defaultProfile, local], organizations: [business], selectedID: id,
            currentUserID: "member", verified: true, organizationUserID: "member", defaultProfileID: defaultID, selectedOrganization: true)
        XCTAssertTrue(catalog.isValid)
        XCTAssertEqual(catalog.profiles.count, 2)
        XCTAssertEqual(Set(catalog.profiles.map(\.selectionKey)).count, 2)
        XCTAssertEqual(catalog.selectedOwnerUserID, "member")
        XCTAssertFalse(catalog.profiles.contains(where: { $0.id == defaultID }))
        XCTAssertEqual(try JSONDecoder().decode(SharedPhotoCatalog.self, from: JSONEncoder().encode(catalog)), catalog)
        let signedOut = SharedPhotoCatalogBuilder.make(personal: [local], organizations: [business], selectedID: id,
            currentUserID: nil, verified: false, organizationUserID: nil, selectedOrganization: true)
        XCTAssertNil(signedOut.selectedID)
    }
}
