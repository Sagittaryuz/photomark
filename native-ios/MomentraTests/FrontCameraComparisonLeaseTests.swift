import XCTest
@testable import Momentra

final class FrontCameraComparisonLeaseTests: XCTestCase {
    func testOnlyTheCurrentHolderCanReleaseAndReacquire() throws {
        var lease = FrontCameraComparisonLease()
        let first = try XCTUnwrap(lease.acquire())
        XCTAssertNil(lease.acquire())
        XCTAssertFalse(lease.release(UUID()))
        XCTAssertEqual(lease.token, first)
        XCTAssertTrue(lease.release(first))
        XCTAssertFalse(lease.release(first))
        let second = try XCTUnwrap(lease.acquire())
        XCTAssertNotEqual(second, first)
        XCTAssertFalse(lease.release(first))
        XCTAssertEqual(lease.token, second)
    }
}
