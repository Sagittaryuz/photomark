import Foundation

/// Only a business organization can create this scope. The service validates the
/// persistent profile, folder and owner binding again on every private read.
struct BusinessGalleryScope: Hashable {
    let organizationID: String
    let viewerID: String
    let includesPrivate: Bool

    init(organization: BusinessAPIClient.OrganizationSummary, viewerID: String) {
        organizationID = organization.id
        self.viewerID = viewerID
        includesPrivate = !viewerID.isEmpty && organization.role == "owner" &&
            organization.storageProvider == .googleDrive && organization.captureReady == true &&
            organization.ownerArchiveReady == true
    }

    func allowsPrivate(currentUser: String?, author: String?) -> Bool {
        includesPrivate && currentUser == viewerID && (author == nil || author == viewerID)
    }

    struct Key: Hashable {
        let organization: String
        let author: String
        let capture: String
    }

    struct Item: Identifiable {
        enum Source {
            case team(BusinessAPIClient.TeamPhoto)
            case owner(BusinessAPIClient.ArchivePhoto)
        }
        let id: Key
        let createdAt: Int64
        let source: Source
    }

    // Called with the two responses for this organization only. Rebuild from
    // scratch, never insert private items in the catalog or the team cache.
    func items(currentUser: String?, author: String?, team: [BusinessAPIClient.TeamPhoto],
               personalArchive: [BusinessAPIClient.ArchivePhoto]) -> [Item] {
        guard currentUser == viewerID, !viewerID.isEmpty else { return [] }
        var byCapture: [Key: Item] = [:]
        if allowsPrivate(currentUser: currentUser, author: author) {
            for photo in personalArchive {
                let key = Key(organization: organizationID, author: viewerID, capture: photo.id.lowercased())
                byCapture[key] = Item(id: key, createdAt: photo.createdAt, source: .owner(photo))
            }
        }
        // Preserve an existing team record and its normal route if already listed.
        for photo in team where author == nil || author == photo.authorId {
            let key = Key(organization: organizationID, author: photo.authorId, capture: photo.id.lowercased())
            byCapture[key] = Item(id: key, createdAt: photo.createdAt, source: .team(photo))
        }
        return byCapture.values.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            if $0.id.author != $1.id.author { return $0.id.author < $1.id.author }
            return $0.id.capture < $1.id.capture
        }
    }
}
