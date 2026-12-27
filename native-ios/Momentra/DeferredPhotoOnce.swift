import Foundation

/// Arbitrates a PhotoKit callback against timeout or cancellation.
final class DeferredPhotoOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    @discardableResult
    func run(_ action: () -> Void) -> Bool {
        lock.lock()
        guard !finished else { lock.unlock(); return false }
        finished = true
        lock.unlock()
        action()
        return true
    }
}
