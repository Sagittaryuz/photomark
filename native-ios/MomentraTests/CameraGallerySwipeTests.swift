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

    func testStyleCycleUsesDisplayedOrderAndWraps() {
        XCTAssertEqual(PhotoStyleOrder.next(after: MomentraPhotoStyle.vivid.rawValue, in: [.vivid, .mono]), .mono)
        XCTAssertEqual(PhotoStyleOrder.next(after: MomentraPhotoStyle.mono.rawValue, in: [.vivid, .mono]), .vivid)
        XCTAssertEqual(PhotoStyleOrder.next(after: "invalid", in: [.vivid]), .vivid)
        XCTAssertNil(PhotoStyleOrder.next(after: "invalid", in: []))
    }
    func testStyleScrubFollowsFingerAndDoesNotWrap() {
        let styles: [MomentraPhotoStyle] = [.natural, .vivid, .mono]
        XCTAssertEqual(PhotoStyleOrder.scrub(from: MomentraPhotoStyle.vivid.rawValue, distance: -70, in: styles), .mono)
        XCTAssertEqual(PhotoStyleOrder.scrub(from: MomentraPhotoStyle.vivid.rawValue, distance: 60, in: styles), .natural)
        XCTAssertEqual(PhotoStyleOrder.scrub(from: MomentraPhotoStyle.vivid.rawValue, distance: -9, in: styles), .vivid)
        XCTAssertEqual(PhotoStyleOrder.scrub(from: MomentraPhotoStyle.mono.rawValue, distance: -900, in: styles), .mono)
        XCTAssertNil(PhotoStyleOrder.scrub(from: "", distance: .infinity, in: styles))
        XCTAssertNil(PhotoStyleOrder.scrub(from: "", distance: 0, in: []))
    }
}
