import XCTest
import UIKit
@testable import Momentra

final class CameraGallerySwipeTests: XCTestCase {
    func testHorizontalDirectionsHaveDifferentActions() {
        let width: CGFloat = 400
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: 90, height: 20), startX: 390, width: width))
        XCTAssertEqual(CameraHorizontalSwipe.route(CGSize(width: -90, height: 20), startX: 390, width: width), .openGallery)
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: -90, height: 0), startX: 100, width: width))
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: -81, height: 0), startX: 390, width: width))
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: -100, height: 90), startX: 390, width: width))
        XCTAssertEqual(CameraHorizontalSwipe.progress(CGSize(width: -100, height: 0), startX: 390, width: width), 0.25)
        XCTAssertEqual(CameraHorizontalSwipe.progress(CGSize(width: -100, height: 90), startX: 390, width: width), 0)
        XCTAssertEqual(CameraHorizontalSwipe.progress(CGSize(width: -100, height: 0), startX: 100, width: width), 0)
    }

}
