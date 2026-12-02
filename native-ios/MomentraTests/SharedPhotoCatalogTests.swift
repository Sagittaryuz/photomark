import XCTest
@testable import Momentra

final class SharedPhotoCatalogTests: XCTestCase {
    func testRoundTripPreservesSeparateOrganizationIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let personal = SharedPhotoCatalog.Profile(id: UUID(), name: "Pessoal", organizationOwnerUserID: nil)
        let business = SharedPhotoCatalog.Profile(id: UUID(), name: "JMD Hamoa", organizationOwnerUserID: "member-id")
        let catalog = SharedPhotoCatalog(profiles: [personal, business], selectedID: business.id)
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
}
