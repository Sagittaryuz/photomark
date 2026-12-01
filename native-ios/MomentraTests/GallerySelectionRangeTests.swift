import XCTest
@testable import Momentra

final class GallerySelectionRangeTests: XCTestCase {
    func testTimelineOrdersDatesAndKeepsEqualDatesStable() {
        let old = Date(timeIntervalSince1970: 100), recent = Date(timeIntervalSince1970: 200)
        XCTAssertEqual(GalleryTimelineOrder.indices(for: [recent, old, recent, nil]), [3, 1, 0, 2])
        XCTAssertTrue(GalleryTimelineOrder.sameDay(old, old))
        XCTAssertTrue(GalleryTimelineOrder.sameDay(nil, nil))
        XCTAssertFalse(GalleryTimelineOrder.sameDay(old, nil))
    }
    func testExternalDragSuppliesEachSelectedPhotoOnlyOnce() {
        struct Item: Identifiable { let id: String }
        let photos = [Item(id: "a"), Item(id: "b"), Item(id: "c")]
        let selected = Set(["a", "c"])
        let dragged = photos.flatMap { GalleryDragSelection.item($0, selected: selected, selecting: true) }
        XCTAssertEqual(dragged.map(\.id), ["a", "c"])
        XCTAssertTrue(GalleryDragSelection.item(photos[0], selected: selected, selecting: false).isEmpty)
    }
    func testDragSelectsContiguousRangeInEitherDirection() {
        let items = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(GallerySelectionRange.applying(items, from: 1, through: 3, initial: ["e"], selecting: true), ["b", "c", "d", "e"])
        XCTAssertEqual(GallerySelectionRange.applying(items, from: 3, through: 1, initial: [], selecting: true), ["b", "c", "d"])
    }

    func testReverseDragRestoresOriginalSelectionAndSupportsDeselect() {
        let items = ["a", "b", "c", "d"]
        XCTAssertEqual(GallerySelectionRange.applying(items, from: 0, through: 1, initial: ["d"], selecting: true), ["a", "b", "d"])
        XCTAssertEqual(GallerySelectionRange.applying(items, from: 1, through: 2, initial: ["a", "b", "c", "d"], selecting: false), ["a", "d"])
        XCTAssertEqual(GallerySelectionRange.applying(items, from: -1, through: 2, initial: ["d"], selecting: true), ["d"])
    }
}
