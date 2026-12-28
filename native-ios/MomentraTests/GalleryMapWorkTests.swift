import XCTest
@testable import Momentra

private actor MapTestGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

private actor MapWorkCounter {
    private var active = 0
    private var peak = 0
    func start() { active += 1; peak = max(peak, active) }
    func finish() { active -= 1 }
    func maximum() -> Int { peak }
}

final class GalleryMapWorkTests: XCTestCase {
    func testMapStatusSeparatesFoundPendingFailedAndMissingWithoutDoubleCounting() {
        let result = GalleryMapStatus.counts(all: ["a", "b", "c", "d", "e", "f"],
            located: ["a", "b"], pending: ["b", "c"], failed: ["c", "d"])
        XCTAssertEqual(result.located, 2)
        XCTAssertEqual(result.pending, 1)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.missing, 2)
    }

    func testInformationUsesScopedMapLocationBeforeEmbeddedMetadata() {
        let indexed = GalleryMapRecord(id: "scoped", latitude: -17, longitude: -51)
        let shown = GalleryInformationLocation.resolve(indexed: indexed, latitude: -18, longitude: -52)
        XCTAssertEqual(shown, indexed)
        XCTAssertEqual(GalleryInformationLocation.resolve(indexed: nil, latitude: -18, longitude: -52)?.latitude, -18)
        XCTAssertNil(GalleryInformationLocation.resolve(indexed: nil, latitude: 91, longitude: -52))
        XCTAssertNil(GalleryInformationLocation.resolve(indexed: nil, latitude: nil, longitude: -52))
    }

    @MainActor func testSixAvailablePhotosAppearBeforeSlowArchiveAndCancelledWorkCannotPublish() async throws {
        let gate = MapTestGate()
        var published: [String] = []
        let task = Task {
            await GalleryMapWork.run(count: 789, concurrency: 4, resolve: { index in
                if index >= 6 { await gate.wait() }
                return GalleryMapRecord(id: "\(index)", latitude: -17, longitude: -51)
            }, found: { published.append($0.id) })
        }
        for _ in 0..<100 where published.count < 6 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(Set(published), Set((0..<6).map(String.init)))
        task.cancel()
        await gate.release()
        await task.value
        XCTAssertEqual(published.count, 6)
    }

    @MainActor func testOutstandingLookupsAreBoundedAndAllResultsArrive() async {
        let counter = MapWorkCounter()
        var published = Set<String>()
        await GalleryMapWork.run(count: 36, concurrency: 3, resolve: { index in
            await counter.start()
            try? await Task.sleep(nanoseconds: 3_000_000)
            await counter.finish()
            return GalleryMapRecord(id: "\(index)", latitude: -17, longitude: -51)
        }, found: { published.insert($0.id) })
        let peak = await counter.maximum()
        XCTAssertEqual(published.count, 36)
        XCTAssertLessThanOrEqual(peak, 3)
        XCTAssertGreaterThan(peak, 1)
    }

    @MainActor func testInvalidCoordinatesAreNotPublished() async {
        var published: [String] = []
        await GalleryMapWork.run(count: 3, resolve: { index in
            GalleryMapRecord(id: "\(index)", latitude: index == 0 ? .nan : (index == 1 ? 91 : -17), longitude: -51)
        }, found: { published.append($0.id) })
        XCTAssertEqual(published, ["2"])
    }

    func testCacheIdentitySeparatesProfilesOrganizationsAndAccounts() {
        func key(_ profile: String?, _ scope: String?, _ organization: String?, _ source: String) -> String {
            GalleryMapIdentity.key(capture: "same-capture", profile: profile, scope: scope,
                                   organization: organization, source: source)
        }
        let personal = key("same-profile", "local", nil, "local")
        let corporate = key("same-profile", "organization", "org-a", "local")
        let anotherOrganization = key("same-profile", "organization", "org-b", "local")
        let driveA = key(nil, nil, nil, "google/account-a")
        let driveB = key(nil, nil, nil, "google/account-b")
        XCTAssertEqual(Set([personal, corporate, anotherOrganization, driveA, driveB]).count, 5)
        XCTAssertNotEqual(corporate, key("same-profile", "organization", "org-a", "cloud-copy"))
        let localDisplay = GalleryMapIdentity.displayKey(capture: "same-capture", profile: "org-a", scope: "organization", organization: "org-a", source: "local")
        let cloudDisplay = GalleryMapIdentity.displayKey(capture: "same-capture", profile: "org-a", scope: "organization", organization: "org-a", source: "cloud-copy")
        XCTAssertEqual(localDisplay, cloudDisplay)
        XCTAssertNotEqual(GalleryMapIdentity.displayKey(capture: "same-capture", profile: nil, scope: nil, organization: nil, source: "one"),
                          GalleryMapIdentity.displayKey(capture: "same-capture", profile: nil, scope: nil, organization: nil, source: "two"))
        XCTAssertNotEqual(GalleryMapIdentity.displayKey(capture: "same-capture", profile: "legacy", scope: nil, organization: nil, source: "one"),
                          GalleryMapIdentity.displayKey(capture: "same-capture", profile: "legacy", scope: nil, organization: nil, source: "two"))
    }
}


extension GalleryMapWorkTests {
    func testFramingPrioritizesFilteredPhotosAndRespectsManualMovement() {
        func decide(_ photos: Bool, _ location: Bool, _ force: Bool = false,
                    _ moved: Bool = false, _ searched: Bool = false, _ centered: Bool = false,
                    _ requested: Bool = false) -> GalleryMapFramingPolicy.Action {
            GalleryMapFramingPolicy.action(hasPhotos: photos, hasUserLocation: location, force: force,
                positionedByUser: moved, searched: searched, alreadyCentered: centered, pendingRecenter: requested)
        }
        XCTAssertEqual(decide(true, true, true), .fitPhotos)
        XCTAssertEqual(decide(false, true, true), .centerOnUser)
        XCTAssertEqual(decide(false, false, true), .wait)
        XCTAssertEqual(decide(false, true), .centerOnUser) // even while other metadata loads
        XCTAssertEqual(decide(true, true, false, false, false, true), .fitPhotos)
        XCTAssertEqual(decide(true, true, false, true), .wait)
        XCTAssertEqual(decide(true, true, false, false, true), .wait)
        XCTAssertEqual(decide(true, true, true, true, true), .fitPhotos) // filter changed
        XCTAssertEqual(decide(true, true, false, true, false, true, true), .centerOnUser)
        XCTAssertEqual(decide(true, false, false, true, false, false, true), .wait)
    }
}
