import Foundation
import XCTest
@testable import Momentra

final class DeferredPhotoBindingTests: XCTestCase {
    func testOnlyExpectedProfileAndAssetCanBeBoundOnRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), org = UUID(), date = Date(timeIntervalSince1970: 100)
        let profile = CaptureProfileTag(id: org, name: "Equipe", organizationID: org, scope: "organization")
        let other = CaptureProfileTag(id: UUID(), name: "Pessoal", organizationID: nil, scope: "local")
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: profile, captureDate: date, root: root, location: nil)
        XCTAssertThrowsError(try PhotoProfileIndex.bindLocalReviewed(captureID: id, assetID: "asset-B", profile: other, captureDate: date, root: root))
        XCTAssertThrowsError(try PhotoProfileIndex.bindLocalReviewed(captureID: id, assetID: "asset-B", profile: profile, captureDate: date.addingTimeInterval(1), root: root))
        try PhotoProfileIndex.bindLocalReviewed(captureID: id, assetID: "asset-A", profile: profile, captureDate: date, root: root)
        XCTAssertNoThrow(try PhotoProfileIndex.bindLocalReviewed(captureID: id, assetID: "asset-A", profile: profile, captureDate: date, root: root))
        XCTAssertThrowsError(try PhotoProfileIndex.bindLocalReviewed(captureID: id, assetID: "asset-B", profile: profile, captureDate: date, root: root))
        XCTAssertEqual(try PhotoProfileIndex.verifiedRecord(captureID: id, root: root).localAssetID, "asset-A")
    }
}
