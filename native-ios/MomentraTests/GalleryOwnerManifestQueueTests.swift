import XCTest
@testable import Momentra

final class GalleryOwnerManifestQueueTests: XCTestCase {
    @MainActor func testOnlyOverlappingSameCredentialRequestsShareARevalidatedManifest() async throws {
        let queue = GalleryOwnerManifestQueue()
        let key = GalleryOwnerManifestQueue.Key(owner: "owner", organization: "org", credential: "token")
        let otherOwner = GalleryOwnerManifestQueue.Key(owner: "another", organization: "org", credential: "token")
        let otherCredential = GalleryOwnerManifestQueue.Key(owner: "owner", organization: "org", credential: "other-token")
        var requests = 0
        let photos = (0..<783).map { index in
            BusinessAPIClient.ArchivePhoto(id: String(index), fileID: "file-\(index)", bytes: 42,
                                           sha256: String(repeating: "a", count: 64), createdAt: 0)
        }
        func load() async throws -> [BusinessAPIClient.ArchivePhoto] {
            requests += 1
            try await Task.sleep(for: .milliseconds(80))
            return photos
        }
        let jobs = (0..<12).map { _ in Task { try await queue.fetch(key, load: load) } }
        for job in jobs {
            let entries = try await job.value
            XCTAssertEqual(entries.count, 783)
        }
        XCTAssertEqual(requests, 1)
        _ = try await queue.fetch(key, load: load)
        XCTAssertEqual(requests, 2, "A later access rechecks authorization")
        async let first = queue.fetch(key, load: load)
        async let second = queue.fetch(otherOwner, load: load)
        async let third = queue.fetch(otherCredential, load: load)
        _ = try await (first, second, third)
        XCTAssertEqual(requests, 5, "Different owners and credentials cannot share a request")
        print("owner archive: 12 concurrent revalidations, 783 synthetic entries, requests 12 -> 1")
    }

    @MainActor func testDeniedAndCancelledCallsNeverReturnAnOldManifest() async throws {
        let queue = GalleryOwnerManifestQueue()
        let key = GalleryOwnerManifestQueue.Key(owner: "owner", organization: "org", credential: "token")
        let task = Task {
            try await queue.fetch(key) {
                try await Task.sleep(for: .milliseconds(80))
                return []
            }
        }
        try await Task.sleep(for: .milliseconds(10))
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled caller returned data") }
        catch is CancellationError {} catch { XCTFail("Unexpected error") }
        do {
            _ = try await queue.fetch(key) { throw BusinessAPIClient.Failure.unauthorized }
            XCTFail("A revoked membership must not use a completed result")
        } catch BusinessAPIClient.Failure.unauthorized {} catch { XCTFail("Unexpected error") }
    }
}
