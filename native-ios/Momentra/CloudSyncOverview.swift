import SwiftUI

extension Notification.Name {
    static let cloudSyncStatusChanged = Notification.Name("PhotomarkCloudSyncStatusChanged")
}

/// The journals are the source of truth: an uploaded file is counted only
/// after the corresponding destination has a verified receipt.
struct CloudSyncSnapshot: Sendable {
    struct Row: Identifiable, Sendable {
        enum Key: Hashable, Sendable {
            case personal(CloudDeliveryPlan.Destination)
            case organization(UUID, CloudDeliveryPlan.Provider)
        }
        let id: Key
        var verified = 0
        var pending = 0
        var uncertain = 0
        var localReleasePending = 0
    }

    var rows: [Row] = []
    var unreadable = 0
    var unavailable = false

    static func organizationTitle(id: UUID, provider: CloudDeliveryPlan.Provider, profiles: [StampProfile],
                                  profileUserID: String?, currentUserID: String?, verified: Bool) -> String {
        let name: String?
        if verified, let userID = currentUserID, !userID.isEmpty, userID == profileUserID {
            name = profiles.first(where: { $0.id == id })?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        } else { name = nil }
        let providerName = provider == .googleDrive ? "Google Drive" : "OneDrive"
        return "\(providerName) · \(name.flatMap { $0.isEmpty ? nil : $0 } ?? "organização")"
    }

    mutating func record(_ capture: CloudArchiveJournal.Capture) {
        for delivery in capture.plan.deliveries {
            let key = Row.Key.personal(delivery.destination)
            if !rows.contains(where: { $0.id == key }) { rows.append(Row(id: key)) }
            guard let index = rows.firstIndex(where: { $0.id == key }) else { continue }
            switch delivery.phase {
            case .verified, .duplicate: rows[index].verified += 1
            case .pending: rows[index].pending += 1
            case .uncertain: rows[index].pending += 1; rows[index].uncertain += 1
            }
        }
    }

    mutating func record(_ capture: BusinessArchiveJournal.Capture) {
        let key = Row.Key.organization(capture.organizationID, capture.effectiveProvider)
        if !rows.contains(where: { $0.id == key }) { rows.append(Row(id: key)) }
        guard let index = rows.firstIndex(where: { $0.id == key }) else { return }
        if capture.finished { rows[index].verified += 1 } else { rows[index].pending += 1 }
        if capture.keepDeviceCopy == false && capture.deviceCleanupCompleted != true {
            rows[index].localReleasePending += 1
        }
    }

    static func read(root: URL, userID: String?) -> Self {
        var result = Self()
        let personal = CloudArchiveJournal(root: root)
        do {
            for id in try personal.ids() {
                do { result.record(try personal.read(id)) } catch { result.unreadable += 1 }
            }
            // A previous user's organization history must not be displayed.
            if let userID, !userID.isEmpty {
                let team = BusinessArchiveJournal(root: root)
                for id in try team.ids() {
                    do {
                        let capture = try team.read(id)
                        if capture.userID == userID { result.record(capture) }
                    } catch { result.unreadable += 1 }
                }
            }
        } catch { result.unavailable = true }
        return result
    }
}

struct CloudSyncOverview: View {
    let retry: () -> Void
    @ObservedObject var network: CloudNetworkMonitor
    let organizationProfiles: [StampProfile]
    let organizationProfileUserID: String?
    let personalNeedsAttention: Bool
    let businessNeedsAttention: Bool
    let issues: [String]
    @ObservedObject private var accounts = CloudArchiveAccounts.shared
    @ObservedObject private var identity = BusinessIdentity.shared
    @ObservedObject private var background = CloudBackgroundStatus.shared
    @State private var snapshot = CloudSyncSnapshot()
    @State private var snapshotScope: String?
    @State private var loading = true
    @State private var refreshGeneration = 0
    private var identityScope: String { "\(identity.userID ?? "")/\(identity.emailVerified)" }
    private var visibleSnapshot: CloudSyncSnapshot { snapshotScope == identityScope ? snapshot : CloudSyncSnapshot() }

