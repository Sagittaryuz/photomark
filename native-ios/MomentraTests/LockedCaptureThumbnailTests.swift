import XCTest
import UIKit
@testable import Momentra

final class LockedCaptureThumbnailTests: XCTestCase {
    func testSyntheticCaptureProducesBoundedThumbnailWithoutChangingInput() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        let original = data
        let thumbnail = try XCTUnwrap(LockedCaptureThumbnail.make(from: data))
        XCTAssertLessThanOrEqual(thumbnail.size.width, 160)
        XCTAssertLessThanOrEqual(thumbnail.size.height, 160)
        XCTAssertEqual(thumbnail.size.width / thumbnail.size.height, 4.0 / 3.0, accuracy: 0.02)
        XCTAssertEqual(data, original)
    }

    func testMalformedDataCannotProduceAThumbnail() {
        XCTAssertNil(LockedCaptureThumbnail.make(from: Data()))
        XCTAssertNil(LockedCaptureThumbnail.make(from: Data("not an image".utf8)))
        XCTAssertNil(LockedCaptureThumbnail.make(from: Data("not an image".utf8), maximumPixels: 0))
    }
}
