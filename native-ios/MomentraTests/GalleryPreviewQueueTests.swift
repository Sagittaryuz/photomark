import XCTest
@testable import Momentra

final class GalleryPreviewQueueTests: XCTestCase {
    func testPersistentArchiveKeepsDownloadedBytesWhenFull() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = ["owner", "org", "capture", "revision"]
        let other = ["different-owner", "org", "capture", "revision"]
        let data = Data([1, 2, 3])
        let store = GalleryOriginalStore(directory: root, byteLimit: 80, countLimit: 1, keepsExisting: true)
        let saved = await store.save(data, fields: first)
        let rejected = await store.save(Data([4, 5, 6]), fields: other)
        XCTAssertTrue(saved)
        XCTAssertFalse(rejected)
        let usage = await store.usage()
        XCTAssertEqual(usage.count, 1)
        XCTAssertEqual(usage.bytes, 67)
        let reopened = GalleryOriginalStore(directory: root, byteLimit: 80, countLimit: 1, keepsExisting: true)
        let retained = await reopened.read(first)
        let isolated = await reopened.read(other)
        let otherRevision = await reopened.read(["owner", "org", "capture", "different-revision"])
        XCTAssertEqual(retained, data)
        XCTAssertNil(otherRevision)
        XCTAssertNil(isolated)
    }

    private func key(_ i: Int, _ thumb: Bool = true, owner: String = "a", org: String = "j", revision: String = "1") -> GalleryPreviewQueue.Key {
        .init(owner: owner, organization: org, capture: String(i), file: "file\(i)",
              digest: revision, bytes: 262144, thumbnail: thumb)
    }

    @MainActor func testSlowGridAndFullBytesAfterRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = GalleryPreviewQueue(burst: 1000)
        let store = GalleryOriginalStore(directory: root)
        var active = 0, peak = 0, thumbnails = 0, originals = 0, transferred = 0
        var tasks: [Task<Data, Error>] = []
        for i in 0..<838 {
            let item = key(i)
            tasks.append(Task {
                try await queue.fetch(item, priority: i < 30 ? .visible : (i < 54 ? .near : .idle)) {
                    active += 1
                    peak = max(peak, active)
                    defer { active -= 1 }
                    try await Task.sleep(for: .milliseconds(i < 30 ? 150 : 5))
                    thumbnails += 1
                    return Data(repeating: 1, count: 2048)
                }
            })
        }
        for task in tasks { _ = try await task.value }
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(thumbnails, 838)
        XCTAssertEqual(originals, 0)
        XCTAssertEqual(transferred, 0)
        let hit = queue.cached(key(837))
        XCTAssertEqual(hit?.count, 2048)
        XCTAssertNil(queue.cached(key(0)))
        XCTAssertNil(queue.cached(key(837, owner: "b")))
        XCTAssertNil(queue.cached(key(837, org: "other")))
        XCTAssertNil(queue.cached(key(837, revision: "2")))
        let full = key(837, false)
        XCTAssertNil(queue.cached(full))
        func open(_ disk: GalleryOriginalStore) async throws -> Data {
            try await queue.fetch(full, priority: .original) {
                if let valid = await disk.read(full.originalFields, bytes: full.bytes) { return valid }
                try await Task.sleep(for: .milliseconds(220))
                let data = Data(repeating: 42, count: full.bytes)
                originals += 1
                transferred += data.count
                await disk.save(data, fields: full.originalFields)
                return data
            }
        }
        let first = try await open(store)
        let second = try await open(store)
        let restarted = try await open(GalleryOriginalStore(directory: root))
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, restarted)
        XCTAssertEqual(originals, 1)
        XCTAssertEqual(transferred, 262144)
        for foreign in [key(837, false, owner: "b"), key(837, false, org: "k"), key(837, false, revision: "2")] {
            let miss = await store.read(foreign.originalFields)
            XCTAssertNil(miss)
        }
        let wrong = await store.read(full.originalFields, expectedSHA: "invalid")
        XCTAssertNil(wrong)
        let small = GalleryOriginalStore(directory: root, byteLimit: 400000, countLimit: 1)
        await small.save(first, fields: key(2, false).originalFields)
        let remaining = await small.trim(clear: false)
        XCTAssertEqual(remaining, first.count + 64)
        let cleared = await small.trim(clear: true)
        XCTAssertEqual(cleared, 0)
        print("grid=838 thumbBytes=\(thumbnails * 2048) peak=\(peak) before=0/0 opens=3 full=\(originals)/\(transferred) diskHits=2")
    }

    @MainActor func testCancelCoalesceTransientFailureAndPriority() async throws {
        let queue = GalleryPreviewQueue(burst: 3, interval: .milliseconds(250))
        var order: [Int] = []
        func work(_ i: Int, _ priority: GalleryPreviewQueue.Priority) -> Task<Data, Error> {
            Task {
                try await queue.fetch(key(i), priority: priority) {
                    order.append(i)
                    try await Task.sleep(for: .milliseconds(80))
                    return Data([1])
                }
            }
        }
        let a = work(1, .visible), b = work(2, .visible), c = work(3, .visible)
        try await Task.sleep(for: .milliseconds(20))
        let duplicate = work(1, .visible), idle = work(4, .idle)
        let near = work(5, .near), visible = work(6, .visible), cancelled = work(7, .near)
        try await Task.sleep(for: .milliseconds(15))
        cancelled.cancel()
        a.cancel()
        for item in [duplicate, b, c, idle, near, visible] { _ = try await item.value }
        XCTAssertEqual(Array(order.suffix(3)), [6,5,4])
        XCTAssertEqual(order.filter { $0 == 1 }.count, 1)
        XCTAssertFalse(order.contains(7))
        let started = expectation(description: "stale request started")
        let finished = expectation(description: "late request returned")
        var releaseLoader: CheckedContinuation<Void, Never>?
        let stale = Task {
            try await queue.fetch(key(8), priority: .visible) {
                started.fulfill()
                await withCheckedContinuation { releaseLoader = $0 }
                finished.fulfill()
                return Data([1])
            }
        }
        await fulfillment(of: [started], timeout: 4)
        stale.cancel()
        do { _ = try await stale.value; XCTFail("A cancelled request must not return a value") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        guard let releaseLoader else { XCTFail("The loader did not start"); return }
        releaseLoader.resume()
        await fulfillment(of: [finished], timeout: 4)
        XCTAssertNil(queue.cached(key(8)))
        do {
            _ = try await queue.fetch(key(10), priority: .visible) { throw URLError(.resourceUnavailable) }
            XCTFail()
        } catch { XCTAssertEqual((error as? URLError)?.code, .resourceUnavailable) }
        XCTAssertNil(queue.cached(key(10)))
        let next = try await queue.fetch(key(10), priority: .visible) { Data([2]) }
        XCTAssertEqual(next, Data([2]))
    }
}
