import Foundation
import XCTest
@testable import Momentra

final class PhotomarkLocalizationTests: XCTestCase {
    func testPhotoInformationUsesBrazilianDatesAtTheGivenTimeZone() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 22, minute: 32)))
        let detailed = PhotomarkLocalization.detailedDate(date, timeZone: utc).lowercased()
        XCTAssertTrue(detailed.contains("quinta-feira"))
        XCTAssertTrue(detailed.contains("dezembro"))
        XCTAssertTrue(detailed.contains("22:32"))
        XCTAssertFalse(detailed.contains("december"))
        let abbreviated = PhotomarkLocalization.abbreviatedDate(date, timeZone: utc).lowercased()
        XCTAssertTrue(abbreviated.contains("dez"))
        XCTAssertTrue(abbreviated.contains("2026"))
        XCTAssertTrue(abbreviated.contains("22:32"))
        XCTAssertFalse(abbreviated.contains("dec"))
    }

    func testCameraTermsAndUnitsAreLocalizedWithoutChangingMetadata() {
        let properties: [String: Any] = [
            "PixelWidth": 4032, "PixelHeight": 3024,
            "{Exif}": ["LensModel": "Synthetic front camera 2.715mm f/1.9", "FocalLenIn35mmFilm": 35]
        ]
        let info = GalleryPhotoMetadata(properties: properties, bytes: 2_700_000, format: "JPEG")
        XCTAssertEqual(info.lens, "Synthetic câmera frontal 2,715 mm f/1,9 • 35 mm (equiv. em 35 mm)")
        XCTAssertEqual(info.summary, "12 MP • 4032 × 3024 • 2,7 MB")
        XCTAssertEqual((properties["{Exif}"] as? [String: Any])?["LensModel"] as? String,
                       "Synthetic front camera 2.715mm f/1.9")
        XCTAssertEqual(PhotomarkLocalization.lensDescription("Example rear camera 4.1mm f/2.0"),
                       "Example câmera traseira 4,1 mm f/2,0")
        XCTAssertEqual(PhotomarkLocalization.lensDescription("Modelo desconhecido"), "Modelo desconhecido")
        XCTAssertNil(GalleryPhotoMetadata(properties: [:], bytes: 0, format: nil).lens)
    }
}
