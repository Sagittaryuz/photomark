import Foundation

/// Filter projection only: no capture, account or destination is changed.
enum GalleryProfileVisibility {
    static func matches(id: UUID, scope: String?, organizationID: UUID? = nil, selectedID: UUID?, selectedScope: String?, requiresKnownScope: Bool) -> Bool {
        guard let selectedID else { return true }
        guard id == selectedID else { return false }
        if selectedScope == "unscoped" { return scope == nil && organizationID == nil }
        if let organizationID {
            guard organizationID == id, scope == nil || scope == "organization" else { return false }
            return selectedScope == nil || selectedScope == "organization"
        }
        return selectedScope == nil || scope == selectedScope || (scope == nil && !requiresKnownScope)
    }

    static func isHistorical(id: UUID, scope: String?, organizationID: UUID?, localIDs: Set<UUID>, personalID: UUID) -> Bool {
        id != personalID && !localIDs.contains(id) && organizationID == nil && (scope == nil || scope == "local")
    }
}