    var body: some View {
        Form {
            Section {
                if loading || snapshotScope != identityScope { ProgressView("Consultando envios…") }
                else if visibleSnapshot.rows.isEmpty && !visibleSnapshot.unavailable && visibleSnapshot.unreadable == 0 {
                    Text("Nenhum envio registrado neste aparelho.").foregroundStyle(.secondary)
                }
                ForEach(visibleSnapshot.rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title(for: row.id)).font(.headline)
                        Text("\(row.verified) confirmado(s) · \(row.pending) pendente(s)")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if row.uncertain > 0 {
                            Text("\(row.uncertain) envio(s) precisam de conferência antes de tentar novamente.")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        if row.localReleasePending > 0 {
                            Text("\(row.localReleasePending) cópia(s) interna(s) aguardam confirmação antes de liberar espaço.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if visibleSnapshot.unavailable || visibleSnapshot.unreadable > 0 {
                    Text("Alguns registros não puderam ser lidos. Nenhum arquivo foi alterado pelo painel.")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } header: { Text("Envios neste aparelho") }
            footer: { Text("Confirmados são envios com verificação registrada. A lista não representa todas as fotos existentes na nuvem.") }

            Section {
                if visibleSnapshot.rows.contains(where: { $0.pending > 0 }), let message = backgroundMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                if network.state == .unavailable {
                    Text("Aguardando conexão de rede. Os envios serão tentados novamente quando possível.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if personalNeedsAttention || businessNeedsAttention {
                    Text("Confira a conexão, as contas e o espaço disponível antes de tentar novamente.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                ForEach(issues, id: \.self) { Text($0).font(.footnote).foregroundStyle(.orange) }
                Button("Tentar envios novamente") { FotomarcoHaptics.play(.buttons); retry() }
            }
        }
        .navigationTitle("Sincronização")
        .task(id: identityScope) { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .cloudSyncStatusChanged)) { _ in
            Task { await refresh() }
        }
    }

    private var backgroundMessage: String? {
        switch background.scheduling {
        case .unknown: return nil
        case .scheduled:
            return "O iPhone decide quando executar os envios em segundo plano."
        case .unavailable:
            return "Na última tentativa, o iPhone não pôde agendar envios em segundo plano. Abra o Photomark para tentar novamente."
        case .notPermitted:
            return "Na última tentativa, o iPhone não autorizou o agendamento em segundo plano. A fila de envio será preservada."
        case .capacity:
            return "Na última tentativa, a agenda de tarefas do iPhone estava cheia. Abra o Photomark para tentar novamente."
        case .failed:
            return "Na última tentativa, não foi possível agendar os envios em segundo plano. Abra o Photomark para tentar novamente."
        }
    }

    private func title(for key: CloudSyncSnapshot.Row.Key) -> String {
        switch key {
        case .personal(let destination):
            let provider = destination.provider == .googleDrive ? "Google Drive" : "OneDrive"
            guard let account = accounts.accounts.first(where: { $0.id == destination }) else { return "\(provider) · conta indisponível" }
            return "\(provider) · \(account.label)"
        case .organization(let id, let provider):
            return CloudSyncSnapshot.organizationTitle(id: id, provider: provider, profiles: organizationProfiles,
                profileUserID: organizationProfileUserID, currentUserID: identity.userID, verified: identity.emailVerified)
        }
    }

    private func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        guard let root = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            snapshot = CloudSyncSnapshot(); snapshot.unavailable = true; snapshotScope = identityScope; loading = false; return
        }
        let user = identity.emailVerified ? identity.userID : nil
        let verified = identity.emailVerified
        let next = await Task.detached(priority: .utility) { CloudSyncSnapshot.read(root: root, userID: user) }.value
        guard !Task.isCancelled, identity.emailVerified == verified,
              (verified ? identity.userID : nil) == user, refreshGeneration == generation else { return }
        snapshot = next
        snapshotScope = identityScope
        loading = false
    }
}
