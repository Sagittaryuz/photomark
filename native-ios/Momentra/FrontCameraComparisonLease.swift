import Foundation

// Owned by CameraService's serial queue. Only the holder may release a lease.
struct FrontCameraComparisonLease {
    private(set) var token: UUID?

    mutating func acquire() -> UUID? {
        guard token == nil else { return nil }
        let next = UUID()
        token = next
        return next
    }

    @discardableResult
    mutating func release(_ holder: UUID) -> Bool {
        guard token == holder else { return false }
        token = nil
        return true
    }
}
