import SwiftUI
import AVFoundation
import CoreLocation
#if FRONT_CAMERA_PROBE
import UIKit
#endif

struct PhotomarkDiagnostics: View {
    let locationStatus: CLAuthorizationStatus
#if FRONT_CAMERA_PROBE
    let cameraProbe: (@escaping (String) -> Void) -> Void
    let camera: CameraService
    let photoAspect: String
    @State private var cameraReport: String?
    @State private var showingComparison = false
#endif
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
#if FRONT_CAMERA_PROBE
            Section {
                Button("Consultar câmera frontal") { cameraProbe { cameraReport = $0 } }
                Button("Comparar câmera de alta resolução") { showingComparison = true }
                if let cameraReport {
                    Button("Copiar relatório da câmera") { UIPasteboard.general.string = cameraReport }
                    Text(cameraReport).font(.caption.monospaced()).textSelection(.enabled)
                }
            } header: {
                Text("Diagnóstico de resolução")
            } footer: {
                Text("O relatório contém apenas informações técnicas da câmera; não inclui imagens, localização nem contas.")
            }
#endif
            Section("Conexões") {
                LabeledContent("Google Drive", value: connection(.googleDrive))
                LabeledContent("OneDrive", value: connection(.oneDrive))
                LabeledContent("Conta empresarial", value: businessState)
                LabeledContent("Capturas na fila", value: pending.map { String($0) } ??
                    (failed ? "Indisponível" : "Verificando…"))
            }
        }
        .navigationTitle("Diagnóstico")
#if FRONT_CAMERA_PROBE
        .sheet(isPresented: $showingComparison) {
            FrontCameraComparisonView(camera: camera, aspect: photoAspect)
        }
#endif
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
