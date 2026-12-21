import UIKit
import XCTest
@testable import Momentra

final class LockedCameraArtworkTests: XCTestCase {
    func testLockedExtensionContainsTheSameCameraWordmarkArtwork() throws {
        let extensionURL = Bundle.main.bundleURL.appendingPathComponent(
            "Extensions/MomentraCaptureExtension.appex", isDirectory: true
        )
        let extensionBundle = try XCTUnwrap(Bundle(url: extensionURL))
        let mainArtwork = try XCTUnwrap(UIImage(named: "PhotomarkLoadingReference", in: .main, compatibleWith: nil))
        let lockedArtwork = try XCTUnwrap(UIImage(named: "PhotomarkLoadingReference", in: extensionBundle, compatibleWith: nil))
        XCTAssertEqual(mainArtwork.size, lockedArtwork.size)
        XCTAssertEqual(try XCTUnwrap(mainArtwork.pngData()), try XCTUnwrap(lockedArtwork.pngData()))
    }
}
