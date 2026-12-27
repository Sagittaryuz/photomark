import XCTest
@testable import Momentra

final class FrontCameraDeferredReportTests: XCTestCase {
    func testProxyDimensionsAreLabeledAsExpectedRatherThanDeliveredFile() throws {
        let expected = try XCTUnwrap(FrontCameraProbeDimensions(width: 3672, height: 4896))
        let preview = try XCTUnwrap(FrontCameraProbeDimensions(width: 1512, height: 2016))
        let text = FrontCameraDeferredReport.proxy(expected: expected, preview: preview).text
        XCTAssertTrue(text.contains("final previsto=3672x4896"))
        XCTAssertTrue(text.contains("proxy=1512x2016"))
        XCTAssertTrue(text.contains("arquivo final não recebido nem salvo"))
    }

    func testUnknownSizesAndDirectFallbackAreNotPresentedAsSuccessfulHighResolution() {
        XCTAssertNil(FrontCameraProbeDimensions(width: 0, height: 4032))
        XCTAssertNil(FrontCameraProbeDimensions(width: 4032, height: -1))
        XCTAssertTrue(FrontCameraDeferredReport.proxy(expected: nil, preview: nil).text.contains("final previsto=indisponível"))
        XCTAssertTrue(FrontCameraDeferredReport.direct(file: nil).text.contains("sem proxy"))
        XCTAssertTrue(FrontCameraDeferredReport.unsupported.text.contains("não disponível"))
        XCTAssertTrue(FrontCameraDeferredReport.failed.text.contains("não foi possível"))
    }
}
