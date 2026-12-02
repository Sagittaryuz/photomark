import XCTest
@testable import Momentra

final class CloudNetworkMonitorTests: XCTestCase {
    func testOnlyARecoveryTriggersAnImmediateRetry() {
        var transition = CloudNetworkTransition()
        XCTAssertFalse(transition.update(.available))
        XCTAssertFalse(transition.update(.available))
        XCTAssertFalse(transition.update(.unavailable))
        XCTAssertFalse(transition.update(.unavailable))
        XCTAssertTrue(transition.update(.available))
        XCTAssertFalse(transition.update(.available))
    }
}
