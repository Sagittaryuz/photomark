import Foundation
import Combine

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

/// Controls may use a recent server response, but an operation that writes
/// must recheck the signed-in role; cached profiles and labels grant nothing.
@MainActor final class GalleryOrganizationActions: ObservableObject {
    static let shared = GalleryOrganizationActions()
    @Published private var roles: [UUID: String] = [:]
    @Published private var verifiedOwner: String?
    private var revision = UUID()

    static func canManage(_ role: String?) -> Bool {
        role == "owner" || role == "administrator"
    }

    func canModify(_ item: GalleryItem) -> Bool {
        guard item.hasOrganizationScope else { return true }
        guard let org = item.profile?.organizationID, let user = BusinessIdentity.shared.userID,
              BusinessIdentity.shared.emailVerified, user == verifiedOwner else { return false }
        return Self.canManage(roles[org])
    }

    static func currentRole(organizationID: UUID, expectedUser: String) async throws -> String? {
        guard let api = BusinessAPIClient.configured() else { throw BusinessAPIClient.Failure.notConfigured }
        let identity = BusinessIdentity.shared
        let token = try await identity.verifiedToken(expectedUserID: expectedUser)
        let response = try await api.myOrganizations(token: token)
        guard !Task.isCancelled, identity.emailVerified, identity.userID == expectedUser else {
            throw BusinessAPIClient.Failure.unauthorized
        }
        return response.organizations.first { UUID(uuidString: $0.id) == organizationID }?.role
    }

    func refresh() async {
        let attempt = UUID()
        revision = attempt
        roles = [:]
        verifiedOwner = nil
        let identity = BusinessIdentity.shared
        guard identity.emailVerified, let user = identity.userID, let api = BusinessAPIClient.configured() else { return }
        do {
            let token = try await identity.verifiedToken(expectedUserID: user)
            let response = try await api.myOrganizations(token: token)
            guard revision == attempt, !Task.isCancelled, identity.emailVerified, identity.userID == user else { return }
            roles = Dictionary(response.organizations.compactMap { org in
                UUID(uuidString: org.id).map { ($0, org.role) }
            }, uniquingKeysWith: { first, second in first == second ? first : "conflict" })
            verifiedOwner = user
        } catch { /* an unavailable or expired session grants no organization action */ }
    }

    static func requireModification(of item: GalleryItem) async throws {
        guard item.hasOrganizationScope else { return }
        guard let org = item.profile?.organizationID, let user = BusinessIdentity.shared.userID,
              let role = try await currentRole(organizationID: org, expectedUser: user), canManage(role)
        else { throw BusinessAPIClient.Failure.unauthorized }
    }
}
