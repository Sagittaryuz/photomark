import XCTest
import BackgroundTasks
@testable import Momentra

final class CloudBackgroundPolicyTests: XCTestCase {
    func testSchedulingFailuresAreReportedWithoutGuessingTheCause() {
        let domain = BGTaskScheduler.Error.errorDomain
        func status(_ code: BGTaskScheduler.Error.Code) -> CloudBackgroundPolicy.SchedulingStatus {
            CloudBackgroundPolicy.schedulingStatus(error: NSError(domain: domain, code: code.rawValue))
        }
        XCTAssertEqual(CloudBackgroundPolicy.schedulingStatus(error: nil), .scheduled)
        XCTAssertEqual(status(.unavailable), .unavailable)
        XCTAssertEqual(status(.notPermitted), .notPermitted)
        XCTAssertEqual(status(.tooManyPendingTaskRequests), .capacity)
        XCTAssertEqual(CloudBackgroundPolicy.schedulingStatus(error: NSError(domain: "other", code: 1)), .failed)
        XCTAssertEqual(CloudBackgroundPolicy.schedulingStatus(error: NSError(domain: domain, code: 999)), .failed)
    }
    @MainActor func testOnlySanitizedSchedulingStatusPersistsAcrossRestarts() throws {
        let suite = "photomark.tests.background-status." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = CloudBackgroundStatus(defaults: defaults)
        XCTAssertEqual(first.scheduling, .unknown)
        first.update(.unavailable)
        XCTAssertEqual(CloudBackgroundStatus(defaults: defaults).scheduling, .unavailable)
        first.update(.scheduled)
        XCTAssertEqual(CloudBackgroundStatus(defaults: defaults).scheduling, .scheduled)
        let saved = defaults.dictionaryRepresentation()
        XCTAssertEqual(saved["native.cloud.backgroundSchedulingStatus.v1"] as? String, "scheduled")
    }
    func testCancellationRequiresBothQueuesToBeKnownEmpty() {
        XCTAssertTrue(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: true, businessPending: false))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: true))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: nil, businessPending: false))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: nil))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false, deferredPending: true))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false, deferredPending: nil))
        XCTAssertTrue(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false, deferredPending: false))
    }
    func testOnlyActionablePhasesNeedScheduling() {
        XCTAssertFalse(CloudBackgroundPolicy.shouldSchedule([]))
        XCTAssertFalse(CloudBackgroundPolicy.shouldSchedule([.uncertain, .cleaned]))
        XCTAssertTrue(CloudBackgroundPolicy.shouldSchedule([.ready]))
        XCTAssertTrue(CloudBackgroundPolicy.shouldSchedule([.verified]))
        XCTAssertTrue(CloudBackgroundPolicy.shouldSchedule([.cleaning]))
        XCTAssertTrue(CloudBackgroundPolicy.shouldSchedule([.awaitingPhoto]))
    }

    func testBackgroundIdentifiersAreInAppBundle() {
        let identifiers = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertTrue(identifiers?.contains(CloudBackgroundScheduler.identifier) == true)
        XCTAssertTrue(modes?.contains("processing") == true)
    }
}
