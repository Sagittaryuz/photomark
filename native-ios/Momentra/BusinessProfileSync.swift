import Foundation

/// Refreshes immutable organization snapshots separately from local personal profiles.
@MainActor
enum BusinessProfileSync {
    static func refresh(into store: StampProfilesStore) async {
        await refresh(into: store, identity: .shared)
    }

    static func refresh(into store: StampProfilesStore, identity: BusinessIdentity) async {
        guard let userID = identity.userID, identity.emailVerified, let api = BusinessAPIClient.configured() else { return }
        do {
            let token = try await identity.verifiedToken(expectedUserID: userID)
            let organizations = try await api.myOrganizations(token: token).organizations
            let owned = organizations.filter { $0.role == "owner" }
            let ownerOrganizationID = owned.count == 1 ? owned.first?.id : nil
            var snapshots: [(organizationID: String, profile: StampProfile)] = []
            let transfer = BusinessProfileTransfer(api: api)
            // Membership and a published profile govern visibility. A cloud
            // destination is checked separately before any business capture.
            for organization in organizations where organization.profileReady == true {
                guard !Task.isCancelled, identity.userID == userID else { return }
                do {
                    var profile = try await transfer.fetch(organizationID: organization.id, token: token)
                    profile.name = organization.name
                    snapshots.append((organization.id, profile))
                } catch BusinessAPIClient.Failure.unauthorized {
                    // A denied profile is not retained as an active organization selection.
                } catch {
                    // Preserve an already loaded snapshot across a transient network error.
                    if let id = UUID(uuidString: organization.id),
                       let cached = (store.organizationIdentityUserID == userID ? store.organizationProfiles.first(where: { $0.id == id }) : nil) ?? store.cachedOrganizationProfile(id: id, verifiedUserID: userID) {
                        snapshots.append((organization.id, cached))
                    }
                }
            }
            guard !Task.isCancelled, identity.userID == userID, identity.emailVerified else { return }
            store.replaceOrganizationProfiles(snapshots)
            store.cacheVerifiedOrganizationProfiles(userID: userID)
            let storageIdentities = organizations.reduce(into: [UUID: String]()) { result, organization in
                if let id = UUID(uuidString: organization.id), let storageIdentity = organization.storageIdentity {
                    result[id] = storageIdentity
                }
            }
            let providers = organizations.reduce(into: [UUID: CloudDeliveryPlan.Provider]()) { result, organization in
                if let id = UUID(uuidString: organization.id), organization.captureReady == true {
                    result[id] = organization.storageProvider ?? .oneDrive
                }
            }
            store.setOrganizationStorageIdentities(storageIdentities, userID: userID, providers: providers)
            let ownerID = ownerOrganizationID.flatMap(UUID.init(uuidString:))
            let ready = ownerID.map { id in snapshots.contains(where: { UUID(uuidString: $0.organizationID) == id }) } ?? false
            BusinessLegacyImportCoordinator.shared.configure(organizationID: ready ? ownerID : nil, userID: ready ? userID : nil)
        } catch {
            // Keep the last in-memory state if the organization list cannot be checked.
        }
    }
}
