import Foundation

/// Reads never change the selected provider. Only a confirmed action can
/// provision a missing folder or switch the organization's destination.
@MainActor
struct BusinessGoogleDriveSetup {
    typealias State = BusinessAPIClient.GoogleOwnerStatus.State

    enum Action {
        case inspect
        case connect(refreshToken: String)
        case finish
    }

    enum Step: String {
        case identity = "Confirmando o acesso à organização…"
        case connect = "Confirmando a conta Google…"
        case check = "Verificando a pasta no Google Drive…"
        case prepare = "Preparando a pasta da organização…"
        case select = "Confirmando o destino das próximas fotos…"

        var failure: String {
            switch self {
            case .identity: return "Não foi possível confirmar seu acesso à organização."
            case .connect: return "Não foi possível confirmar a conta Google. Confira a conexão e tente novamente."
            case .check: return "Não foi possível verificar a pasta agora. Tente verificar novamente sem refazer o login."
            case .prepare: return "A conta está vinculada, mas a preparação da pasta não foi confirmada. Verifique novamente."
            case .select: return "A pasta foi verificada, mas não foi possível confirmar a escolha do Google Drive."
            }
        }
    }

    let api: BusinessAPIClient
    let organizationID: String
    let token: String
    let requireOwner: () throws -> Void
    var pause: (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    private func validate() throws {
        try Task.checkCancellation()
        try requireOwner()
    }

    func run(_ action: Action, step: (Step) -> Void) async throws -> State {
        func read() async throws -> State {
            try validate()
            step(.check)
            let status = try await api.googleOwnerStatus(organizationID: organizationID, token: token)
            try validate()
            return status.state
        }

        switch action {
        case .inspect:
            return try await read()
        case .connect(let refreshToken):
            try validate()
            step(.connect)
            guard try await api.connectGoogleDrive(organizationID: organizationID, refreshToken: refreshToken,
                                                    token: token).connected else { throw BusinessAPIClient.Failure.invalidResponse }
        case .finish:
            break
        }

        var state = try await read()
        if state == .linked {
            step(.prepare)
            for delay in [0, 1, 2, 4] {
                if delay > 0 { try await pause(delay) }
                try validate()
                let folder = try await api.provisionGoogleOwnerHierarchy(organizationID: organizationID, token: token)
                try validate()
                if folder.ready {
                    state = try await read()
                    break
                }
            }
        }
        guard state == .available else { return state }
        try validate()
        step(.select)
        let selected: BusinessAPIClient.StorageSelection
        do {
            selected = try await api.selectOrganizationStorage(organizationID: organizationID, provider: .googleDrive, token: token)
        } catch BusinessAPIClient.Failure.unavailable {
            // A lost reply may follow a successful commit. Inspect once, never
            // replay an uncertain write or restart OAuth.
            return try await read()
        } catch let error as URLError where error.code != .cancelled {
            return try await read()
        }
        try validate()
        guard selected.storageProvider == .googleDrive else { throw BusinessAPIClient.Failure.invalidResponse }
        return .active
    }
}
