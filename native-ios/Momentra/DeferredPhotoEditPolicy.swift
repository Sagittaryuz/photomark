import Foundation

/// Only our own already-applied adjustment may be treated as a successful
/// retry. An edit made elsewhere is left untouched.
enum DeferredPhotoEditPolicy {
    static let identifier = "br.com.momentra.deferred-photo-stamp"
    enum Decision: Equatable { case apply, alreadyApplied, conflict }

    static func decision(hasAdjustments: Bool, identifier: String?, version: String?,
                         data: Data?, captureID: UUID) -> Decision {
        if !hasAdjustments {
            return identifier == nil && version == nil && data == nil ? .apply : .conflict
        }
        guard identifier == Self.identifier, version == "1",
              data == Data(captureID.uuidString.utf8) else { return .conflict }
        return .alreadyApplied
    }
}
