import XCTest
@testable import Momentra

final class DeferredPhotoBackgroundPolicyTests: XCTestCase {
    func testDeferredPendingOrUnknownKeepsBackgroundWorkScheduled() {
        XCTAssertTrue(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false, deferredPending: false))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false, deferredPending: true))
        XCTAssertFalse(CloudBackgroundPolicy.mayCancel(personalPending: false, businessPending: false, deferredPending: nil))
    }
}
