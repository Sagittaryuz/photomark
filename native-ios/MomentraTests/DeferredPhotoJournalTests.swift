import Foundation
import XCTest
@testable import Momentra

final class DeferredPhotoJournalTests: XCTestCase {
    private let fingerprint = String(repeating: "a", count: 64)
    func testPendingInventoryAndDirectCaptureCleanupAreConservative() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = DeferredPhotoJournal(root: root)
        XCTAssertEqual(try journal.ids(), [])
        let directID = UUID(), deferredID = UUID()
        let date = Date(timeIntervalSince1970: 100)
        try journal.prepare(id: directID, recipe: Data("direct".utf8), capturedAt: date)
        try journal.prepare(id: deferredID, recipe: Data("deferred".utf8), capturedAt: date)
        try journal.storeProxy(id: deferredID, bytes: Data([1]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertEqual(Set(try journal.ids()), Set([directID, deferredID]))
        XCTAssertThrowsError(try journal.discardUncaptured(deferredID))
        try journal.discardUncaptured(directID)
        XCTAssertEqual(try journal.ids(), [deferredID])
        XCTAssertEqual(try Data(contentsOf: journal.proxyURL(deferredID)), Data([1]))
    }

    func testPendingOrUnreadableCaptureProtectsLocalFilesFromCleanup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = DeferredPhotoJournal(root: root), id = UUID()
        XCTAssertFalse(journal.protectsFromCleanup(id))
        try journal.prepare(id: id, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(journal.protectsFromCleanup(id))
        let metadata = root.appendingPathComponent("DeferredPhotoPending").appendingPathComponent(id.uuidString + ".json")
        try Data("invalid".utf8).write(to: metadata, options: .atomic)
        XCTAssertTrue(journal.protectsFromCleanup(id))
    }

    func testRenderedResultIsDurableAndCannotBeReplacedOnRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: id, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        XCTAssertThrowsError(try journal.storeRendered(id, bytes: Data([9])))
        try journal.storeProxy(id: id, bytes: Data([1]), expectedWidth: 3672, expectedHeight: 4896)
        try journal.storePreview(id, bytes: Data([3]))
        XCTAssertNoThrow(try journal.storePreview(id, bytes: Data([3])))
        XCTAssertThrowsError(try journal.storePreview(id, bytes: Data([4])))
        XCTAssertTrue(try journal.beginAssetRegistration(id))
        try journal.reserveAsset(id, identifier: "asset-A")
        try journal.confirmAsset(id, identifier: "asset-A")
        try journal.recordFinal(id, identifier: "asset-A", bytes: Data([2]), width: 3672, height: 4896, isDegraded: false, sha256: fingerprint)
        try journal.storeRendered(id, bytes: Data([9, 8, 7]))
        let reopened = DeferredPhotoJournal(root: root)
        XCTAssertEqual(try Data(contentsOf: reopened.previewURL(id)), Data([3]))
        XCTAssertEqual(try Data(contentsOf: reopened.renderedURL(id)), Data([9, 8, 7]))
        XCTAssertNoThrow(try reopened.storeRendered(id, bytes: Data([9, 8, 7])))
        XCTAssertThrowsError(try reopened.storeRendered(id, bytes: Data([6])))
        XCTAssertEqual(try Data(contentsOf: reopened.renderedURL(id)), Data([9, 8, 7]))
    }

    func testUncertainLibraryEditIsNotStartedTwice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: id, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        try journal.storeProxy(id: id, bytes: Data([1]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(id))
        try journal.reserveAsset(id, identifier: "asset-A")
        try journal.confirmAsset(id, identifier: "asset-A")
        try journal.recordFinal(id, identifier: "asset-A", bytes: Data([2]), width: 3672, height: 4896, isDegraded: false, sha256: fingerprint)
        XCTAssertTrue(try journal.beginLibraryEdit(id))
        let reopened = DeferredPhotoJournal(root: root)
        XCTAssertFalse(try reopened.beginLibraryEdit(id))
        try reopened.recordLibraryEditFailure(id)
        XCTAssertTrue(try reopened.beginLibraryEdit(id))
        try reopened.confirmLibraryEdit(id)
        XCTAssertFalse(try reopened.beginLibraryEdit(id))
        XCTAssertEqual(try reopened.read(id).libraryEdit, .confirmed)
        XCTAssertThrowsError(try reopened.recordLibraryEditFailure(id))
    }

