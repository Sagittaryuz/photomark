import Foundation

/// The protected journal, rather than a profile name or bare capture UUID,
/// establishes who may see a team video on this device.
struct BusinessVideoAccess {
    struct Binding {
        let owner: String
        let organization: UUID
    }
    private(set) var bindings: [UUID: Binding] = [:]
    private(set) var unreadable = Set<UUID>()
    private(set) var unavailable = false

    init() {}

    static func read(root: URL) -> Self {
        var result = Self()
        let journal = BusinessArchiveJournal(root: root)
        do {
            for id in try journal.ids() {
                do {
                    let item = try journal.read(id)
                    if item.isVideo { result.bindings[id] = Binding(owner: item.userID, organization: item.organizationID) }
                } catch { result.unreadable.insert(id) }
            }
        } catch { result.unavailable = true }
        return result
    }

    func allows(isVideo: Bool, id: UUID?, profile: CaptureProfileTag?, currentUser: String?,
                verified: Bool, profileUser: String?, organizations: Set<UUID>) -> Bool {
        guard isVideo else { return true }
        guard !unavailable else { return false }
        if let id, unreadable.contains(id) { return false }
        if let id, let binding = bindings[id] {
            return verified && !binding.owner.isEmpty && currentUser == binding.owner && profileUser == binding.owner &&
                organizations.contains(binding.organization) && profile?.scope == "organization" &&
                profile?.id == binding.organization && profile?.organizationID == binding.organization
        }
        return profile?.scope != "organization" && profile?.organizationID == nil
    }
}
