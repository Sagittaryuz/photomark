import Foundation
import XCTest
@testable import Momentra

final class DeferredPhotoLocalStoreTests: XCTestCase {
    func testPublishingSameCaptureTwiceReusesIdenticalBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), store = DeferredPhotoLocalStore(root: root)
        let final = Data([1, 2, 3]), rendered = Data([7, 8, 9])
        let first = try store.publish(id: id, final: final, originalExtension: "heic", rendered: rendered)
        let retry = try DeferredPhotoLocalStore(root: root).publish(id: id, final: final, originalExtension: "heic", rendered: rendered)
        XCTAssertEqual(first.original, retry.original)
        XCTAssertEqual(first.processed, retry.processed)
        XCTAssertEqual(try Data(contentsOf: retry.original), final)
        XCTAssertEqual(try Data(contentsOf: retry.processed), rendered)
    }

    func testExistingDifferentPhotoOrEditIsNeverReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), store = DeferredPhotoLocalStore(root: root)
        let files = try store.publish(id: id, final: Data([1]), originalExtension: "jpg", rendered: Data([2]))
        XCTAssertThrowsError(try store.publish(id: id, final: Data([3]), originalExtension: "jpg", rendered: Data([2])))
        XCTAssertThrowsError(try store.publish(id: id, final: Data([1]), originalExtension: "jpg", rendered: Data([4])))
        XCTAssertThrowsError(try store.publish(id: id, final: Data([1]), originalExtension: "heic", rendered: Data([2])))
        XCTAssertEqual(try Data(contentsOf: files.original), Data([1]))
        XCTAssertEqual(try Data(contentsOf: files.processed), Data([2]))
    }

    func testUnsafeExtensionOrEmptyBytesAreRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DeferredPhotoLocalStore(root: root)
        XCTAssertThrowsError(try store.publish(id: UUID(), final: Data([1]), originalExtension: "../jpg", rendered: Data([2])))
        XCTAssertThrowsError(try store.publish(id: UUID(), final: Data(), originalExtension: "jpg", rendered: Data([2])))
        XCTAssertThrowsError(try store.publish(id: UUID(), final: Data([1]), originalExtension: "jpg", rendered: Data()))
    }

    func testProvisionalCaptureIsReplacedOnlyByItsOwnFinalResult() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), store = DeferredPhotoLocalStore(root: root)
        let preview = Data([7]), result = Data([8, 9])
        let previewURL = try store.publishPreview(id: id, rendered: preview)
        XCTAssertEqual(try Data(contentsOf: previewURL), preview)
        let complete = try store.publish(id: id, final: Data([1, 2]), originalExtension: "heic",
                                         rendered: result, replacingPreview: preview)
        XCTAssertEqual(try Data(contentsOf: complete.processed), result)
        XCTAssertEqual(try Data(contentsOf: complete.original), Data([1, 2]))
        XCTAssertNoThrow(try store.publish(id: id, final: Data([1, 2]), originalExtension: "heic",
                                           rendered: result, replacingPreview: preview))
    }

    func testUserChangedPreviewIsNeverReplacedByFinalResult() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), store = DeferredPhotoLocalStore(root: root), preview = Data([7])
        let url = try store.publishPreview(id: id, rendered: preview)
        try Data([5]).write(to: url, options: .atomic)
        XCTAssertThrowsError(try store.publish(id: id, final: Data([1]), originalExtension: "heic",
                                               rendered: Data([9]), replacingPreview: preview))
        XCTAssertEqual(try Data(contentsOf: url), Data([5]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Originals").appendingPathComponent(id.uuidString + ".heic").path))
    }

#if !os(Windows)
    func testMatchingSymlinkCannotStandInForCapture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), store = DeferredPhotoLocalStore(root: root)
        let processed = root.appendingPathComponent("Processed", isDirectory: true)
        try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("other.jpg")
        try Data([7]).write(to: target)
        try FileManager.default.createSymbolicLink(at: processed.appendingPathComponent(id.uuidString + ".jpg"), withDestinationURL: target)
        XCTAssertThrowsError(try store.publishPreview(id: id, rendered: Data([7])))
        XCTAssertEqual(try Data(contentsOf: target), Data([7]))
    }
#endif
}
