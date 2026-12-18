import XCTest
@testable import Momentra

@MainActor
final class CameraProfileCycleTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "photomark.tests.profile-cycle." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    func testOneProfileHasNoNextAndRemainsPersonal() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.isPersonalSelected)
        XCTAssertNil(store.nextProfileReference)
    }

    func testCycleSeparatesIdenticalIdentifiersAndPreservesData() {
        let store = StampProfilesStore(defaults: defaults)
        let personal = StampProfilesStore.Reference(id: store.personalID, scope: .local)
        XCTAssertTrue(store.create(named: "Local"))
        store.setNote("Somente local")
        let same = store.selectedID
        let local = StampProfilesStore.Reference(id: same, scope: .local)
        let business = StampProfilesStore.Reference(id: same, scope: .organization)
        store.replaceOrganizationProfiles([(same.uuidString, StampProfile(name: "Empresa", note: "Somente empresa"))])
        store.select(personal)
        for expected in [local, business, personal, local, business] {
            let next = store.nextProfileReference
            XCTAssertEqual(next, expected)
            if let next { store.select(next) }
            XCTAssertEqual(store.selectedReference, expected)
            if expected == personal { XCTAssertTrue(store.isPersonalSelected) }
        }
        XCTAssertEqual(store.profile(for: local)?.note, "Somente local")
        XCTAssertEqual(store.profile(for: business)?.note, "Somente empresa")
        XCTAssertTrue(store.isOrganizationSelected)
        let reloaded = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(reloaded.selectedReference, local)
        XCTAssertEqual(reloaded.profile(for: local)?.note, "Somente local")
        XCTAssertNil(reloaded.profile(for: business))
    }

    func testRevokedOrganizationLeavesOnlyPermittedProfilesInCycle() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Local"))
        let local = store.selectedReference
        let organizationID = UUID()
        let business = StampProfilesStore.Reference(id: organizationID, scope: .organization)
        store.replaceOrganizationProfiles([(organizationID.uuidString, StampProfile(name: "Empresa"))])
        store.select(business)
        store.replaceOrganizationProfiles([])
        XCTAssertEqual(store.selectedReference, local)
        XCTAssertFalse(store.scopedProfiles.contains { $0.reference == business })
        XCTAssertEqual(store.nextProfileReference?.id, store.personalID)
    }
}
