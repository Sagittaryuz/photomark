import XCTest
import CoreLocation
@testable import Momentra

@MainActor
final class StampProfilesStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "momentra.tests.stamp." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    func testLegacyLayoutIsPreservedUntilAnElementIsMoved() throws {
        let data = Data(#"{"mode":"combined","showsMap":false,"combinedSize":1.5,"position":"top"}"#.utf8)
        var layout = try JSONDecoder().decode(StampLayout.self, from: data)
        let original = layout
        XCTAssertEqual(try JSONDecoder().decode(StampLayout.self, from: JSONEncoder().encode(layout)), original)
        layout.setIndividualPosition(StampPoint(x: 1, y: 1), for: .locationQR)
        XCTAssertEqual(layout.mode, .combined)
        layout.setIndividualPosition(StampPoint(x: 0, y: 1), for: .information)
        XCTAssertEqual(layout.mode, .separate)
        XCTAssertEqual(layout.information, StampPoint(x: 0, y: 1))
        XCTAssertEqual(layout.position, original.position)
        XCTAssertEqual(layout.combinedSize, original.combinedSize)
        XCTAssertEqual(layout.showsMap, original.showsMap)
        XCTAssertEqual(layout.logo, original.logo)
    }

    func testFixedModelPositionsAreOptInAndPersistPerTemplate() throws {
        var layout = StampLayout()
        layout.template = .construction
        layout.setTemplateValue("Dados preservados", for: "Título")
        XCTAssertFalse(layout.usesIndividualFixedPositions)
        layout.setIndividualPosition(.init(x: 1, y: 0), for: .logo)
        XCTAssertTrue(layout.usesIndividualFixedPositions)
        XCTAssertEqual(layout.fixedPosition(for: .logo), .init(x: 1, y: 0))
        XCTAssertEqual(layout.templateValue("Título"), "Dados preservados")
        layout.selectTemplate(.portrait)
        XCTAssertFalse(layout.usesIndividualFixedPositions)
        layout.selectTemplate(.construction)
        XCTAssertEqual(layout.fixedPosition(for: .logo), .init(x: 1, y: 0))
        XCTAssertEqual(try JSONDecoder().decode(StampLayout.self, from: JSONEncoder().encode(layout)), layout)
    }

