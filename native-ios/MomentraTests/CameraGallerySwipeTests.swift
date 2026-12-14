import XCTest
@testable import Momentra

final class CameraGallerySwipeTests: XCTestCase {
    func testFingerRightSheetFromLeftIncludingButton() {
        for width: CGFloat in [320, 393, 430, 852] {
            let swipe = CGSize(width: 100, height: 5)
            XCTAssertEqual(CameraHorizontalSwipe.entryOffset(width: width, progress: 0), -width)
            XCTAssertEqual(CameraHorizontalSwipe.entryOffset(width: width, progress: 1), 0)
            for start: CGFloat in [0, width / 2] {
                XCTAssertEqual(CameraHorizontalSwipe.route(swipe, startX: start, width: width), .openGallery)
                let progress = CameraHorizontalSwipe.progress(swipe, startX: start, width: width)
                XCTAssertEqual(CameraHorizontalSwipe.entryOffset(width: width, progress: progress), 100 - width, accuracy: 0.001)
            }
            for invalid in [CGSize(width: -100, height: 0), CGSize(width: 81, height: 0), CGSize(width: 100, height: 90)] {
                XCTAssertNil(CameraHorizontalSwipe.route(invalid, startX: width - 10, width: width))
            }
        }
    }

    func testInformationSwipeDoesNotConsumePaginationOrZoomPan() {
        let up = CGSize(width: 12, height: -95)
        XCTAssertTrue(GalleryInformationSwipe.shouldOpen(up, zoomed: false))
        XCTAssertFalse(GalleryInformationSwipe.shouldOpen(up, zoomed: true))
        for drag in [CGSize(width: 0, height: 95), CGSize(width: 0, height: -25),
                     CGSize(width: -100, height: -10), CGSize(width: 100, height: -10),
                     CGSize(width: 85, height: -95)] {
            XCTAssertFalse(GalleryInformationSwipe.shouldOpen(drag, zoomed: false))
        }
    }

    func testFullBleedAndWholePhotoAtDifferentAspects() {
        for screen in [CGSize(width: 393,height: 852), CGSize(width: 852,height: 393), CGSize(width: 320,height: 568)] {
            for image in [CGSize(width: 3024,height: 4032), CGSize(width: 4032,height: 3024),
                          CGSize(width: 2160,height: 3840), CGSize(width: 1000,height: 3000), CGSize(width: 1024,height: 1024)] {
                let fill = GalleryFraming.size(image: image, viewport: screen, entire: false, scale: 1)
                let fit = GalleryFraming.size(image: image, viewport: screen, entire: true, scale: 1)
                XCTAssertGreaterThanOrEqual(fill.width + 0.001, screen.width)
                XCTAssertGreaterThanOrEqual(fill.height + 0.001, screen.height)
                XCTAssertLessThanOrEqual(fit.width, screen.width + 0.001)
                XCTAssertLessThanOrEqual(fit.height, screen.height + 0.001)
                for size in [fill,fit] { XCTAssertEqual(size.width / size.height, image.width / image.height, accuracy: 0.0001) }
                let zoom = GalleryFraming.size(image: image, viewport: screen, entire: false, scale: 4)
                let pan = GalleryFraming.bounded(CGSize(width: 1e6, height: -1e6), rendered: zoom, viewport: screen)
                XCTAssertEqual(pan.width, (zoom.width - screen.width) / 2, accuracy: 0.001)
                XCTAssertEqual(pan.height, -(zoom.height - screen.height) / 2, accuracy: 0.001)
            }
        }
    }
}
