import SwiftUI
import UIKit

struct BusinessGoogleDriveView: View {
    private typealias Setup = BusinessGoogleDriveSetup
    private enum Confirmation {
        case existing
        case account(CloudArchiveOAuth.AuthorizedAccount)
    }
    let api: BusinessAPIClient
    let organizationID: String
    let ownerID: String
    var didChange: () -> Void = {}
    @State private var oauth = CloudArchiveOAuth()
    @State private var status: Setup.State?
    @State private var step: Setup.Step?
    @State private var operation: Task<Void, Never>?
    @State private var confirmation: Confirmation?
    @State private var issue: String?
    @State private var message: String?

    var body: some View {
        Form {
            Section("Google Drive da organização") {
                if let step {
                    ProgressView(step.rawValue)
                } else if status == nil && issue == nil {
                    ProgressView(Setup.Step.identity.rawValue)
                } else {
                    statusRows
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if status == .linked || status == .available {
                        Button(status == .linked ? "Concluir configuração" : "Usar Google Drive") {
                            confirmation = .existing
                        }
                    }
                    if status != .disconnected {
                        Button(issue == nil ? "Verificar pasta" : "Verificar novamente") {
                            start { await perform(.inspect) }
                        }
                    }
                    Button(status == nil || status == .disconnected ? "Conectar Google Drive" : "Reconectar Google Drive") {
                        start { await connect() }
                    }
                }
            }
            Section {
                Text("Cada membro tem acesso à própria pasta. Esta conexão é independente do armazenamento pessoal. As fotos já enviadas ao OneDrive permanecem lá.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Armazenamento")
        .navigationBarTitleDisplayMode(.inline)
        .task { await perform(.inspect) }
        .confirmationDialog("Usar Google Drive para a organização?", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { choice in
            switch choice {
            case .account(let account):
                Button("Usar \(account.label)") {
                    start { await perform(.connect(refreshToken: account.credential.refreshToken)) }
                }
            case .existing:
                Button("Usar Google Drive") { start { await perform(.finish) } }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("As próximas fotos da equipe serão enviadas para o Google Drive da organização.")
        }
        .onDisappear {
            operation?.cancel()
            operation = nil
            confirmation = nil
            step = nil
            status = nil
            issue = nil
            message = nil
        }
        .alert("Google Drive da organização", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    @ViewBuilder private var statusRows: some View {
        switch status {
        case .active:
            Label("Google Drive ativo", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Text("Pasta verificada para receber as próximas fotos.").font(.footnote)
        case .available:
            Label("Pasta verificada", systemImage: "checkmark.circle")
            Text("O Google Drive ainda não é o destino das próximas fotos.").font(.footnote)
        case .linked:
            Label("Conta vinculada", systemImage: "person.crop.circle")
            Text("Falta concluir a preparação da pasta.").font(.footnote)
        case .disconnected:
            Text("Conecte a conta que guardará as fotos da equipe.")
        case nil:
            EmptyView()
        }
    }

    @MainActor private func start(_ action: @escaping @MainActor () async -> Void) {
        guard step == nil, operation == nil else { return }
        FotomarcoHaptics.play(.buttons)
        operation = Task {
            guard !Task.isCancelled else { return }
            await action()
            if !Task.isCancelled { operation = nil }
        }
    }

    @MainActor private func connect() async {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) else { return }
        step = .connect
        defer { if !Task.isCancelled { step = nil } }
        do {
            try BusinessIdentity.shared.requireCurrentUser(ownerID)
            let configuration = try CloudArchiveOAuth.Configuration(provider: .googleDrive, forBusiness: true, googleBusinessStorage: true)
            let account = try await oauth.connect(configuration, presenting: window, knownDestinations: [])
            try Task.checkCancellation()
            try BusinessIdentity.shared.requireCurrentUser(ownerID)
            confirmation = .account(account)
        } catch CloudArchiveOAuth.Failure.cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            message = (error as? CloudArchiveOAuth.Failure)?.errorDescription ?? Setup.Step.connect.failure
        }
    }

    @MainActor private func perform(_ action: Setup.Action) async {
        guard step == nil else { return }
        step = .identity
        status = nil
        issue = nil
        defer { if !Task.isCancelled { step = nil } }
        do {
            let identity = BusinessIdentity.shared
            let token = try await identity.verifiedToken(expectedUserID: ownerID)
            let setup = Setup(api: api, organizationID: organizationID, token: token,
                              requireOwner: { try identity.requireCurrentUser(ownerID) })
            let current = try await setup.run(action) { step = $0 }
            try Task.checkCancellation()
            status = current
            if case .inspect = action { return }
            switch current {
            case .active:
                didChange()
                message = "Google Drive confirmado para as próximas fotos da organização."
            case .linked:
                issue = "A preparação ainda está em andamento. Verifique novamente em instantes."
            case .available:
                issue = Setup.Step.select.failure
            case .disconnected:
                issue = Setup.Step.connect.failure
            }
        } catch {
            guard !Task.isCancelled else { return }
            switch error {
            case BusinessAPIClient.Failure.storageAccountChangeRequiresMigration:
                issue = "Outra conta Google já está associada. A troca exige uma migração para preservar as fotos."
            case BusinessAPIClient.Failure.googleFolderRestricted:
                issue = "A pasta não atende às condições de privacidade ou de gravação da organização."
            case BusinessAPIClient.Failure.unauthorized, is BusinessIdentity.IdentityError:
                issue = "Confira se você está na conta proprietária da organização."
            default:
                issue = (step ?? .identity).failure
            }
        }
    }
}

struct BusinessMemberGoogleDriveView: View {
    let api: BusinessAPIClient
    let organizationID: String
    let viewerID: String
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
            let account = try await oauth.connect(configuration, presenting: window, knownDestinations: [])
            try BusinessIdentity.shared.requireCurrentUser(viewerID)
            pendingAccount = account
            confirmAccount = true
        } catch let error as CloudArchiveOAuth.Failure { message = error.errorDescription }
        catch { message = "Não foi possível conectar a conta. Confira as permissões e tente novamente." }
    }

    @MainActor private func bind() async {
        guard !busy, let account = pendingAccount else { return }
        busy = true
        defer { busy = false; pendingAccount = nil }
        do {
            let identity = BusinessIdentity.shared
            let token = try await identity.verifiedToken(expectedUserID: viewerID)
            let binding = try await api.bindMemberGoogleDrive(organizationID: organizationID, accessToken: account.credential.accessToken, token: token)
            try identity.requireCurrentUser(viewerID)
            guard binding.linked else { message = "Não foi possível confirmar a conta."; return }
            let folder = try await api.provisionGoogleMemberStorage(organizationID: organizationID, accessToken: account.credential.accessToken, token: token)
            try identity.requireCurrentUser(viewerID)
            if folder.ready { didChange() }
            message = folder.ready ? "Conta conectada e pasta da organização preparada." : "Conta confirmada. A pasta ainda está sendo preparada."
        } catch BusinessAPIClient.Failure.storageAccountChangeRequiresMigration {
            message = "Outra conta já está associada. A troca exige uma migração para preservar as fotos."
        } catch {
            message = "Não foi possível associar a conta. Confira seu acesso à organização e tente novamente."
        }
    }
}
