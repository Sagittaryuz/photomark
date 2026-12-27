import Foundation
import XCTest
@testable import Momentra

final class DeferredPhotoOnceTests: XCTestCase {
    func testSimultaneousTimeoutAndLibraryCallbackCompleteOnlyOnce() {
        let gate = DeferredPhotoOnce()
        let lock = NSLock()
        var results: [Int] = []
        DispatchQueue.concurrentPerform(iterations: 64) { value in
            gate.run {
                lock.lock()
                results.append(value)
                lock.unlock()
            }
        }
        XCTAssertEqual(results.count, 1)
        gate.run { results.append(99) }
        XCTAssertEqual(results.count, 1)
    }
}
