import Foundation
import XCTest
@testable import Momentra

final class DeferredPhotoEditPolicyTests: XCTestCase {
    func testOwnEditCanBeRetriedWithoutApplyingItAgain() {
        let id = UUID()
        XCTAssertEqual(DeferredPhotoEditPolicy.decision(hasAdjustments: true,
            identifier: DeferredPhotoEditPolicy.identifier, version: "1", data: Data(id.uuidString.utf8), captureID: id), .alreadyApplied)
    }

    func testUserOrUnknownEditsAreNotOverwritten() {
        let id = UUID()
        XCTAssertEqual(DeferredPhotoEditPolicy.decision(hasAdjustments: true, identifier: "other.app", version: "1", data: Data(), captureID: id), .conflict)
        XCTAssertEqual(DeferredPhotoEditPolicy.decision(hasAdjustments: true, identifier: DeferredPhotoEditPolicy.identifier,
            version: "1", data: Data(UUID().uuidString.utf8), captureID: id), .conflict)
        XCTAssertEqual(DeferredPhotoEditPolicy.decision(hasAdjustments: true, identifier: nil, version: nil, data: nil, captureID: id), .conflict)
    }

    func testUneditedAssetCanReceiveAStamp() {
        XCTAssertEqual(DeferredPhotoEditPolicy.decision(hasAdjustments: false, identifier: nil,
            version: nil, data: nil, captureID: UUID()), .apply)
    }
}
