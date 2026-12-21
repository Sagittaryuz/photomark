import XCTest
@testable import Momentra

final class BusinessStoragePreferenceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private let firstOrganization = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let secondOrganization = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    override func setUpWithError() throws {
        suiteName = "Photomark.StoragePreferenceTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
    }

    func testExistingBehaviorIsRetainedUntilExplicitChoice() {
        XCTAssertTrue(read("user_A", firstOrganization, fallback: true))
        XCTAssertFalse(read("user_A", firstOrganization, fallback: false))
        XCTAssertTrue(BusinessPhotoLibraryPreference.set(false, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertFalse(read("user_A", firstOrganization, fallback: true))
        XCTAssertTrue(BusinessPhotoLibraryPreference.set(true, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertTrue(read("user_A", firstOrganization, fallback: false))
    }

    func testPreferencesRemainSeparateByPersonAndOrganizationAcrossInstances() throws {
        defaults.set(true, forKey: "native.archive.keepLocal")
        XCTAssertTrue(BusinessPhotoLibraryPreference.set(false, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertFalse(BusinessPhotoLibraryPreference.value(userID: "user_A", organizationID: firstOrganization,
                                                            fallback: true, defaults: reopened))
        XCTAssertTrue(read("user_B", firstOrganization, fallback: true))
        XCTAssertTrue(read("user_A", secondOrganization, fallback: true))
        XCTAssertTrue(defaults.bool(forKey: "native.archive.keepLocal"))
    }

    func testInvalidOwnerCannotStoreAChoice() {
        for invalid in ["", "other.user", "other/user", String(repeating: "x", count: 129)] {
            XCTAssertFalse(BusinessPhotoLibraryPreference.set(false, userID: invalid, organizationID: firstOrganization, defaults: defaults))
            XCTAssertTrue(read(invalid, firstOrganization, fallback: true))
        }
        XCTAssertTrue(read("other", firstOrganization, fallback: true))
    }

    func testCaptureKeepsTheChoiceReadAtShutterTime() {
        let captured = read("user_A", firstOrganization, fallback: true)
        XCTAssertTrue(BusinessPhotoLibraryPreference.set(false, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertTrue(captured)
        XCTAssertFalse(read("user_A", firstOrganization, fallback: true))
    }

    func testProvidersHaveConsistentIdentityOrderAndAssets() {
        XCTAssertEqual(StorageProviderPresentation.providers, [.googleDrive, .oneDrive])
        XCTAssertEqual(StorageProviderPresentation.providers.map(StorageProviderPresentation.title), ["Google Drive", "OneDrive"])
        XCTAssertEqual(StorageProviderPresentation.providers.map(StorageProviderPresentation.asset), ["GoogleDriveMark", "OneDriveMark"])
    }

    func testAppCopyAndPhotosCopyAreIndependentAndAppCopyDefaultsToKeep() {
        XCTAssertTrue(BusinessAppCopyPreference.value(userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertTrue(BusinessAppCopyPreference.set(false, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertFalse(BusinessAppCopyPreference.value(userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertTrue(read("user_A", firstOrganization, fallback: true))
        XCTAssertTrue(BusinessAppCopyPreference.value(userID: "user_B", organizationID: firstOrganization, defaults: defaults))
        XCTAssertTrue(BusinessAppCopyPreference.value(userID: "user_A", organizationID: secondOrganization, defaults: defaults))
        XCTAssertTrue(BusinessAppCopyPreference.value(userID: "invalid/user", organizationID: firstOrganization, defaults: defaults))
    }

    func testCaptureFreezesBothCopiesAndKeepsOriginalIfCloudOnlyIsUnsafe() {
        let normal = BusinessDeviceCapturePolicy.freeze(userID: "user_A", organizationID: firstOrganization,
            keepOriginal: true, personalDestinations: true, personalPhotosFallback: true, defaults: defaults)
        XCTAssertTrue(normal.saveToPhotos)
        XCTAssertNil(normal.keepDeviceCopy)
        XCTAssertTrue(BusinessAppCopyPreference.set(false, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        XCTAssertTrue(BusinessPhotoLibraryPreference.set(false, userID: "user_A", organizationID: firstOrganization, defaults: defaults))
        let cloudOnly = BusinessDeviceCapturePolicy.freeze(userID: "user_A", organizationID: firstOrganization,
            keepOriginal: true, personalDestinations: true, personalPhotosFallback: true, defaults: defaults)
        XCTAssertFalse(cloudOnly.saveToPhotos)
        XCTAssertEqual(cloudOnly.keepDeviceCopy, false)
        XCTAssertEqual(cloudOnly.expectsPersonalQueue, true)
        XCTAssertEqual(cloudOnly.expectsPhotoLibraryCopy, false)
        XCTAssertTrue(normal.saveToPhotos)
        XCTAssertNil(normal.keepDeviceCopy)
        let withoutRaw = BusinessDeviceCapturePolicy.freeze(userID: "user_A", organizationID: firstOrganization,
            keepOriginal: false, personalDestinations: false, personalPhotosFallback: true, defaults: defaults)
        XCTAssertNil(withoutRaw.keepDeviceCopy)
        XCTAssertNil(withoutRaw.expectsPersonalQueue)
        XCTAssertFalse(withoutRaw.saveToPhotos)
    }

    private func read(_ user: String, _ organization: UUID, fallback: Bool) -> Bool {
        BusinessPhotoLibraryPreference.value(userID: user, organizationID: organization, fallback: fallback, defaults: defaults)
    }
}
