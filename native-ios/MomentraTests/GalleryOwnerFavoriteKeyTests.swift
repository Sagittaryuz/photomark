import XCTest
@testable import Momentra

final class GalleryOwnerFavoriteKeyTests: XCTestCase {
    func testFavoriteIdentityIsStableAndIsolatedByOwnerOrganizationAndExactFile() {
        func key(_ owner: String = "owner", _ org: String = "org", _ file: String = "file", _ business: Bool = false) -> String {
            GalleryOwnerFavoriteKey.make(owner: owner, organization: org, capture: "capture", file: file,
                                         digest: String(repeating: "a", count: 64), bytes: 10, business: business)
        }
        XCTAssertEqual(key(), key("owner", "ORG"))
        XCTAssertEqual(Set([key(), key("other"), key("owner", "other"), key("owner", "org", "other"),
                            key("owner", "org", "file", true)]).count, 5)
        XCTAssertFalse(key("example-private-user").contains("example-private-user"))
    }
}
