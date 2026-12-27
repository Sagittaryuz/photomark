import Foundation
import XCTest
@testable import Momentra

final class DeferredPhotoRecipeTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)
    private let storage = String(repeating: "a", count: 64)
    private let personalID = UUID()

    private func recipe(profile: CaptureProfileTag, plan: CloudDeliveryPlan?, target: BusinessCaptureTarget?,
                        snapshotHash: String? = nil, saveToPhotos: Bool = true) -> DeferredPhotoRecipe {
        DeferredPhotoRecipe(id: UUID(), capturedAt: date, profile: profile, personalProfileID: personalID, archivePlan: plan,
                            businessTarget: target, saveToPhotos: saveToPhotos,
                            aspect: "4:3", style: "Natural", tone: 0, color: 0, palette: 100,
                            stampSnapshotHash: snapshotHash, sessionID: nil)
    }

    func testPersonalDefaultRemainsUnstampedAndPersonalAfterRoundTrip() throws {
        let personal = CaptureProfileTag(id: personalID, name: "Padrão", organizationID: nil, scope: "local")
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: []))
        let original = recipe(profile: personal, plan: plan, target: nil)
        let restored = try DeferredPhotoRecipe.decodeValidated(JSONEncoder().encode(original))
        XCTAssertEqual(restored, original)
        XCTAssertNil(restored.stampSnapshotHash)
        XCTAssertNil(restored.businessTarget)
        XCTAssertEqual(restored.profile.scope, "local")
        let badStamp = recipe(profile: personal, plan: plan, target: nil, snapshotHash: storage)
        XCTAssertThrowsError(try DeferredPhotoRecipe.decodeValidated(JSONEncoder().encode(badStamp)))
    }

    func testOrganizationFreezesOwnerAndBothDestinations() throws {
        let organization = UUID(), owner = "owner-A"
        let profile = CaptureProfileTag(id: organization, name: "JMD Hamoa", organizationID: organization, scope: "organization")
        let target = BusinessCaptureTarget(organizationID: organization, userID: owner, keepsOriginal: true,
                                           provider: .googleDrive, storageIdentity: storage)
        let personalDrive = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "b", count: 64)))
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [personalDrive],
                                                   organizationDedup: .init(organizationID: organization, userID: owner)))
        let original = recipe(profile: profile, plan: plan, target: target, snapshotHash: storage)
        let restored = try DeferredPhotoRecipe.decodeValidated(JSONEncoder().encode(original))
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.businessTarget?.userID, owner)
        XCTAssertEqual(restored.businessTarget?.storageIdentity, storage)
        XCTAssertEqual(restored.archivePlan?.deliveries.first?.destination, personalDrive)
        XCTAssertEqual(restored.stampSnapshotHash, storage)
    }

    func testRejectsCrossProfileAndAmbiguousDestinations() throws {
        let organization = UUID(), another = UUID()
        let business = CaptureProfileTag(id: organization, name: "JMD Hamoa", organizationID: organization, scope: "organization")
        let personal = CaptureProfileTag(id: organization, name: "JMD Hamoa", organizationID: nil, scope: "local")
        let target = BusinessCaptureTarget(organizationID: organization, userID: "owner-A", keepsOriginal: true,
                                           provider: .googleDrive, storageIdentity: storage)
        let wrongOwnerPlan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [],
            organizationDedup: .init(organizationID: organization, userID: "owner-B")))
        let wrongOrganizationPlan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [],
            organizationDedup: .init(organizationID: another, userID: "owner-A")))
        let localPlan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: []))
        for bad in [recipe(profile: personal, plan: localPlan, target: target),
                    recipe(profile: business, plan: wrongOwnerPlan, target: target),
                    recipe(profile: business, plan: wrongOrganizationPlan, target: target),
                    recipe(profile: business, plan: localPlan, target: nil)] {
            XCTAssertThrowsError(try DeferredPhotoRecipe.decodeValidated(JSONEncoder().encode(bad)))
        }
    }

    func testRejectsInvalidRecipeBeforeDelivery() throws {
        let personal = CaptureProfileTag(id: UUID(), name: "Padrão", organizationID: nil, scope: "local")
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: []))
        let malformedStamp = recipe(profile: personal, plan: plan, target: nil, snapshotHash: "not-a-hash")
        XCTAssertThrowsError(try DeferredPhotoRecipe.decodeValidated(JSONEncoder().encode(malformedStamp)))
        XCTAssertThrowsError(try DeferredPhotoRecipe.decodeValidated(Data("{}".utf8)))
    }
}
