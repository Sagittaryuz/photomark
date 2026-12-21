import SwiftUI

/// Device choices belong to the current person, while the organization owner
/// alone controls the provider used by the team.
struct BusinessStorageSettingsView: View {
    let api: BusinessAPIClient
    let organization: BusinessAPIClient.OrganizationSummary
    let viewerID: String
    var didChange: () -> Void = {}

    @ObservedObject private var identity = BusinessIdentity.shared
    @ObservedObject private var accounts = CloudArchiveAccounts.shared
    @AppStorage("native.archive.keepLocal") private var personalKeepLocal = true
    @State private var photosCopy: Bool?

    private var organizationID: UUID? { UUID(uuidString: organization.id) }
    private var authorized: Bool {
        identity.emailVerified && identity.userID == viewerID && organizationID != nil
    }
    private var previousPhotosBehavior: Bool {
        personalKeepLocal || !accounts.accounts.contains(where: { $0.enabled })
    }

    var body: some View {
        Form {
            Section("Organização") {
                if authorized {
                    if organization.role == "owner" {
                        NavigationLink("Armazenamento em nuvem") {
                            BusinessStorageSelectionView(api: api, organizationID: organization.id,
                                ownerID: viewerID, didChange: didChange)
                        }
                    } else if organization.role == "member" {
                        NavigationLink("Armazenamento em nuvem") {
                            BusinessMemberStorageSelectionView(api: api, organization: organization,
                                                               viewerID: viewerID, didChange: didChange)
                        }
                    } else {
                        LabeledContent("Armazenamento em nuvem",
                            value: organization.storageProvider.map(StorageProviderPresentation.title) ?? "Não configurado")
                        Text("O responsável pela organização configura o provedor da equipe.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Entre na conta da organização para gerenciar o armazenamento.")
                        .foregroundStyle(.secondary)
                }
            }
            if authorized {
                Section("Neste iPhone") {
                    Toggle("Salvar cópia no Fotos do iPhone", isOn: Binding(
                        get: { photosCopy ?? previousPhotosBehavior },
                        set: { value in
                            guard authorized, let organizationID,
                                  BusinessPhotoLibraryPreference.set(value, userID: viewerID,
                                                                     organizationID: organizationID) else { return }
                            photosCopy = value
                        }
                    ))
                    Text("Vale para as próximas fotos feitas com o iPhone desbloqueado. Desativar não apaga cópias existentes. O Photomark ainda mantém seus arquivos para a galeria e a sincronização.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Armazenamento")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(identity.userID ?? ""):\(identity.emailVerified)") {
            guard authorized, let organizationID else { photosCopy = nil; return }
            photosCopy = BusinessPhotoLibraryPreference.stored(userID: viewerID, organizationID: organizationID)
        }
    }
}

private struct BusinessMemberStorageSelectionView: View {
    let api: BusinessAPIClient
    let organization: BusinessAPIClient.OrganizationSummary
    let viewerID: String
    let didChange: () -> Void

    var body: some View {
        StorageProviderPicker {
            ForEach(StorageProviderPresentation.providers, id: \.rawValue) { provider in
                if organization.storageProvider == provider {
                    NavigationLink {
                        switch provider {
                        case .googleDrive:
                            BusinessMemberGoogleDriveView(api: api, organizationID: organization.id,
                                                          viewerID: viewerID, didChange: didChange)
                        case .oneDrive:
                            BusinessMemberOneDriveView(api: api, organizationID: organization.id,
                                                       viewerID: viewerID, didChange: didChange)
                        }
                    } label: { StorageProviderLabel(provider: provider) }
                } else {
                    StorageProviderLabel(provider: provider).opacity(0.45)
                        .accessibilityHint("O responsável escolhe o provedor da organização.")
                }
            }
            Text("O responsável escolhe a nuvem da equipe. Sua conexão é independente das contas pessoais.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
