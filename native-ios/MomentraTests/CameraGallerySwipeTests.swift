import XCTest
import UIKit
@testable import Momentra

final class CameraGallerySwipeTests: XCTestCase {
    func testHorizontalDirectionsHaveDifferentActions() {
        XCTAssertEqual(CameraHorizontalSwipe.route(CGSize(width: 90, height: 20)), .nextStyle)
        XCTAssertEqual(CameraHorizontalSwipe.route(CGSize(width: -90, height: 20)), .openGallery)
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: 81, height: 0)))
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: -81, height: 0)))
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: 100, height: 90)))
        XCTAssertNil(CameraHorizontalSwipe.route(CGSize(width: -100, height: 90)))
    }

    func testStyleCycleUsesDisplayedOrderAndWraps() {
        XCTAssertEqual(PhotoStyleOrder.next(after: MomentraPhotoStyle.vivid.rawValue, in: [.vivid, .mono]), .mono)
        XCTAssertEqual(PhotoStyleOrder.next(after: MomentraPhotoStyle.mono.rawValue, in: [.vivid, .mono]), .vivid)
        XCTAssertEqual(PhotoStyleOrder.next(after: "invalid", in: [.vivid]), .vivid)
        XCTAssertNil(PhotoStyleOrder.next(after: "invalid", in: []))
    }
}
