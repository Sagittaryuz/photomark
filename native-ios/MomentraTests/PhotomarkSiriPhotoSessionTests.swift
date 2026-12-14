import XCTest
@testable import Momentra

@MainActor
final class PhotomarkSiriPhotoSessionTests: XCTestCase {
    func testReplacingAndRevokingGrantPreventsOldPhotoTransfer() throws {
        let session = PhotomarkSiriPhotoSession()
        let first = session.prepare(Data([1, 2]))
        XCTAssertEqual(try session.bytes(for: first.id), Data([1, 2]))

        let second = session.prepare(Data([3, 4]))
        XCTAssertThrowsError(try session.bytes(for: first.id))
        session.revoke(first.id)
        XCTAssertEqual(try session.bytes(for: second.id), Data([3, 4]))

        session.revoke(second.id)
        XCTAssertNil(session.current)
        XCTAssertThrowsError(try session.bytes(for: second.id))
    }
}
