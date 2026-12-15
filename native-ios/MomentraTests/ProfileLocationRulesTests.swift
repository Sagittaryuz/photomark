import XCTest
import CoreLocation
@testable import Momentra

@MainActor
final class ProfileLocationRulesTests: XCTestCase {
    func testOrganizationAloneThenEditAndDisable() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let org = StampProfilesStore.Reference(id: UUID(), scope: .organization)
        let local = StampProfilesStore.Reference(id: UUID(), scope: .local)
        var area = ProfileArea(profileID: org.id, name: "A", latitude: 1, longitude: 1, radius: 200, profileScope: org.scope)
        XCTAssertTrue(rules.saveScoped(org, areas: [area], fallback: nil, available: [org, local]))
        area.radius = 300
        XCTAssertTrue(rules.conflicts(for: area, editing: org, available: [org, local]).isEmpty)
        XCTAssertTrue(rules.saveScoped(org, areas: [area], fallback: nil, available: [org, local]))
        XCTAssertEqual(rules.areas, [area])
        var second = ProfileArea(profileID: local.id, name: "B", latitude: 1, longitude: 1, radius: 100, profileScope: local.scope)
        XCTAssertFalse(rules.saveScoped(local, areas: [second], fallback: nil, available: [org, local]))
        second.enabled = false
        XCTAssertTrue(rules.saveScoped(local, areas: [second], fallback: nil, available: [org, local]))
        XCTAssertTrue(rules.conflicts(for: area, editing: org, available: [org, local]).isEmpty)
        XCTAssertTrue(rules.saveScoped(org, areas: [area], fallback: nil, available: [org, local]))
        second.enabled = true
        XCTAssertFalse(rules.saveScoped(local, areas: [second], fallback: nil, available: [org, local]))
    }

    func testUnavailableAreasAreRetainedButCannotShadowActiveOrganization() throws {
        typealias Ref = StampProfilesStore.Reference
        let personal = Ref(id: UUID(), scope: .local)
        let org = Ref(id: UUID(), scope: .organization)
        for old in [Ref(id: UUID(), scope: .local), Ref(id: UUID(), scope: .organization),
                    Ref(id: org.id, scope: .local)] {
            let suite = "ProfileLocationRulesTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let rules = ProfileLocationRules(defaults: defaults)
            let prior = ProfileArea(profileID: old.id, name: "A", latitude: 1, longitude: 1, radius: 200, profileScope: old.scope)
            let area = ProfileArea(profileID: org.id, name: "A", latitude: 1, longitude: 1.0001, radius: 200, profileScope: org.scope)
            XCTAssertTrue(rules.saveScoped(old, areas: [prior], fallback: nil, available: [old, personal]))
            XCTAssertFalse(rules.saveScoped(org, areas: [area], fallback: nil, available: [personal]))
            XCTAssertEqual(rules.conflicts(for: area, editing: org, available: [org, old, personal]), [prior])
            XCTAssertFalse(rules.saveScoped(org, areas: [area], fallback: nil, available: [org, old, personal]))
            XCTAssertTrue(rules.conflicts(for: area, editing: org, available: [org, personal]).isEmpty)
            XCTAssertTrue(rules.saveScoped(org, areas: [area], fallback: nil, available: [org, personal]))
            let reopened = ProfileLocationRules(defaults: defaults)
            XCTAssertEqual(reopened.areas, [prior, area])
            let fix = location(1, 1)
            XCTAssertEqual(reopened.resolveScoped(for: fix, available: [personal, org], current: personal).selection, org)
            XCTAssertFalse(reopened.resolveScoped(for: fix, available: [personal, org, old], current: org).ready)
        }
    }

    func testUnknownOriginCannotBeClaimedAcrossCollision() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let org = StampProfilesStore.Reference(id: UUID(), scope: .organization)
        let local = StampProfilesStore.Reference(id: org.id, scope: .local)
        let prior = ProfileArea(profileID: org.id, name: "A", latitude: 0, longitude: 0, radius: 100)
        XCTAssertTrue(rules.save(org.id, areas: [prior], fallback: nil))
        XCTAssertTrue(rules.conflicts(for: prior, editing: org, available: [org]).isEmpty)
        XCTAssertFalse(rules.saveScoped(org, areas: [prior], fallback: nil, available: [org, local]))
        XCTAssertEqual(rules.areas, [prior])
    }

    func testExplicitScopeRepairsLegacyRuleAndKeepsBothOriginsDistinct() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults), id = UUID()
        let local = StampProfilesStore.Reference(id: id, scope: .local)
        let organization = StampProfilesStore.Reference(id: id, scope: .organization)
        let area = ProfileArea(profileID: id, name: "Obra", latitude: -17.88, longitude: -51.72, radius: 200)
        XCTAssertTrue(rules.save(id, areas: [area], fallback: nil))
        XCTAssertTrue(rules.hasAmbiguousStoredReference(in: [id]))
        XCTAssertFalse(rules.resolveScoped(for: location(-17.88, -51.72), available: [local, organization], current: local).ready)
        let repair = try XCTUnwrap(rules.unresolvedScopes(in: [id]).first)
        rules.assign(.organization, to: repair)
        XCTAssertFalse(rules.hasAmbiguousStoredReference(in: [id]))
        let restored = ProfileLocationRules(defaults: defaults)
        XCTAssertEqual(restored.areas.first?.id, area.id)
        XCTAssertEqual(restored.areas.first?.profileScope, .organization)
        XCTAssertEqual(restored.resolveScoped(for: location(-17.88, -51.72), available: [local, organization], current: local).selection, organization)
        XCTAssertEqual(restored.resolveScoped(for: location(-18, -52), available: [local, organization], current: organization).selection, local)
    }
    func testScopedSavesDoNotDeleteSameUUIDFromOtherOrigin() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults), id = UUID()
        let local = StampProfilesStore.Reference(id: id, scope: .local)
        let organization = StampProfilesStore.Reference(id: id, scope: .organization)
        let localArea = ProfileArea(profileID: id, name: "Casa", latitude: -17, longitude: -51, radius: 100, profileScope: .local)
        let orgArea = ProfileArea(profileID: id, name: "Obra", latitude: -18, longitude: -52, radius: 100, profileScope: .organization)
        XCTAssertTrue(rules.saveScoped(local, areas: [localArea], fallback: local, available: [local, organization]))
        XCTAssertTrue(rules.saveScoped(organization, areas: [orgArea], fallback: local, available: [local, organization]))
        let restored = ProfileLocationRules(defaults: defaults)
        XCTAssertEqual(restored.areas(for: local, ambiguous: true).map(\.id), [localArea.id])
        XCTAssertEqual(restored.areas(for: organization, ambiguous: true).map(\.id), [orgArea.id])
        XCTAssertEqual(restored.fallbackID, id)
        XCTAssertEqual(restored.fallbackScope, .local)
        XCTAssertEqual(restored.resolveScoped(for: location(-18, -52), available: [local, organization], current: local).selection, organization)
    }
    func testLegacyAmbiguousAreaOrFallbackIsDetected() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let areaID = UUID(), fallbackID = UUID(), other = UUID()
        let area = ProfileArea(profileID: areaID, name: "Obra", latitude: -17.88, longitude: -51.72, radius: 200)
        XCTAssertTrue(rules.save(areaID, areas: [area], fallback: fallbackID))
        XCTAssertTrue(rules.hasAmbiguousStoredReference(in: [areaID]))
        XCTAssertTrue(rules.hasAmbiguousStoredReference(in: [fallbackID]))
        XCTAssertFalse(rules.hasAmbiguousStoredReference(in: [other]))
    }
    func testOverlappingAreasFromDifferentProfilesCannotBeSaved() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let first = UUID(), second = UUID()
        let existing = ProfileArea(profileID: first, name: "Um", latitude: -17.88, longitude: -51.72, radius: 200)
        let overlapping = ProfileArea(profileID: second, name: "Dois", latitude: -17.88, longitude: -51.72, radius: 50)
        let sameProfile = ProfileArea(profileID: first, name: "Outro", latitude: -17.88, longitude: -51.72, radius: 50)
        XCTAssertTrue(rules.save(first, areas: [existing], fallback: nil))
        XCTAssertEqual(rules.conflicts(for: overlapping, editing: .init(id: second, scope: .local), available: [.init(id: first, scope: .local), .init(id: second, scope: .local)]).count, 1)
        XCTAssertFalse(rules.save(second, areas: [overlapping], fallback: nil))
        XCTAssertTrue(rules.areas(for: second).isEmpty)
        XCTAssertTrue(rules.save(first, areas: [existing, sameProfile], fallback: nil))
    }
    private func location(_ latitude: Double, _ longitude: Double, accuracy: Double = 5) -> CLLocation {
        CLLocation(coordinate: .init(latitude: latitude, longitude: longitude), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: .now)
    }
    // Exercise the same scoped resolver used by the camera, while retaining
    // the UUID-oriented fixtures that represent legacy stored areas.
    private func resolution(_ rules: ProfileLocationRules, for fix: CLLocation?, available: Set<UUID>, current: UUID)
        -> (ready: Bool, selection: UUID?) {
        let refs = Set(available.map { StampProfilesStore.Reference(id: $0, scope: .local) })
        let result = rules.resolveScoped(for: fix, available: refs, current: .init(id: current, scope: .local))
        return (result.ready, result.selection?.id)
    }
    private func selection(_ rules: ProfileLocationRules, for fix: CLLocation?, available: Set<UUID>, current: UUID) -> UUID? {
        resolution(rules, for: fix, available: available, current: current).selection
    }
    func testMultipleAreasAndFallback() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let personal = UUID(), organization = UUID()
        let a = ProfileArea(profileID: organization, name: "Obra 1", latitude: -17.88, longitude: -51.72, radius: 200)
        let b = ProfileArea(profileID: organization, name: "Obra 2", latitude: -17.90, longitude: -51.74, radius: 150)
        rules.save(organization, areas: [a, b], fallback: personal)
        XCTAssertEqual(rules.areas(for: organization).count, 2)
        XCTAssertEqual(selection(rules, for: location(-17.90, -51.74), available: [personal, organization], current: personal), organization)
        XCTAssertEqual(selection(rules, for: location(-18.00, -51.80), available: [personal, organization], current: organization), personal)
    }
    func testManualSelectionRemainsForSessionAndResetsOnReopen() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let personal = UUID(), work = UUID()
        let area = ProfileArea(profileID: work, name: "Obra", latitude: -17.88, longitude: -51.72, radius: 200)
        rules.save(work, areas: [area], fallback: nil)
        XCTAssertEqual(selection(rules, for: location(-17.88, -51.72), available: [personal, work], current: personal), work)
        XCTAssertTrue(rules.isAutomaticallySelected(.init(id: work, scope: .local)))
        XCTAssertFalse(rules.isAutomaticallySelected(.init(id: personal, scope: .local)))
        rules.manualSelection()
        XCTAssertFalse(rules.isAutomaticallySelected(.init(id: work, scope: .local)))
        XCTAssertNil(selection(rules, for: location(-17.88, -51.72), available: [personal, work], current: personal))
        XCTAssertNil(selection(rules, for: location(-18, -52), available: [personal, work], current: personal))
        XCTAssertNil(selection(rules, for: location(-17.88, -51.72), available: [personal, work], current: personal))
        rules.beginSession()
        XCTAssertEqual(selection(rules, for: location(-17.88, -51.72), available: [personal, work], current: personal), work)
    }
    func testStartupWaitsForFreshCertainLocationAndLoadedProfile() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let personal = UUID(), work = UUID()
        rules.save(work, areas: [.init(profileID: work, name: "Obra", latitude: -17.88, longitude: -51.72, radius: 200)], fallback: personal)
        XCTAssertFalse(rules.isReady(for: nil, available: [personal, work]))
        let stale = CLLocation(coordinate: .init(latitude: -17.88, longitude: -51.72), altitude: 0,
                               horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date(timeIntervalSinceNow: -20))
        XCTAssertFalse(rules.isReady(for: stale, available: [personal, work]))
        let inside = location(-17.88, -51.72)
        XCTAssertFalse(rules.isReady(for: inside, available: [personal]))
        XCTAssertTrue(rules.isReady(for: inside, available: [personal, work]))
        XCTAssertEqual(selection(rules, for: inside, available: [personal, work], current: personal), work)
        rules.manualSelection()
        XCTAssertTrue(rules.isReady(for: nil, available: [personal, work]))
        rules.beginSession()
        XCTAssertFalse(rules.isReady(for: nil, available: [personal, work]))
        XCTAssertEqual(selection(rules, for: inside, available: [personal, work], current: personal), work)
    }
    func testUncertaintyAtBoundaryCannotSelectProfile() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let work = UUID(), personal = UUID()
        rules.save(work, areas: [.init(profileID: work, name: "Obra", latitude: 0, longitude: 0, radius: 200)], fallback: personal)
        let boundary = location(0.0018, 0, accuracy: 30)
        XCTAssertFalse(rules.isReady(for: boundary, available: [personal, work]))
        XCTAssertNil(selection(rules, for: boundary, available: [personal, work], current: personal))
    }
    func testCombinedStartupResolutionUsesRecentFixAndHonorsManualSelection() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let personal = UUID(), work = UUID()
        rules.save(work, areas: [.init(profileID: work, name: "Obra", latitude: 0, longitude: 0, radius: 200)], fallback: personal)
        let recent = CLLocation(coordinate: .init(latitude: 0, longitude: 0), altitude: 0,
                                horizontalAccuracy: 5, verticalAccuracy: 5,
                                timestamp: Date(timeIntervalSinceNow: -7))
        let missing = resolution(rules, for: recent, available: [personal], current: personal)
        XCTAssertFalse(missing.ready)
        XCTAssertNil(missing.selection)
        let result = resolution(rules, for: recent, available: [personal, work], current: personal)
        XCTAssertTrue(result.ready)
        XCTAssertEqual(result.selection, work)
        rules.manualSelection()
        let manual = resolution(rules, for: recent, available: [personal, work], current: personal)
        XCTAssertTrue(manual.ready)
        XCTAssertNil(manual.selection)
    }

    func testLaunchWaitsForMatchingOrganizationAndUsesPersonalOutside() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        typealias Reference = StampProfilesStore.Reference
        let personal = Reference(id: UUID(), scope: .local)
        let work = Reference(id: UUID(), scope: .organization)
        let otherLocal = Reference(id: UUID(), scope: .local)
        let area = ProfileArea(profileID: work.id, name: "Obra", latitude: 0, longitude: 0,
                               radius: 200, profileScope: work.scope)
        XCTAssertTrue(rules.saveScoped(work, areas: [area], fallback: otherLocal, available: [personal, work, otherLocal]))
        var launch = CameraStartupProfileState.waiting
        let fix = location(0, 0)

        let missing = rules.resolveScoped(for: fix, available: [personal], current: personal, outsideAtLaunch: personal)
        launch.acceptResolution(ready: missing.ready)
        XCTAssertFalse(launch.canCapture)
        let inside = rules.resolveScoped(for: fix, available: [personal, work], current: personal, outsideAtLaunch: personal)
        XCTAssertEqual(inside.selection, work)
        launch.acceptResolution(ready: inside.ready)
        XCTAssertTrue(launch.canCapture)

        rules.beginSession()
        launch = .waiting
        let outside = rules.resolveScoped(for: location(1, 1), available: [personal, work], current: work, outsideAtLaunch: personal)
        XCTAssertEqual(outside.selection, personal)
        launch.acceptResolution(ready: outside.ready)
        XCTAssertTrue(launch.canCapture)
    }

    func testFailedLaunchRequiresConfirmationAndIgnoresLateFixUntilNewSession() {
        var launch = CameraStartupProfileState.waiting
        launch.acceptResolution(ready: false)
        XCTAssertFalse(launch.canCapture)
        XCTAssertFalse(launch.confirmPersonal())

        launch.requirePersonalConfirmation()
        launch.acceptResolution(ready: true)
        XCTAssertEqual(launch, .needsPersonalConfirmation)
        XCTAssertFalse(launch.canCapture)
        XCTAssertTrue(launch.confirmPersonal())
        launch.acceptResolution(ready: true)
        XCTAssertEqual(launch, .personalConfirmed)
        XCTAssertTrue(launch.canCapture)

        launch = .waiting
        XCTAssertFalse(launch.canCapture)
        launch.acceptResolution(ready: true)
        launch.requirePersonalConfirmation()
        XCTAssertEqual(launch, .resolved)
    }

    func testInaccuratePositionDoesNotChangeProfile() throws {
        let suite = "ProfileLocationRulesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rules = ProfileLocationRules(defaults: defaults)
        let personal = UUID(), work = UUID()
        rules.save(work, areas: [.init(profileID: work, name: "Obra", latitude: -17.88, longitude: -51.72, radius: 200)], fallback: personal)
        XCTAssertNil(selection(rules, for: location(-17.88, -51.72, accuracy: 150), available: [personal, work], current: personal))
    }
}
