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

    func testGridPanConvertsUIKitPointsWithoutSwappingAxesOrSigns() {
        let translation = GalleryPull.translation(CGPoint(x: 92, y: -14))
        XCTAssertEqual(translation, CGSize(width: 92, height: -14))
        XCTAssertTrue(GalleryPull.commits(translation, predicted: translation, toward: .right))
        let reversed = GalleryPull.translation(CGPoint(x: -92, y: 14))
        XCTAssertFalse(GalleryPull.commits(reversed, predicted: reversed, toward: .right))
    }

    func testTrackingProjectionAndReversalUseTheSameAxis() {
        for points: CGFloat in [15, 45, 82, 100, 220, 260, 310, 420] {
            let drag = CGSize(width: points, height: 3)
            XCTAssertEqual(GalleryPull.distance(drag, toward: .right), points)
            XCTAssertEqual(GalleryPull.distance(drag, toward: .up), 0)
            XCTAssertEqual(GalleryPull.distance(drag, toward: .down), 0)
        }
        let short = CGSize(width: 49, height: 1)
        let flick = GalleryPull.projected(short, velocity: CGPoint(x: 700, y: 0), deceleration: 0.99)
        XCTAssertEqual(flick.width, 118.3, accuracy: 0.01)
        XCTAssertEqual(CameraHorizontalSwipe.route(short, startX: 30, width: 393, predicted: flick), .openGallery)
        XCTAssertNil(CameraHorizontalSwipe.route(short, startX: 30, width: 393, predicted: short))
        XCTAssertNil(CameraHorizontalSwipe.route(flick, startX: 30, width: 393, predicted: .zero))
        XCTAssertFalse(GalleryPull.commits(.zero, predicted: flick, toward: .right))
        XCTAssertFalse(GalleryPull.commits(CGSize(width: 24, height: 2), predicted: flick, toward: .right))
        XCTAssertFalse(GalleryPull.commits(CGSize(width: 100, height: 100), predicted: flick, toward: .right))
        XCTAssertFalse(GalleryPull.commits(short, predicted: CGSize(width: 300, height: 300), toward: .right))
        XCTAssertFalse(GalleryPull.commits(short, predicted: CGSize(width: CGFloat.infinity, height: 0), toward: .right))
        XCTAssertEqual(GalleryPull.projected(short, velocity: .zero, deceleration: 1), short)
        XCTAssertNil(CameraHorizontalSwipe.route(flick, startX: -1, width: 393, predicted: flick))
    }

    func testViewerIntentIsExclusiveForPullZoomAndPage() {
        let up = CGSize(width: 2, height: -49)
        let projected = CGSize(width: 3, height: -146)
        XCTAssertTrue(GalleryInformationSwipe.shouldOpen(up, zoomed: false, predicted: projected))
        XCTAssertFalse(GalleryInformationSwipe.shouldOpen(up, zoomed: true, predicted: projected))
        XCTAssertFalse(GalleryInformationSwipe.shouldOpen(projected, zoomed: false, predicted: .zero))
        XCTAssertFalse(GalleryPull.commits(up, predicted: projected, toward: .down, threshold: 55))
        let down = CGSize(width: 5, height: 61)
        XCTAssertTrue(GalleryPull.commits(down, predicted: down, toward: .down, threshold: 55))
        XCTAssertFalse(GalleryInformationSwipe.shouldOpen(down, zoomed: false, predicted: down))
        for x: CGFloat in [-150, 150] {
            for y: CGFloat in [-90, 0, 90] {
                let page = CGSize(width: x, height: y)
                XCTAssertFalse(GalleryInformationSwipe.shouldOpen(page, zoomed: false, predicted: projected))
                XCTAssertFalse(GalleryPull.commits(page, predicted: down, toward: .down, threshold: 55))
            }
        }
    }

    func testModePickerKeepsShortSwipesAndRejectsAnAboutFace() {
        let left = CGSize(width: -10, height: 1)
        let right = CGSize(width: 12, height: 1)
        XCTAssertEqual(CameraModeDrag.target(left, predicted: left, selectedRight: true), false)
        XCTAssertEqual(CameraModeDrag.target(right, predicted: right, selectedRight: false), true)
        XCTAssertNil(CameraModeDrag.target(left, predicted: right, selectedRight: true))
        XCTAssertNil(CameraModeDrag.target(left, predicted: left, selectedRight: false))
        XCTAssertNil(CameraModeDrag.target(CGSize(width: 6, height: 9), predicted: right, selectedRight: false))
        XCTAssertNil(CameraModeDrag.target(CGSize(width: 5, height: 1), predicted: right, selectedRight: false))
    }

    func testZoomKeepsTheTouchedPixelAndClampsAfterRelease() {
        for size in [CGSize(width: 320, height: 460), CGSize(width: 390, height: 650),
                     CGSize(width: 430, height: 760), CGSize(width: 852, height: 393)] {
            let point = CGPoint(x: size.width * 0.3, y: size.height * 0.4)
            let rendered = CGSize(width: size.width * 2, height: size.height * 2)
            let zoom = GalleryFraming.anchored(.zero, factor: 2, at: point, rendered: rendered, viewport: size)
            XCTAssertEqual(size.width / 2 + zoom.width + (point.x - size.width / 2) * 2, point.x, accuracy: 0.001)
            XCTAssertEqual(size.height / 2 + zoom.height + (point.y - size.height / 2) * 2, point.y, accuracy: 0.001)
            let pan = CGSize(width: 10_000, height: -10_000)
            let settled = GalleryFraming.pan(pan, rendered: rendered, viewport: size, resisting: false)
            let live = GalleryFraming.pan(pan, rendered: rendered, viewport: size, resisting: true)
            XCTAssertEqual(settled.width, size.width / 2)
            XCTAssertEqual(settled.height, -size.height / 2)
            XCTAssertGreaterThan(live.width, settled.width)
            XCTAssertLessThan(live.width - settled.width, 48)
            XCTAssertLessThan(live.height, settled.height)
            XCTAssertLessThan(settled.height - live.height, 48)
            XCTAssertEqual(GalleryFraming.pan(zoom, rendered: rendered, viewport: size, resisting: true), zoom)
        }
    }

    func testFilmstripChangesOrderAndOwnerWithoutRereadingDatesOnScroll() {
        struct Photo: Identifiable { let id: String; let date: Date? }
        let photos = (0..<838).map { index in
            Photo(id: "owner-a/\(index)", date: Date(timeIntervalSince1970: Double(837 - index) * 86400))
        }
        var reads = 0
        let timeline = GalleryFilmstripTimeline(photos) { reads += 1; return $0.date }
        XCTAssertEqual(timeline.entries.count, photos.count)
        for index in stride(from: 10, to: 810, by: 4) {
            let row = timeline.entry(for: photos[index].id)
            XCTAssertEqual(row?.date, photos[index].date)
            XCTAssertEqual(row?.itemIndex, index)
            XCTAssertEqual(row?.position, 837 - index)
        }
        XCTAssertEqual(reads, 838)
        XCTAssertFalse(timeline.startsDay(timeline.entries[0]))
        XCTAssertTrue(timeline.startsDay(timeline.entries[1]))
        let other = photos.map { Photo(id: "owner-b/" + $0.id, date: nil) }
        let replacement = GalleryFilmstripTimeline(other, date: { $0.date })
        XCTAssertNil(replacement.entry(for: photos[180].id)?.date)
        XCTAssertTrue(replacement.entries.allSatisfy { $0.id.hasPrefix("owner-b/") })
        XCTAssertEqual(replacement.entries.map(\.itemIndex), Array(0..<838))
        XCTAssertFalse(replacement.startsDay(replacement.entries[1]))
        XCTAssertNil(GalleryFilmstripTimeline([Photo](), date: { $0.date }).entry(for: nil))
    }
}
