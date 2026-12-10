import SwiftUI
import XCTest
@testable import Momentra

final class CameraProfileBadgeTests: XCTestCase {
    func testBadgeBottomKeepsSameOverlapWithCircleAtBothControlSizes() {
        for height in [CGFloat(54), 70, 84] {
            let circleTop = (height - CameraProfileBadge.circleDiameter) / 2
            XCTAssertEqual(CameraProfileBadge.anchor(in: height) - circleTop, 1)
        }
    }

    @MainActor
    func testLongProfileNameWrapsRatherThanTruncatingAtCompactWidth() {
        func height(_ name: String, width: CGFloat) -> CGFloat {
            let view = CameraProfileBadge(name: name, organization: false, automatic: false)
                .frame(width: width)
            let host = UIHostingController(rootView: view)
            return host.sizeThatFits(in: CGSize(width: width, height: 500)).height
        }

        let name = "Equipe de fiscalização e qualidade do Complexo Social"
        XCTAssertGreaterThan(height(name, width: 110), height("Pessoal", width: 110) + 8)
        XCTAssertGreaterThan(height(name, width: 110), height(name, width: 400) + 8)
    }
}