    func testRejectedLibraryEditDoesNotPromptAgainAfterRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: id, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        try journal.storeProxy(id: id, bytes: Data([1]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(id))
        try journal.reserveAsset(id, identifier: "asset-A")
        try journal.confirmAsset(id, identifier: "asset-A")
        try journal.recordFinal(id, identifier: "asset-A", bytes: Data([2]), width: 3672, height: 4896, isDegraded: false, sha256: fingerprint)
        XCTAssertTrue(try journal.beginLibraryEdit(id))
        try journal.recordLibraryEditRejection(id)
        let reopened = DeferredPhotoJournal(root: root)
        XCTAssertEqual(try reopened.read(id).libraryEdit, .rejected)
        XCTAssertFalse(try reopened.beginLibraryEdit(id))
        XCTAssertTrue(reopened.protectsFromCleanup(id))
    }

    func testTemporaryCopiesArePrunedOnlyAfterMatchingPublishedFilesExist() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), journal = DeferredPhotoJournal(root: root)
        let final = Data([1, 2]), rendered = Data([3, 4])
        try journal.prepare(id: id, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        try journal.storeProxy(id: id, bytes: Data([8]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(id))
        try journal.reserveAsset(id, identifier: "asset-A")
        try journal.confirmAsset(id, identifier: "asset-A")
        try journal.recordFinal(id, identifier: "asset-A", bytes: final, width: 3672, height: 4896, isDegraded: false, sha256: fingerprint)
        try journal.storeRendered(id, bytes: rendered)
        try journal.markFinalPublished(id)
        try journal.markDelivered(id)
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        let processed = root.appendingPathComponent("Processed", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
        let original = originals.appendingPathComponent(id.uuidString + ".heic")
        let stamped = processed.appendingPathComponent(id.uuidString + ".jpg")
        try final.write(to: original)
        try Data([9]).write(to: stamped)
        XCTAssertThrowsError(try journal.pruneDeliveredDuplicates(id, original: original, processed: stamped))
        XCTAssertEqual(try journal.read(id).phase, .delivered)
        try rendered.write(to: stamped, options: .atomic)
        try journal.pruneDeliveredDuplicates(id, original: original, processed: stamped)
        XCTAssertEqual(try Data(contentsOf: original), final)
        XCTAssertEqual(try Data(contentsOf: stamped), rendered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.finalURL(id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.renderedURL(id).path))
        XCTAssertFalse(try journal.ids().contains(id))
    }

    func testCaptureRecipePersistsAndRejectsAnotherIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let captureID = UUID()
        let recipe = Data("organization-A|owner-A|drive-A".utf8)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let journal = DeferredPhotoJournal(root: root)

        try journal.prepare(id: captureID, recipe: recipe, capturedAt: date)
        let reopened = try DeferredPhotoJournal(root: root).read(captureID)
        XCTAssertEqual(reopened.recipe, recipe)
        XCTAssertEqual(reopened.capturedAt, date)
        XCTAssertEqual(reopened.phase, .awaitingProxy)
        XCTAssertNoThrow(try journal.prepare(id: captureID, recipe: recipe, capturedAt: date))
        XCTAssertThrowsError(try journal.prepare(id: captureID, recipe: Data("organization-B|owner-B|drive-B".utf8), capturedAt: date))
        XCTAssertThrowsError(try journal.prepare(id: captureID, recipe: recipe, capturedAt: date.addingTimeInterval(1)))
        XCTAssertEqual(try journal.read(captureID).recipe, recipe)
    }

    func testInterruptedPhotosRegistrationIsNotStartedTwice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let captureID = UUID()
        let journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: captureID, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(journal.isFinalPending(captureID))
        try journal.storeProxy(id: captureID, bytes: Data([1, 2, 3]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(captureID))

        let reopened = DeferredPhotoJournal(root: root)
        XCTAssertFalse(try reopened.beginAssetRegistration(captureID))
        try reopened.reserveAsset(captureID, identifier: "asset-A")
        XCTAssertNoThrow(try reopened.reserveAsset(captureID, identifier: "asset-A"))
        XCTAssertThrowsError(try reopened.reserveAsset(captureID, identifier: "asset-B"))
        try reopened.confirmAsset(captureID, identifier: "asset-A")
        let result = try DeferredPhotoJournal(root: root).read(captureID)
        XCTAssertEqual(result.phase, .awaitingFinal)
        XCTAssertEqual(result.assetIdentifier, "asset-A")
        XCTAssertFalse(try reopened.beginAssetRegistration(captureID))
    }

    func testProxyOrWrongAssetCannotBecomeFinalPhoto() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let captureID = UUID()
        let journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: captureID, recipe: Data("personal-owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        try journal.storeProxy(id: captureID, bytes: Data([1, 2, 3]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(captureID))
        try journal.reserveAsset(captureID, identifier: "asset-A")
        try journal.confirmAsset(captureID, identifier: "asset-A")

        XCTAssertThrowsError(try journal.recordFinal(captureID, identifier: "asset-A", bytes: Data([4]),
                                                      width: 3024, height: 4032, isDegraded: false, sha256: fingerprint))
        XCTAssertThrowsError(try journal.recordFinal(captureID, identifier: "asset-B", bytes: Data([4]),
                                                      width: 3672, height: 4896, isDegraded: false, sha256: fingerprint))
        XCTAssertThrowsError(try journal.recordFinal(captureID, identifier: "asset-A", bytes: Data([4]),
                                                      width: 3672, height: 4896, isDegraded: true, sha256: fingerprint))
        XCTAssertEqual(try journal.read(captureID).phase, .awaitingFinal)
        XCTAssertEqual(try Data(contentsOf: journal.proxyURL(captureID)), Data([1, 2, 3]))

        let final = Data([7, 8, 9, 10])
        try journal.recordFinal(captureID, identifier: "asset-A", bytes: final,
                                width: 4896, height: 3672, isDegraded: false, sha256: fingerprint)
        let reopened = DeferredPhotoJournal(root: root)
        XCTAssertEqual(try reopened.read(captureID).phase, .ready)
        XCTAssertEqual(try reopened.read(captureID).finalSHA256, fingerprint)
        XCTAssertThrowsError(try reopened.recordFinal(captureID, identifier: "asset-A", bytes: final,
            width: 4896, height: 3672, isDegraded: false, sha256: String(repeating: "b", count: 64)))
        XCTAssertEqual(try Data(contentsOf: reopened.finalURL(captureID)), final)
        XCTAssertEqual(try Data(contentsOf: reopened.proxyURL(captureID)), Data([1, 2, 3]))
    }

    func testOnlyConfirmedFailureAllowsARegistrationRetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let captureID = UUID()
        let journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: captureID, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        try journal.storeProxy(id: captureID, bytes: Data([1, 2, 3]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(captureID))
        try journal.reserveAsset(captureID, identifier: "asset-A")
        XCTAssertFalse(try DeferredPhotoJournal(root: root).beginAssetRegistration(captureID))
        try journal.recordRegistrationFailure(captureID, identifier: "asset-A")
        XCTAssertEqual(try journal.read(captureID).phase, .proxyReady)
        XCTAssertTrue(try journal.beginAssetRegistration(captureID))
        try journal.reserveAsset(captureID, identifier: "asset-B")
        try journal.confirmAsset(captureID, identifier: "asset-B")
        XCTAssertThrowsError(try journal.recordRegistrationFailure(captureID, identifier: "asset-B"))
        XCTAssertEqual(try Data(contentsOf: journal.proxyURL(captureID)), Data([1, 2, 3]))
    }

    func testCompletionRequiresActualFinalFileAndSurvivesRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let captureID = UUID()
        let journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: captureID, recipe: Data("owner-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        XCTAssertThrowsError(try journal.markDelivered(captureID))
        try journal.storeProxy(id: captureID, bytes: Data([1, 2, 3]), expectedWidth: 3672, expectedHeight: 4896)
        XCTAssertTrue(try journal.beginAssetRegistration(captureID))
        try journal.reserveAsset(captureID, identifier: "asset-A")
        try journal.confirmAsset(captureID, identifier: "asset-A")
        XCTAssertThrowsError(try journal.markDelivered(captureID))
        try journal.recordFinal(captureID, identifier: "asset-A", bytes: Data([7, 8, 9]),
                                width: 3672, height: 4896, isDegraded: false, sha256: fingerprint)
        XCTAssertTrue(journal.isFinalPending(captureID))
        XCTAssertThrowsError(try journal.markFinalPublished(captureID))
        try journal.storeRendered(captureID, bytes: Data([5]))
        try journal.markFinalPublished(captureID)
        XCTAssertFalse(journal.isFinalPending(captureID))
        try journal.markDelivered(captureID)
        let reopened = DeferredPhotoJournal(root: root)
        XCTAssertEqual(try reopened.read(captureID).phase, .delivered)
        XCTAssertNoThrow(try reopened.markDelivered(captureID))
        XCTAssertFalse(reopened.protectsFromCleanup(captureID))
        XCTAssertEqual(try Data(contentsOf: reopened.finalURL(captureID)), Data([7, 8, 9]))
    }
}
