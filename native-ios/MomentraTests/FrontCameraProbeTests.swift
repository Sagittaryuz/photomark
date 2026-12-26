#if FRONT_CAMERA_PROBE
import XCTest
@testable import Momentra

final class FrontCameraProbeTests: XCTestCase {
    func testReportContainsOnlyCameraCapabilitiesAndExplainsAbsentFront() {
        let empty = FrontCameraProbeReport(active: nil, alternatives: [])
        XCTAssertTrue(empty.text.contains("Selecione a câmera frontal"))
        XCTAssertFalse(empty.text.contains("GPS"))
        XCTAssertFalse(empty.text.contains("perfil"))
    }

    func testReportIncludesActiveAndAdvertisedFormatsWithoutCaptureData() {
        let active = FrontCameraProbeReport.Active(zoom: 1.5, aspect: "4:3", output: "4032x3024", quality: "qualidade",
                                                   format: "1920x1080; fov=72.0; fotos=4032x3024")
        let report = FrontCameraProbeReport(active: active, alternatives: [
            .init(kind: .wide, formats: ["1920x1080; fov=72.0; fotos=4032x3024"]),
            .init(kind: .ultraWide, formats: ["4032x4032; fov=95.0; fotos=4896x3672"])
        ])
        XCTAssertTrue(report.text.contains("zoom=1.5; proporção=4:3; saída=4032x3024"))
        XCTAssertTrue(report.text.contains("frontal ultra-angular"))
        XCTAssertTrue(report.text.contains("4896x3672"))
        XCTAssertFalse(report.text.contains("latitude"))
        XCTAssertFalse(report.text.contains("arquivo"))
    }

    func testReportsRequestedAndResolvedPhotoDimensionsSeparately() {
        let active = FrontCameraProbeReport.Active(zoom: 1.5, aspect: "4:3", output: "4896x3672", quality: "qualidade", format: "format")
        let capture = FrontCameraProbeReport.Capture(zoom: 1.5, aspect: "4:3", requested: "4896x3672", resolved: "4032x3024")
        let report = FrontCameraProbeReport(active: active, alternatives: [], capture: capture).text
        XCTAssertTrue(report.contains("solicitada=4896x3672"))
        XCTAssertTrue(report.contains("recebida=4032x3024"))
    }
}
#endif
