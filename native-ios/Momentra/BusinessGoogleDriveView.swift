import SwiftUI
import UIKit

struct BusinessGoogleDriveView: View {
    let api: BusinessAPIClient
    let organizationID: String
    var didChange: () -> Void = {}
    @State private var oauth = CloudArchiveOAuth()
    @State private var busy = false
    @State private var connected = false
    @State private var folderReady = false
    @State private var pendingAccount: CloudArchiveOAuth.AuthorizedAccount?
    @State private var confirmAccount = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("Google Drive da organização") {
                Text("Conecte a conta que guardará as fotos da equipe. Cada membro terá acesso à própria pasta.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("A conexão é separada das suas contas de armazenamento pessoal. Fotos já enviadas ao OneDrive permanecem lá.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(connected ? "Reconectar Google Drive" : "Conectar Google Drive") {
                    FotomarcoHaptics.play(.buttons)
                    Task { await connect() }
                }.disabled(busy)
                Button("Preparar minha pasta") {
                    FotomarcoHaptics.play(.buttons)
                    Task { await prepareFolder() }
                }.disabled(busy)
                if busy { ProgressView("Confirmando a conta…") }
                if connected { Label("Conta conectada", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                if folderReady { Label("Pasta preparada", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
        }
        .navigationTitle("Armazenamento")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Usar esta conta para a organização?", isPresented: $confirmAccount, titleVisibility: .visible) {
            Button("Usar \(pendingAccount?.label ?? "esta conta")") { Task { await saveAccount() } }
            Button("Cancelar", role: .cancel) { pendingAccount = nil }
        } message: {
            Text("As próximas fotos da equipe serão associadas a esta conta Google Drive.")
        }
        .onDisappear { pendingAccount = nil }
        .alert("Google Drive da organização", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    @MainActor private func connect() async {
        guard !busy, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) else { return }
        busy = true
        defer { busy = false }
        do {
            let configuration = try CloudArchiveOAuth.Configuration(provider: .googleDrive, forBusiness: true, googleBusinessStorage: true)
            pendingAccount = try await oauth.connect(configuration, presenting: window, knownDestinations: [])
            confirmAccount = true
        } catch let error as CloudArchiveOAuth.Failure {
            message = error.errorDescription
        } catch {
            message = "Não foi possível conectar a conta. Confira as permissões e tente novamente."
        }
    }

    @MainActor private func saveAccount() async {
        guard !busy, let account = pendingAccount else { return }
        busy = true
        defer { busy = false; pendingAccount = nil }
        do {
            let token = try await BusinessIdentity.shared.verifiedToken()
            connected = try await api.connectGoogleDrive(organizationID: organizationID, refreshToken: account.credential.refreshToken, token: token).connected
            guard connected else { message = "Não foi possível confirmar a conexão."; return }
            try await prepareAndSelect(token: token)
        } catch BusinessAPIClient.Failure.storageAccountChangeRequiresMigration {
            message = "Outra conta Google já está associada. A troca exige uma migração para preservar as fotos."
        } catch {
            message = connected ? "Conta conectada, mas a pasta ainda não foi confirmada. Tente novamente." : "Não foi possível confirmar a conta. Confira as permissões e tente novamente."
        }
    }

    @MainActor private func prepareFolder() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try await prepareAndSelect(token: BusinessIdentity.shared.verifiedToken()) }
        catch { message = "Não foi possível preparar a pasta. Confira a conexão e as permissões." }
    }

    @MainActor private func prepareAndSelect(token: String) async throws {
        folderReady = try await api.provisionGoogleOwnerHierarchy(organizationID: organizationID, token: token).ready
        guard folderReady else { message = "A pasta ainda está sendo preparada. Tente novamente em alguns instantes."; return }
        _ = try await api.selectOrganizationStorage(organizationID: organizationID, provider: .googleDrive, token: token)
        didChange()
        message = "Google Drive selecionado para as próximas fotos da organização."
    }
}

struct BusinessMemberGoogleDriveView: View {
    let api: BusinessAPIClient
    let organizationID: String
    var didChange: () -> Void = {}
    @State private var oauth = CloudArchiveOAuth()
    @State private var busy = false
    @State private var pendingAccount: CloudArchiveOAuth.AuthorizedAccount?
    @State private var confirmAccount = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("Conta Google") {
                Text("Conecte a conta que receberá acesso à sua pasta da organização.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Conectar conta Google") {
                    FotomarcoHaptics.play(.buttons)
                    Task { await connect() }
                }.disabled(busy)
                if busy { ProgressView("Confirmando a conta…") }
            }
        }
        .navigationTitle("Conta Google")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Usar esta conta?", isPresented: $confirmAccount, titleVisibility: .visible) {
            Button("Usar \(pendingAccount?.label ?? "esta conta")") { Task { await bind() } }
            Button("Cancelar", role: .cancel) { pendingAccount = nil }
        } message: { Text("A organização poderá associar sua pasta a esta conta.") }
        .onDisappear { pendingAccount = nil }
        .alert("Conta Google", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    @MainActor private func connect() async {
        guard !busy, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) else { return }
        busy = true
        defer { busy = false }
        do {
            let configuration = try CloudArchiveOAuth.Configuration(provider: .googleDrive, forBusiness: true, googleBusinessStorage: true)
            pendingAccount = try await oauth.connect(configuration, presenting: window, knownDestinations: [])
            confirmAccount = true
        } catch let error as CloudArchiveOAuth.Failure { message = error.errorDescription }
        catch { message = "Não foi possível conectar a conta. Confira as permissões e tente novamente." }
    }

    @MainActor private func bind() async {
        guard !busy, let account = pendingAccount else { return }
        busy = true
        defer { busy = false; pendingAccount = nil }
        do {
            let token = try await BusinessIdentity.shared.verifiedToken()
            let binding = try await api.bindMemberGoogleDrive(organizationID: organizationID, accessToken: account.credential.accessToken, token: token)
            guard binding.linked else { message = "Não foi possível confirmar a conta."; return }
            let folder = try await api.provisionGoogleMemberStorage(organizationID: organizationID, accessToken: account.credential.accessToken, token: token)
            if folder.ready { didChange() }
            message = folder.ready ? "Conta conectada e pasta da organização preparada." : "Conta confirmada. A pasta ainda está sendo preparada."
        } catch BusinessAPIClient.Failure.storageAccountChangeRequiresMigration {
            message = "Outra conta já está associada. A troca exige uma migração para preservar as fotos."
        } catch {
            message = "Não foi possível associar a conta. Confira seu acesso à organização e tente novamente."
        }
    }
}
