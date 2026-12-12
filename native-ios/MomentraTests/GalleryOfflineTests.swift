import XCTest
@testable import Momentra

final class GalleryOfflineTests: XCTestCase {
    func testPinnedAcrossRestartScopeAndVerifiedRelease() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GalleryOfflineStore(root: root)
        func key(_ owner: String = "a", _ profile: String = "local", _ source: String = "cloud/drive/a/id", _ rev: String = "1") -> GalleryStorageKey {
            GalleryStorageKey(owner: owner, profile: profile, source: source, version: rev)
        }
        let bytes = Data(repeating: 123, count: 100_000)
        let digest = GalleryOfflineStore.digest(bytes)
        try await store.pin(bytes, key: key())
        try await store.pin(bytes, key: key())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 1)
        let restart = GalleryOfflineStore(root: root)
        for foreign in [key("b"), key("a","organization"), key("a","local","cloud/drive/b/id"),
                        key("a","local","cloud/drive/a/id","2")] {
            let denied = try await restart.read(foreign)
            XCTAssertNil(denied)
        }
        try await restart.release(key(), verified: digest, bytes: bytes.count, confirmed: false)
        do {
            try await restart.release(key(), verified: "invalid", bytes: bytes.count, confirmed: true)
            XCTFail()
        } catch GalleryOfflineStore.Failure.conflict {}
        let restored = try await restart.read(key())
        XCTAssertEqual(restored, bytes)
        let other = root.appendingPathComponent("preserve.jpg")
        try bytes.write(to: other)
        try await restart.release(key(), verified: digest, bytes: bytes.count, confirmed: true)
        try await restart.release(key(), verified: digest, bytes: bytes.count, confirmed: true)
        let removed = try await restart.read(key())
        XCTAssertNil(removed)
        XCTAssertEqual(try Data(contentsOf: other), bytes)
    }

    func testNoSpaceCancelResumeAndPartial() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GalleryOfflineStore(root: root)
        let key = GalleryStorageKey(owner: "a", profile: "local", source: "id", version: "version")
        let data = Data(repeating: 5, count: 200)
        do { try await store.pin(data, key: key, capacity: 42); XCTFail() }
        catch GalleryOfflineStore.Failure.noSpace {}
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await store.pin(data, key: key)
        }
        do { try await task.value; XCTFail() } catch is CancellationError {}
        let before = try await store.read(key)
        XCTAssertNil(before)
        try await store.pin(data, key: key)
        let after = try await store.read(key)
        XCTAssertEqual(after, data)
        var progress = GalleryStorageProgress(total: 838, completed: 55, ignored: 782, failures: 1)
        XCTAssertEqual(progress.processed, 838)
        XCTAssertFalse(progress.complete)
        progress = .init(total: 838, completed: 838)
        XCTAssertTrue(progress.complete)
    }
}
