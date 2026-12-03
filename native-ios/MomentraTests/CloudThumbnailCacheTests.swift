import UIKit
import XCTest
@testable import Momentra

final class CloudThumbnailCacheTests: XCTestCase {
    func testNewestCaptureUsesCaptureDateAndPrefersProcessedCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let older = UUID(), newer = UUID()
        let profile = CaptureProfileTag(id: UUID(), name: "Teste")
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let olderFile = try ProcessedFileStore.save(photo, captureID: older, root: root)
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        let pending = originals.appendingPathComponent(newer.uuidString + ".jpg")
        try photo.write(to: pending)
        try PhotoProfileIndex.register(captureID: older, profile: profile, captureDate: Date(timeIntervalSince1970: 100), root: root)
        try PhotoProfileIndex.register(captureID: newer, profile: profile, captureDate: Date(timeIntervalSince1970: 200), root: root)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 300)], ofItemAtPath: olderFile.path)
        XCTAssertEqual(CloudThumbnailCache.latestCapturePreview(root: root)?.file, pending)
        let processed = try ProcessedFileStore.save(photo, captureID: newer, root: root)
        XCTAssertEqual(CloudThumbnailCache.latestCapturePreview(root: root)?.file, processed)
    }
    func testDeletedCapturesAreExcludedFromCameraPreviewEvenWhenCached() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let older = UUID(), deleted = UUID()
        defer {
            CloudThumbnailCache.setHidden(false, captureID: deleted)
            try? FileManager.default.removeItem(at: root)
        }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let oldFile = try ProcessedFileStore.save(photo, captureID: older, root: root)
        let newFile = try ProcessedFileStore.save(photo, captureID: deleted, root: root)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: oldFile.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: newFile.path)
        try CloudThumbnailCache.ensure(root: root, captureID: deleted, source: newFile)
        CloudThumbnailCache.setHidden(true, captureID: deleted)
        XCTAssertEqual(CloudThumbnailCache.latestCapturePreview(root: root)?.file, oldFile)
        CloudThumbnailCache.setHidden(false, captureID: deleted)
        XCTAssertNotEqual(CloudThumbnailCache.latestCapturePreview(root: root)?.file, oldFile)
    }

    func testEarlierLocalDeletionIsExcludedFromCachedPreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).jpegData(withCompressionQuality: 0.8) { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let file = try ProcessedFileStore.save(photo, captureID: id, root: root)
        try CloudThumbnailCache.ensure(root: root, captureID: id, source: file)
        let trashed = root.appendingPathComponent("CaptureTrash/Processed/entry", isDirectory: true)
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: trashed.appendingPathComponent(file.lastPathComponent))
        XCTAssertNil(CloudThumbnailCache.latestCapturePreview(root: root))
    }
    func testLatestPreviewSurvivesCloudOnlyCleanupAndSkipsUnreadableFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let context = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80))
        let photo = context.jpegData(withCompressionQuality: 0.8) { renderer in
            UIColor.blue.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        let processed = try ProcessedFileStore.save(photo, captureID: id, root: root)
        try CloudThumbnailCache.ensure(root: root, captureID: id, source: processed)
        try FileManager.default.removeItem(at: processed)
        let invalid = try ProcessedFileStore.save(Data([0]), root: root)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(30)], ofItemAtPath: invalid.path)
        let selected = try XCTUnwrap(CloudThumbnailCache.latestCapturePreview(root: root))
        XCTAssertEqual(selected.file, root.appendingPathComponent("CloudThumbnails").appendingPathComponent(id.uuidString + ".jpg"))
    }
    func testShareCacheKeepsNewestFullResolutionCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let oldID = UUID(), newID = UUID()
        let old = root.appendingPathComponent("old.jpg"), new = root.appendingPathComponent("new.jpg")
        try Data([1, 2, 3]).write(to: old); try Data([4, 5, 6, 7]).write(to: new)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: new.path)
        try CloudThumbnailCache.cacheShareOriginal(root: root, captureID: newID, source: new)
        try CloudThumbnailCache.cacheShareOriginal(root: root, captureID: oldID, source: old)
        XCTAssertNil(CloudThumbnailCache.shareOriginal(root: root, captureID: oldID))
        let cached = try XCTUnwrap(CloudThumbnailCache.shareOriginal(root: root, captureID: newID))
        XCTAssertEqual(try Data(contentsOf: cached), try Data(contentsOf: new))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }
}
