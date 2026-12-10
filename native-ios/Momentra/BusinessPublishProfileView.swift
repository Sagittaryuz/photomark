import SwiftUI

/// The organization uses the same editor, backed by an isolated draft.
struct BusinessPublishProfileView: View {
    let api: BusinessAPIClient
    let organization: BusinessAPIClient.OrganizationSummary
    @ObservedObject var profiles: StampProfilesStore
    @ObservedObject private var identity = BusinessIdentity.shared
    @State private var draft: StampProfilesStore?
    @State private var draftOwner: String?
    @State private var loading = true
    @State private var error: String?
    @State private var creating = false

    var body: some View {
        Group {
            if let draft, let owner = draftOwner, let organizationID = UUID(uuidString: organization.id) {
                StampLayoutEditor(store: draft, organizationLocationStore: profiles, organizationID: organizationID, organizationUserID: owner) { profile in
                    try await publish(profile, expectedUserID: owner)
                }
            } else if loading {
                ProgressView("Carregando carimbo…")
            } else {
                ContentUnavailableView(error ?? "Não foi possível carregar o carimbo.", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationTitle("Carimbo da equipe")
        .task { await load() }
    }

    @MainActor private func load() async {
        guard let userID = identity.userID, identity.emailVerified,
              let organizationID = UUID(uuidString: organization.id) else {
            loading = false; error = "Entre novamente para editar o carimbo."; return
        }
        do {
            let token = try await identity.verifiedToken(expectedUserID: userID)
            let current = try await api.myOrganizations(token: token).organizations.first {
                $0.id == organization.id && ($0.role == "owner" || $0.role == "administrator")
            }
            guard let current, let ready = current.profileReady, identity.userID == userID else { throw BusinessIdentity.IdentityError.signedOut }
            var profile: StampProfile
            if ready {
                profile = try await BusinessProfileTransfer(api: api).fetch(organizationID: organization.id, token: token)
            } else {
                var layout = StampLayout(); layout.mode = .separate
                profile = StampProfile(name: organization.name, layout: layout)
                creating = true
            }
            guard identity.userID == userID, identity.emailVerified else { throw BusinessIdentity.IdentityError.signedOut }
            profile.id = organizationID
            draft = StampProfilesStore(organizationDraft: profile)
            draftOwner = userID
        } catch {
            self.error = "Não foi possível carregar o carimbo. Confira sua conta e seu acesso."
        }
        loading = false
    }

    @MainActor private func publish(_ profile: StampProfile, expectedUserID: String) async throws {
        let token = try await identity.verifiedToken(expectedUserID: expectedUserID)
        let current = try await api.myOrganizations(token: token).organizations.first {
            $0.id == organization.id && ($0.role == "owner" || $0.role == "administrator")
        }
        guard let current, identity.userID == expectedUserID, identity.emailVerified else {
            throw BusinessIdentity.IdentityError.signedOut
        }
        if creating && current.profileReady != false { throw BusinessAPIClient.Failure.invalidResponse }
        _ = try await BusinessProfileTransfer(api: api).publish(profile, organizationID: organization.id, token: token,
                                                               onlyIfAbsent: creating && current.role == "owner")
        guard identity.userID == expectedUserID, identity.emailVerified else { throw BusinessIdentity.IdentityError.signedOut }
        await BusinessProfileSync.refresh(into: profiles)
    }
}
