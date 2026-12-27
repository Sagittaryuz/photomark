import Foundation
import XCTest
@testable import Momentra

private actor FixturePhotoLibrary: DeferredPhotoLibrary {
    enum Behavior { case success, rejectedOnce, interruptedAfterReservation }
    var behavior: Behavior = .success
    var creations = 0
    var finalRequests = 0
    var assets: Set<String> = []
    var final = DeferredPhotoRepresentation(bytes: Data([7, 8, 9]), width: 3672, height: 4896, isDegraded: false, sha256: String(repeating: "a", count: 64))

    func setBehavior(_ value: Behavior) { behavior = value }
    func setFinal(_ value: DeferredPhotoRepresentation) { final = value }
    func createAsset(proxy: Data, capturedAt: Date, reserve: @Sendable (String) throws -> Void) async throws -> String {
        creations += 1
        XCTAssertEqual(proxy, Data([1, 2, 3]))
        XCTAssertEqual(capturedAt, Date(timeIntervalSince1970: 100))
        if behavior == .rejectedOnce {
            behavior = .success
            throw DeferredPhotoLibraryFailure.confirmedNoAsset
        }
        try reserve("fixture-asset")
        assets.insert("fixture-asset")
        if behavior == .interruptedAfterReservation {
            behavior = .success
            throw DeferredPhotoLibraryFailure.uncertain
        }
        return "fixture-asset"
    }
    func containsAsset(_ identifier: String) async throws -> Bool { assets.contains(identifier) }
    func finalPhoto(_ identifier: String) async throws -> DeferredPhotoRepresentation? {
        finalRequests += 1
        guard assets.contains(identifier) else { return nil }
        return final
    }
    func creationCount() -> Int { creations }
    func finalRequestCount() -> Int { finalRequests }
}

private actor FixturePhotoSink: DeferredPhotoSink {
    let journal: DeferredPhotoJournal
    init(journal: DeferredPhotoJournal) { self.journal = journal }
    struct Accepted: Equatable {
        let captureID: UUID
        let recipe: Data
        let assetID: String
        let bytes: Data
    }
    var accepted: [Accepted] = []
    var previews = 0
    func preparePreview(captureID: UUID, recipe: Data, proxyURL: URL) async throws {
        XCTAssertEqual(try Data(contentsOf: proxyURL), Data([1, 2, 3]))
        previews += 1
    }
    func deliver(captureID: UUID, recipe: Data, finalURL: URL, assetID: String) async throws {
        accepted.append(try Accepted(captureID: captureID, recipe: recipe, assetID: assetID,
                                     bytes: Data(contentsOf: finalURL)))
        try journal.storeRendered(captureID, bytes: Data([9]))
        try journal.markFinalPublished(captureID)
    }
    func deliveries() -> [Accepted] { accepted }
    func previewCount() -> Int { previews }
}

final class DeferredPhotoCoordinatorTests: XCTestCase {
    private func fixture() throws -> (URL, UUID, DeferredPhotoJournal) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let id = UUID(), journal = DeferredPhotoJournal(root: root)
        try journal.prepare(id: id, recipe: Data("org-A|owner-A|drive-A".utf8), capturedAt: Date(timeIntervalSince1970: 100))
        try journal.storeProxy(id: id, bytes: Data([1, 2, 3]), expectedWidth: 3672, expectedHeight: 4896)
        return (root, id, journal)
    }

    func testProxyCanBeRegisteredBeforeWaitingForAnyFinalImage() async throws {
        let (root, id, journal) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = FixturePhotoLibrary(), sink = FixturePhotoSink(journal: journal)
        let coordinator = DeferredPhotoCoordinator(journal: journal, library: library, sink: sink)
        let registered = try await coordinator.registerOnly(id)
        let finalRequests = await library.finalRequestCount()
        XCTAssertEqual(registered, .pending)
        XCTAssertEqual(finalRequests, 0)
        XCTAssertEqual(try journal.read(id).phase, .awaitingFinal)
        let result = try await coordinator.resume(id)
        XCTAssertEqual(result, .delivered)
    }

    func testFinalPhotoIsDeliveredOnceWithFrozenRecipe() async throws {
        let (root, id, journal) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = FixturePhotoLibrary(), sink = FixturePhotoSink(journal: journal)
        let coordinator = DeferredPhotoCoordinator(journal: journal, library: library, sink: sink)
        let first = try await coordinator.resume(id)
        let second = try await coordinator.resume(id)
        let accepted = await sink.deliveries()
        let creations = await library.creationCount()
        XCTAssertEqual(first, .delivered)
        XCTAssertEqual(second, .delivered)
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(accepted, [.init(captureID: id, recipe: Data("org-A|owner-A|drive-A".utf8),
                                         assetID: "fixture-asset", bytes: Data([7, 8, 9]))])
        XCTAssertEqual(try journal.read(id).phase, .delivered)
    }

    func testConfirmedRegistrationFailureCanRetryWithoutLosingProxy() async throws {
        let (root, id, journal) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = FixturePhotoLibrary(), sink = FixturePhotoSink(journal: journal)
        await library.setBehavior(.rejectedOnce)
        let coordinator = DeferredPhotoCoordinator(journal: journal, library: library, sink: sink)
        do { _ = try await coordinator.resume(id); XCTFail("Expected confirmed registration failure") }
        catch DeferredPhotoLibraryFailure.confirmedNoAsset {}
        XCTAssertEqual(try journal.read(id).phase, .proxyReady)
        XCTAssertEqual(try Data(contentsOf: journal.proxyURL(id)), Data([1, 2, 3]))
        let result = try await coordinator.resume(id)
        let accepted = await sink.deliveries()
        XCTAssertEqual(result, .delivered)
        XCTAssertEqual(accepted.count, 1)
    }

    func testRestartAfterUncertainRegistrationReusesReservedAsset() async throws {
        let (root, id, journal) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = FixturePhotoLibrary(), sink = FixturePhotoSink(journal: journal)
        await library.setBehavior(.interruptedAfterReservation)
        let first = DeferredPhotoCoordinator(journal: journal, library: library, sink: sink)
        do { _ = try await first.resume(id); XCTFail("Expected uncertain registration") }
        catch DeferredPhotoLibraryFailure.uncertain {}
        XCTAssertEqual(try journal.read(id).phase, .registeringAsset)

        let restarted = DeferredPhotoCoordinator(journal: DeferredPhotoJournal(root: root), library: library, sink: sink)
        let result = try await restarted.resume(id)
        let count = await library.creationCount()
        let accepted = await sink.deliveries()
        XCTAssertEqual(result, .delivered)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(accepted.count, 1)
    }

    func testDegradedOrSmallerImageNeverReachesDelivery() async throws {
        let (root, id, journal) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = FixturePhotoLibrary(), sink = FixturePhotoSink(journal: journal)
        await library.setFinal(.init(bytes: Data([4, 5]), width: 3024, height: 4032, isDegraded: true, sha256: String(repeating: "b", count: 64)))
        let coordinator = DeferredPhotoCoordinator(journal: journal, library: library, sink: sink)
        let result = try await coordinator.resume(id)
        let accepted = await sink.deliveries()
        let previewCount = await sink.previewCount()
        XCTAssertEqual(result, .pending)
        XCTAssertTrue(accepted.isEmpty)
        XCTAssertEqual(previewCount, 1)
        XCTAssertEqual(try journal.read(id).phase, .awaitingFinal)
        XCTAssertEqual(try Data(contentsOf: journal.proxyURL(id)), Data([1, 2, 3]))
    }
}
