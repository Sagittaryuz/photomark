import SwiftUI
import AVFoundation
import CoreLocation

struct PhotomarkDiagnostics: View {
    let locationStatus: CLAuthorizationStatus
    @ObservedObject private var accounts = CloudArchiveAccounts.shared
    @ObservedObject private var identity = BusinessIdentity.shared
    @State private var pending: Int?
    @State private var failed = false

    var body: some View {
        let destinations = Set(accounts.accounts.map(\.id))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        Form {
            Section("Aplicativo") {
                LabeledContent("Versão", value: version)
                LabeledContent("Build", value: build)
            }
            Section("Permissões") {
                LabeledContent("Câmera", value: cameraState)
                LabeledContent("Localização", value: locationState)
            }
            Section("Conexões") {
                LabeledContent("Google Drive", value: connection(.googleDrive))
                LabeledContent("OneDrive", value: connection(.oneDrive))
                LabeledContent("Conta empresarial", value: businessState)
                LabeledContent("Capturas na fila", value: pending.map { String($0) } ??
                    (failed ? "Indisponível" : "Verificando…"))
            }
        }
        .navigationTitle("Diagnóstico")
        .task(id: destinations) { await refresh(destinations) }
        .refreshable { await refresh(destinations) }
    }

    @MainActor private func refresh(_ destinations: Set<CloudDeliveryPlan.Destination>) async {
        pending = nil
        failed = false
        if destinations.isEmpty { pending = 0; return }
        let count = await Task.detached(priority: .utility) {
            let snapshot = try? CloudArchiveJournal.documents().pendingSnapshot()
            return snapshot?.readable.filter { capture in
                capture.plan.deliveries.contains { destinations.contains($0.destination) && $0.phase == .pending }
            }.count
        }.value
        guard !Task.isCancelled, destinations == Set(accounts.accounts.map(\.id)) else { return }
        pending = count
        failed = count == nil
    }

    private var cameraState: String {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return "Permitida"
        case .denied: return "Negada"
        case .restricted: return "Restrita"
        case .notDetermined: return "Ainda não solicitada"
        @unknown default: return "Indisponível"
        }
    }

    private var locationState: String {
        switch locationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return "Permitida"
        case .denied: return "Negada"
        case .restricted: return "Restrita"
        case .notDetermined: return "Ainda não solicitada"
        @unknown default: return "Indisponível"
        }
    }

    private var businessState: String {
        guard identity.userID != nil else { return "Desconectada" }
        return identity.emailVerified ? "Verificada" : "Verificação pendente"
    }

    private func connection(_ provider: CloudDeliveryPlan.Provider) -> String {
        accounts.accounts.contains { $0.id.provider == provider } ? "Conectado" : "Desconectado"
    }
}
