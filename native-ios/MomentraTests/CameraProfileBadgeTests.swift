import SwiftUI
import XCTest
@testable import Momentra

final class CameraProfileBadgeTests: XCTestCase {
    func testBadgeBottomKeepsClearGapAboveCircleAtAllControlSizes() {
        for height in [CGFloat(54), 70, 84] {
            let outerRingTop = (height - CameraProfileBadge.circleDiameter) / 2 - 1
            XCTAssertEqual(outerRingTop - CameraProfileBadge.anchor(in: height), CameraProfileBadge.ringGap)
        }
    }

    @MainActor
    func testProfileNameOnlyChangesWidthWithinTheAvailableSpace() {
        func size(_ name: String, width: CGFloat, organization: Bool = false, automatic: Bool = false) -> CGSize {
            // Let the badge answer a width proposal. An outer maxWidth frame
            // expands to the proposal and measures the wrapper, not the capsule.
            let view = CameraProfileBadge(name: name, organization: organization, automatic: automatic)
            let host = UIHostingController(rootView: view)
            return host.sizeThatFits(in: CGSize(width: width, height: 500))
        }

        let longName = "Equipe de fiscalização e qualidade do Complexo Social"
        for width in [CGFloat(110), 150, 400] {
            for name in ["Pessoal", "JMD Hamoa", longName] {
                for (organization, automatic) in [(false, false), (true, true)] {
                    let badge = size(name, width: width, organization: organization, automatic: automatic)
                    XCTAssertEqual(badge.height, CameraProfileBadge.capsuleHeight, accuracy: 0.5)
                    XCTAssertLessThanOrEqual(badge.width, width)
                }
            }
        }

        XCTAssertGreaterThan(size(longName, width: 400).width, size("Pessoal", width: 400).width)
        XCTAssertEqual(size("JMD Hamoa", width: 150).width,
                       size("JMD Hamoa", width: 150, organization: true, automatic: true).width, accuracy: 0.5)
    }
}
