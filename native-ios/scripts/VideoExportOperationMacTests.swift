import Foundation
import XCTest
@testable import Momentra

private final class FakeVideoExport: VideoExportSessionProtocol, @unchecked Sendable {
    enum Failure: Error { case failed }
    private let lock = NSLock()
    private var completion: (@Sendable () -> Void)?
    private var starts = 0
    private var cancels = 0
    private let startSignal: XCTestExpectation?
    private let cancelSignal: XCTestExpectation?
    private let fails: Bool

    init(startSignal: XCTestExpectation? = nil, cancelSignal: XCTestExpectation? = nil, fails: Bool = false) {
        self.startSignal = startSignal
        self.cancelSignal = cancelSignal
        self.fails = fails
    }

    func start(completion: @escaping @Sendable () -> Void) {
        lock.lock(); starts += 1; self.completion = completion; lock.unlock()
        startSignal?.fulfill()
    }

    func cancel() {
        lock.lock(); cancels += 1; let callback = completion; completion = nil; lock.unlock()
        cancelSignal?.fulfill()
        callback?()
    }

    func finish() {
        lock.lock(); let callback = completion; completion = nil; lock.unlock()
        callback?()
    }

    func checkResult() throws { if fails { throw Failure.failed } }

    var counts: (Int, Int) {
        lock.lock(); defer { lock.unlock() }
        return (starts, cancels)
    }
}

final class VideoExportOperationMacTests: XCTestCase {
    func testCompletionAndFailureAreReported() async throws {
        for fails in [false, true] {
            let started = expectation(description: "export started")
            let session = FakeVideoExport(startSignal: started, fails: fails)
            let work = Task { try await VideoExportOperation.perform(session: session) }
            await fulfillment(of: [started], timeout: 3)
            session.finish()
            do {
                try await work.value
                XCTAssertFalse(fails)
            } catch {
                XCTAssertTrue(fails)
            }
            XCTAssertEqual(session.counts.0, 1)
            XCTAssertEqual(session.counts.1, 0)
        }
    }

    func testCancellationAfterStartCancelsOnceAndUnblocks() async throws {
        let started = expectation(description: "export started")
        let cancelled = expectation(description: "export cancelled")
        let session = FakeVideoExport(startSignal: started, cancelSignal: cancelled)
        let work = Task { try await VideoExportOperation.perform(session: session) }
        await fulfillment(of: [started], timeout: 3)
        work.cancel()
        await fulfillment(of: [cancelled], timeout: 3)
        do { try await work.value; XCTFail("A cancelled export must not report success") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(session.counts.0, 1)
        XCTAssertEqual(session.counts.1, 1)
    }

    func testAlreadyCancelledDoesNotStart() async throws {
        let session = FakeVideoExport()
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await VideoExportOperation.perform(session: session)
        }
        do { try await work.value; XCTFail("A cancelled export must not report success") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(session.counts.0, 0)
        XCTAssertEqual(session.counts.1, 0)
    }
}