    func testOrganizationEditorDraftDoesNotEditLocalNamesake() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Obra"))
        let original = store.selected
        let organization = StampProfile(id: original.id, name: "Obra", note: "Empresa")
        let isolated = StampProfilesStore(organizationDraft: organization)
        let draft = StampProfilesStore(draftOf: isolated)
        draft.setNote("Somente rascunho da empresa")
        XCTAssertEqual(draft.selected.note, "Somente rascunho da empresa")
        XCTAssertEqual(store.selected, original)
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selected, original)
        XCTAssertFalse(draft.editableStampProfiles.contains(where: { $0.id == draft.personalID }))
    }

    func testNewProfileUsesIndividualPositionsAndKeepsPersonalProfile() {
        let store = StampProfilesStore(defaults: defaults)
        let personal = store.selected
        XCTAssertTrue(store.create(named: "Obra"))
        XCTAssertEqual(store.selected.layout.mode, .separate)
        store.select(personal.id)
        XCTAssertTrue(store.isPersonalSelected)
        XCTAssertEqual(store.selected.layout, personal.layout)
        XCTAssertFalse(store.editableStampProfiles.contains(where: { $0.id == personal.id }))
    }

    func testDeletingLocalNamesakeDoesNotRemoveOrganizationProfile() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "JMD Hamoa"))
        let localID = store.selectedID
        let organizationID = UUID()
        let shared = StampProfile(name: "JMD Hamoa", note: "Corporativo")
        store.replaceOrganizationProfiles([(organizationID.uuidString, shared)])
        let draft = StampProfilesStore(draftOf: store)
        draft.select(localID)
        draft.removeSelected()
        store.applyDraft(draft)
        XCTAssertFalse(store.profiles.contains(where: { $0.id == localID }))
        XCTAssertEqual(store.organizationProfiles.first?.id, organizationID)
        XCTAssertEqual(store.organizationProfiles.first?.note, "Corporativo")
        store.cacheVerifiedOrganizationProfiles(userID: "conta-a")
        let restarted = StampProfilesStore(defaults: defaults)
        XCTAssertNil(restarted.cachedOrganizationProfile(id: organizationID, verifiedUserID: "conta-b"))
        XCTAssertEqual(restarted.cachedOrganizationProfile(id: organizationID, verifiedUserID: "conta-a")?.note, "Corporativo")
        restarted.replaceOrganizationProfiles([(organizationID.uuidString, shared)])
        XCTAssertEqual(restarted.organizationProfiles.first?.id, organizationID)
        XCTAssertFalse(restarted.profiles.contains(where: { $0.id == localID }))
    }

    func testExistingUserNamedPadraoIsNotRenamed() throws {
        let user = StampProfile(name: "Padrão", note: "Criado pelo usuário")
        defaults.set(try JSONEncoder().encode([user]), forKey: "native.stamp.layoutProfiles.v1")
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertNotEqual(store.personalID, user.id)
        XCTAssertEqual(store.profiles.first(where: { $0.id == user.id }), user)
    }

    func testRenameOnlyTargetsDefaultIdentifiedBySavedID() throws {
        let formerDefault = StampProfile(name: "Pessoal")
        let userProfile = StampProfile(name: "Pessoal", note: "Perfil criado pelo usuário")
        defaults.set(try JSONEncoder().encode([formerDefault, userProfile]), forKey: "native.stamp.layoutProfiles.v1")
        defaults.set(formerDefault.id.uuidString, forKey: "native.stamp.personalProfileID.v1")
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(store.personalID, formerDefault.id)
        XCTAssertEqual(store.profiles.first(where: { $0.id == formerDefault.id })?.name, "Padrão")
        XCTAssertEqual(store.profiles.first(where: { $0.id == userProfile.id })?.name, "Pessoal")
        XCTAssertEqual(store.profiles.first(where: { $0.id == userProfile.id })?.note, "Perfil criado pelo usuário")
    }

    func testLocalAndOrganizationCanShareUUIDWithoutSharingSelectionOrDeletion() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Projeto"))
        let sameID = store.selectedID
        store.setNote("Local")
        store.replaceOrganizationProfiles([(sameID.uuidString, StampProfile(name: "Projeto", note: "Empresa"))])
        XCTAssertEqual(store.organizationProfiles.count, 1)
        store.select(.init(id: sameID, scope: .organization))
        XCTAssertTrue(store.isOrganizationSelected)
        XCTAssertEqual(store.selected.note, "Empresa")
        store.removeSelected()
        store.rename("Não deve mudar")
        XCTAssertEqual(store.profiles.first(where: { $0.id == sameID })?.note, "Local")
        XCTAssertEqual(store.profiles.first(where: { $0.id == sameID })?.name, "Projeto")
        store.select(.init(id: sameID, scope: .local))
        XCTAssertFalse(store.isOrganizationSelected)
        XCTAssertEqual(store.selected.note, "Local")
        store.removeSelected()
        XCTAssertEqual(store.organizationProfiles.first?.id, sameID)
        store.select(.init(id: sameID, scope: .organization))
        XCTAssertEqual(store.selected.note, "Empresa")
        store.replaceOrganizationProfiles([])
        XCTAssertFalse(store.isOrganizationSelected)
        XCTAssertTrue(store.isPersonalSelected)
    }

    func testLegacyUnscopedSelectionRefusesAnAmbiguousUUID() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Projeto"))
        let sameID = store.selectedID
        store.replaceOrganizationProfiles([(sameID.uuidString, StampProfile(name: "Empresa"))])
        store.select(store.personalID)
        store.select(sameID)
        XCTAssertTrue(store.isPersonalSelected)
    }

    func testSignOutClearsOrganizationSelectionAndCacheIsBoundToUser() {
        let store = StampProfilesStore(defaults: defaults)
        let orgID = UUID()
        store.replaceOrganizationProfiles([(orgID.uuidString, StampProfile(name: "Empresa"))])
        store.cacheVerifiedOrganizationProfiles(userID: "account-A")
        store.select(.init(id: orgID, scope: .organization))
        XCTAssertTrue(store.isOrganizationSelected)
        store.replaceOrganizationProfiles([])
        XCTAssertTrue(store.isPersonalSelected)
        XCTAssertTrue(store.organizationProfiles.isEmpty)
        let restarted = StampProfilesStore(defaults: defaults)
        XCTAssertNil(restarted.cachedOrganizationProfile(id: orgID, verifiedUserID: "account-B"))
        XCTAssertEqual(restarted.cachedOrganizationProfile(id: orgID, verifiedUserID: "account-A")?.id, orgID)
    }

    func testDraftChangesAreAppliedOnlyWhenSaved() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Obra"))
        let before = store.selected.layout
        let cancelled = StampProfilesStore(draftOf: store)
        var moved = cancelled.selected.layout
        moved.setIndividualPosition(StampPoint(x: 1, y: 1), for: .map)
        cancelled.setLayout(moved)
        XCTAssertEqual(store.selected.layout, before)
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selected.layout, before)
        store.applyDraft(cancelled)
        XCTAssertEqual(store.selected.layout, moved)
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selected.layout, moved)
    }

    func testPersonalNameIsFixedAndCannotBeReused() {
        let store = StampProfilesStore(defaults: defaults)
        let personal = store.personalID
        store.rename("Outro")
        store.removeSelected()
        XCTAssertEqual(store.selectedID, personal)
        XCTAssertEqual(store.selected.name, "Padrão")
        XCTAssertFalse(store.create(named: "  PeSsOaL  "))
        XCTAssertFalse(store.create(named: "  "))
        XCTAssertTrue(store.create(named: "  Hamoa  "))
        XCTAssertEqual(store.selected.name, "Hamoa")
        store.rename("Pessoal")
        XCTAssertEqual(store.selected.name, "Hamoa")
    }

    func testLocationTimeoutFallbackDoesNotReplaceSavedSelection() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Obra"))
        let work = store.selectedID
        store.selectPersonalForThisSession()
        XCTAssertTrue(store.isPersonalSelected)
        let restarted = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(restarted.personalID, store.personalID)
        XCTAssertEqual(restarted.selectedID, work)
    }

    func testCameraProfileCycleUsesMenuOrderAndWraps() {
        let store = StampProfilesStore(defaults: defaults)
        let first = store.selectedID
        XCTAssertNil(store.nextProfileID)
        XCTAssertTrue(store.create(named: "Obra"))
        let second = store.selectedID
        let organization = UUID()
        store.replaceOrganizationProfiles([(organization.uuidString, StampProfile(name: "Obra"))])
        XCTAssertEqual(store.nextProfileID, organization)
        store.select(organization)
        XCTAssertEqual(store.nextProfileID, first)
        store.select(first)
        XCTAssertEqual(store.nextProfileID, second)
    }

    func testOrganizationProfileIsReadOnlyAndDoesNotOverwritePersonalSelection() {
        let store = StampProfilesStore(defaults: defaults)
        let personalID = store.selectedID
        let organizationID = UUID()
        let shared = StampProfile(name: "Empresa", note: "Original")
        store.replaceOrganizationProfiles([(organizationID.uuidString, shared)])
        store.select(organizationID)
        XCTAssertTrue(store.isOrganizationSelected)
        store.rename("Alterado")
        store.setNote("Alterado")
        XCTAssertEqual(store.selected.name, "Empresa")
        XCTAssertEqual(store.selected.note, "Original")
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selectedID, personalID)
        let draft = StampProfilesStore(draftOf: store)
        draft.rename("Pessoal editado")
        store.applyDraft(draft)
        XCTAssertEqual(store.selectedID, organizationID)
        store.replaceOrganizationProfiles([])
        XCTAssertEqual(store.selectedID, personalID)
        XCTAssertEqual(store.selected.name, "Padrão")
    }

    func testOrganizationStorageIdentityIsBoundToCurrentSnapshotAndUser() {
        let store = StampProfilesStore(defaults: defaults)
        let organization = UUID(), other = UUID()
        let fingerprint = String(repeating: "a", count: 64)
        store.replaceOrganizationProfiles([(organization.uuidString, StampProfile(name: "Empresa"))])
        store.setOrganizationStorageIdentities([organization: fingerprint, other: fingerprint], userID: "user-A",
                                               providers: [organization: .googleDrive, other: .oneDrive])
        XCTAssertEqual(store.organizationStorageIdentities, [organization: fingerprint])
        XCTAssertEqual(store.organizationStorageProviders, [organization: .googleDrive])
        XCTAssertEqual(store.organizationIdentityUserID, "user-A")
        store.replaceOrganizationProfiles([])
        XCTAssertTrue(store.organizationStorageIdentities.isEmpty)
        XCTAssertTrue(store.organizationStorageProviders.isEmpty)
        XCTAssertNil(store.organizationIdentityUserID)
    }

    func testDraftChangesPersistOnlyAfterSaving() {
        let original = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(original.create(named: "Projeto"))
        let initial = original.selected
        let draft = StampProfilesStore(draftOf: original)
        draft.rename("Obra")
        draft.setLogo("obra.png", for: draft.selectedID)
        XCTAssertEqual(original.selected, initial)
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selected, initial)
        original.applyDraft(draft)
        XCTAssertEqual(original.selected.name, "Obra")
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selected.logoName, "obra.png")
    }

    func testTemplateImagesRemainIndependentAndDraftDoesNotOverwriteOriginal() {
        let store = StampProfilesStore(defaults: defaults)
        store.setLogo("company.png", for: store.selectedID)
        var initialLayout = store.selected.layout
        initialLayout.template = .portrait
        store.setLayout(initialLayout)
        XCTAssertEqual(store.selected.effectiveLogoName, "")
        initialLayout.template = .original
        store.setLayout(initialLayout)
        let draft = StampProfilesStore(draftOf: store)
        draft.setLogo("portrait.png", for: draft.selectedID, template: .portrait)
        draft.setLogo("delivery.png", for: draft.selectedID, template: .deliveryProof)
        var layout = draft.selected.layout
        layout.template = .portrait
        draft.setLayout(layout)
        XCTAssertEqual(draft.selected.effectiveLogoName, "portrait.png")
        XCTAssertEqual(store.selected.effectiveLogoName, "company.png")
        store.applyDraft(draft)
        let restored = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(restored.selected.effectiveLogoName, "portrait.png")
        layout = restored.selected.layout
        layout.template = .deliveryProof
        restored.setLayout(layout)
        XCTAssertEqual(restored.selected.effectiveLogoName, "delivery.png")
        layout.template = .original
        restored.setLayout(layout)
        XCTAssertEqual(restored.selected.effectiveLogoName, "company.png")
    }

    func testConstructionLogosHaveIndependentSlotsAndPersist() {
        let store = StampProfilesStore(defaults: defaults)
        var layout = store.selected.layout
        layout.template = .construction
        store.setLayout(layout)
        for slot in 0..<3 { store.setLogo("logo\(slot).png", for: store.selectedID, template: .construction, slot: slot) }
        let restored = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(restored.selected.effectiveLogoName, "logo0.png")
        XCTAssertEqual(restored.selected.additionalLogoNames, ["logo1.png", "logo2.png"])
        let locked = restored.selected.layout.lockedCaptureLayout()
        XCTAssertNil(locked.templateValues[StampLayout.Template.construction.rawValue]?["_image2"])
    }

    func testMigrationCreatesOneNamedProfileAndRetainsLegacyKeys() {
        defaults.set("PIRESCO", forKey: "native.profile")
        defaults.set("Nota existente", forKey: "native.profile.piresco.note")
        defaults.set("old-logo.png", forKey: "native.profile.piresco.logo")
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(store.profiles.count, 2)
        XCTAssertEqual(store.profiles.first?.name, "Padrão")
        XCTAssertEqual(store.selected.name, "Padrão")
        XCTAssertEqual(store.selected.note, "Nota existente")
        XCTAssertEqual(store.selected.logoName, "old-logo.png")
        XCTAssertEqual(defaults.string(forKey: "native.profile.piresco.logo"), "old-logo.png")
    }

    func testSixProfilesPersistAndSeventhIsRejected() {
        let store = StampProfilesStore(defaults: defaults)
        for _ in 0..<5 { XCTAssertTrue(store.create(named: "Obra")) }
        XCTAssertFalse(store.create(named: "Obra"))
        XCTAssertEqual(store.profiles.count, 6)
        store.rename("Projeto")
        let restored = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(restored.profiles.count, 6)
        XCTAssertEqual(restored.selected.name, "Projeto")
    }

    func testRemovingSelectedProfileKeepsAtLeastOne() {
        let store = StampProfilesStore(defaults: defaults)
        store.removeSelected()
        XCTAssertEqual(store.profiles.count, 1)
        XCTAssertTrue(store.create(named: "Obra"))
        store.removeSelected()
        XCTAssertEqual(store.profiles.count, 1)
        XCTAssertEqual(store.selected.name, "Padrão")
    }

    func testNewPersonalProfileIsSimpleAndExistingProfilesArePreserved() throws {
        let old = StampProfile(name: "JMD Hamoa", note: "Condomínio", logoName: "logo.png")
        defaults.set(try JSONEncoder().encode([old]), forKey: "native.stamp.layoutProfiles.v1")
        defaults.set(old.id.uuidString, forKey: "native.stamp.selectedLayoutProfile.v1")
        let store = StampProfilesStore(defaults: defaults)
        let personal = try XCTUnwrap(store.profiles.first)
        XCTAssertEqual(personal.name, "Padrão")
        XCTAssertEqual(personal.layout.mode, .separate)
        XCTAssertTrue(personal.layout.showsMap)
        XCTAssertTrue(personal.layout.showsInformation)
        XCTAssertFalse(personal.layout.showsLogo)
        XCTAssertGreaterThan(personal.layout.map.y, 0.5)
        XCTAssertLessThan(personal.layout.map.x, 0.5)
        XCTAssertEqual(store.selected, old)
        XCTAssertEqual(StampProfilesStore(defaults: defaults).profiles.count, 2)
    }

    func testPersonalDefaultDoesNotDiscardFiveExistingProfiles() throws {
        let old = (1...5).map { StampProfile(name: "Perfil \($0)") }
        defaults.set(try JSONEncoder().encode(old), forKey: "native.stamp.layoutProfiles.v1")
        defaults.set(old[3].id.uuidString, forKey: "native.stamp.selectedLayoutProfile.v1")
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(store.profiles.count, 6)
        XCTAssertEqual(store.profiles.first?.name, "Padrão")
        XCTAssertEqual(Set(store.profiles.dropFirst().map(\.id)), Set(old.map(\.id)))
        XCTAssertEqual(store.selectedID, old[3].id)
    }

    func testNormalizedPositionIsBoundedAndClampedIntoPhoto() {
        let point = StampPoint(x: -1, y: 2)
        XCTAssertEqual(point, StampPoint(x: 0, y: 1))
        let bounds = CGSize(width: 1000, height: 1500)
        let rect = StampRenderer.positionedRect(size: bounds, element: CGSize(width: 200, height: 200), centre: point, margin: 20)
        XCTAssertEqual(rect.minX, 20)
        XCTAssertEqual(rect.maxY, 1480)
    }

    func testCornerAnchorsStayFixedAsElementsGrowAndRemainInsideMargin() {
        let bounds = CGSize(width: 1000, height: 1500)
        let margin: CGFloat = 25
        for x in [0.0, 1.0] {
            for y in [0.0, 1.0] {
                let point = StampPoint(x: x, y: y)
                let small = StampRenderer.positionedRect(size: bounds, element: CGSize(width: 100, height: 100), centre: point, margin: margin)
                let large = StampRenderer.positionedRect(size: bounds, element: CGSize(width: 3000, height: 3000), centre: point, margin: margin)
                XCTAssertEqual(x == 0 ? small.minX : small.maxX, x == 0 ? large.minX : large.maxX, accuracy: 0.001)
                XCTAssertEqual(y == 0 ? small.minY : small.maxY, y == 0 ? large.minY : large.maxY, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(large.minX, margin)
                XCTAssertGreaterThanOrEqual(large.minY, margin)
                XCTAssertLessThanOrEqual(large.maxX, bounds.width - margin)
                XCTAssertLessThanOrEqual(large.maxY, bounds.height - margin)
            }
        }
    }

    func testMapStylePersistsAndLayoutsWithoutStyleDefaultToHybrid() throws {
        let old = try JSONDecoder().decode(StampLayout.self, from: Data(#"{"mode":"separate"}"#.utf8))
        XCTAssertEqual(old.mapStyle, .hybrid)
        XCTAssertEqual(old.mapSize, 1)
        XCTAssertEqual(old.informationSize, 1)
        XCTAssertEqual(old.logoSize, 1)
        var updated = old
        updated.mapStyle = .satellite
        updated.mapSize = 1.5
        updated.informationSize = 0.8
        updated.logoSize = 1.2
        let restored = try JSONDecoder().decode(StampLayout.self, from: JSONEncoder().encode(updated))
        XCTAssertEqual(restored.mapStyle, .satellite)
        XCTAssertEqual(restored.mapSize, 1.5, accuracy: 0.001)
        XCTAssertEqual(restored.informationSize, 0.8, accuracy: 0.001)
        XCTAssertEqual(restored.logoSize, 1.2, accuracy: 0.001)
        XCTAssertEqual(restored.mode, .separate)
    }

    func testExistingProfilesAdoptHybridOnceAndLaterChoicesPersist() throws {
        var layout = StampLayout()
        layout.mapStyle = .satellite
        layout.templateValues["visit"] = ["_mapStyle": "map", "Título": "Obra"]
        let original = StampProfile(name: "Obra", note: "Preservada", layout: layout)
        let data = try JSONEncoder().encode([original])
        defaults.set(data, forKey: "native.stamp.layoutProfiles.v1")
        defaults.set(true, forKey: "native.stamp.personalDefaultCreated.v1")
        let migrated = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(migrated.selected.layout.mapStyle, .hybrid)
        XCTAssertEqual(migrated.selected.layout.templateValues["visit"]?["_mapStyle"], "hybrid")
        XCTAssertEqual(migrated.selected.layout.templateValues["visit"]?["Título"], "Obra")
        XCTAssertEqual(migrated.selected.note, "Preservada")
        XCTAssertEqual(defaults.data(forKey: "native.stamp.layoutProfiles.v1.beforeHybridMapDefault"), data)
        var changed = migrated.selected.layout
        changed.mapStyle = .map
        migrated.setLayout(changed)
        XCTAssertEqual(StampProfilesStore(defaults: defaults).selected.layout.mapStyle, .map)
    }

    func testStartupCanUseLastProfileOrAFixedProfile() {
        let store = StampProfilesStore(defaults: defaults)
        let first = store.selectedID
        XCTAssertTrue(store.create(named: "Obra"))
        let second = store.selectedID
        store.setStartup(first.uuidString)
        let fixed = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(fixed.selectedID, first)
        fixed.select(second)
        let again = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(again.selectedID, first)
        again.setStartup("last")
        again.select(second)
        let last = StampProfilesStore(defaults: defaults)
        XCTAssertEqual(last.selectedID, second)
    }

    func testDeletingFixedProfileFallsBackToLastSelection() {
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "Obra"))
        store.setStartup(store.selectedID.uuidString)
        store.removeSelected()
        XCTAssertEqual(store.startupSelection, "last")
        XCTAssertEqual(store.profiles.count, 1)
    }
}
