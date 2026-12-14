import XCTest
@testable import Momentra

final class PhotoResolutionTests: XCTestCase {
    func testMaximumIsAdvertisedAndFitsOutput() {
        typealias Pair = (Int32, Int32)
        let modes: [Pair] = [(4032,3024), (8064,6048), (0,5000), (5712,4284)]
        XCTAssertEqual(PhotoResolution.largest(modes, dimensions: { $0 })?.0, 8064)
        XCTAssertEqual(PhotoResolution.largest(modes, ceiling: (6000,4500), dimensions: { $0 })?.0, 5712)
        XCTAssertEqual(PhotoResolution.largest([modes[0]], dimensions: { $0 })?.1, 3024)
        XCTAssertEqual(PhotoResolution.largest([modes[0], Pair(4896,3672)], dimensions: { $0 })?.0, 4896)
        XCTAssertNil(PhotoResolution.largest(modes, ceiling: (3000,2000), dimensions: { $0 }))
    }
}
