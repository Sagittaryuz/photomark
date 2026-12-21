import ImageIO
import SwiftUI

struct LockedCaptureReviewList: View {
    @ObservedObject var profiles: StampProfilesStore
    @ObservedObject private var identity = BusinessIdentity.shared
    let keepsOriginal: Bool
    private let rootOverride: URL?
    @State private var records: [LockedCaptureReviewStore.Record] = []
    @State private var selected: LockedCaptureReviewStore.Record?
    @State private var error = false

    init(profiles: StampProfilesStore, keepsOriginal: Bool, rootOverride: URL? = nil) {
        self.profiles = profiles
        self.keepsOriginal = keepsOriginal
        self.rootOverride = rootOverride
    }

    private func reviewRoot() throws -> URL {
        try rootOverride ?? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
    }

    var body: some View {
        List {
            Section {
                if records.isEmpty && !error { Text("Nenhuma foto aguardando confirmação.").foregroundStyle(.secondary) }
                if error { Text("Não foi possível consultar as fotos. Os arquivos foram preservados.").foregroundStyle(.orange) }
                ForEach(records) { record in
                    Button { selected = record } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let owner = record.decision?.target?.userID,
                               (!identity.emailVerified || identity.userID != owner) {
                                Text("Foto empresarial pendente")
                                Text("Entre na conta que iniciou a confirmação.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else {
                                Text(record.capturedAt.formatted(date: .abbreviated, time: .shortened))
                                Text(record.decision == nil ? "Escolher perfil" : "Confirmar operação pendente")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("locked.review.item")
                }
            } footer: {
                Text("Estas fotos foram feitas com o iPhone bloqueado sem um perfil confirmado. Elas permanecem no aparelho até você escolher o destino.")
            }
        }
        .navigationTitle("Fotos a confirmar")
        .task { refresh() }
        .sheet(item: $selected, onDismiss: refresh) { record in
            if let root = try? reviewRoot() {
                LockedCaptureReviewDetail(record: record, profiles: profiles, keepsOriginal: keepsOriginal,
                                          root: root, onComplete: refresh)
            } else { Text("Não foi possível consultar as fotos.") }
        }
    }

    private func refresh() {
        do {
            let root = try reviewRoot()
            records = try LockedCaptureReviewStore.pending(root: root)
            error = false
        } catch { records = []; self.error = true }
    }
}

private struct LockedCaptureReviewDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var profiles: StampProfilesStore
    @ObservedObject private var identity = BusinessIdentity.shared
    let keepsOriginal: Bool
    let root: URL
    let onComplete: () -> Void
    @State private var record: LockedCaptureReviewStore.Record
    @State private var selected: StampProfilesStore.Reference?
    @State private var stamp = true
    @State private var image: UIImage?
    @State private var loading = true
    @State private var saving = false
    @State private var confirmation = false
    @State private var resetConfirmation = false
    @State private var error: String?

    init(record: LockedCaptureReviewStore.Record, profiles: StampProfilesStore,
         keepsOriginal: Bool, root: URL, onComplete: @escaping () -> Void) {
        _record = State(initialValue: record)
        self.profiles = profiles
        self.keepsOriginal = keepsOriginal
        self.root = root
        self.onComplete = onComplete
    }

    private var authorized: Bool {
        guard let owner = record.decision?.target?.userID else { return true }
        return identity.emailVerified && identity.userID == owner
    }

    private var choice: LockedCaptureReviewStore.Decision? {
        if let frozen = record.decision { return authorized ? frozen : nil }
        guard let selected, let profile = profiles.profile(for: selected) else { return nil }
        if selected.scope == .local {
            return .init(profile: profile, scope: "local", stamp: selected.id == profiles.personalID ? false : stamp, target: nil)
        }
        guard let userID = identity.userID, identity.emailVerified, identity.email?.isEmpty == false,
              profiles.organizationIdentityUserID == userID,
              let provider = profiles.organizationStorageProviders[selected.id],
              let storage = profiles.organizationStorageIdentities[selected.id] else { return nil }
        let target = BusinessCaptureTarget(organizationID: selected.id, userID: userID, keepsOriginal: keepsOriginal,
                                           provider: provider, storageIdentity: storage)
        return .init(profile: profile, scope: "organization", stamp: stamp, target: target)
    }

    var body: some View {
        NavigationStack {
            Form {
                if loading { ProgressView("Abrindo foto…") }
                else if authorized, let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260).frame(maxWidth: .infinity)
                        .accessibilityLabel("Foto a confirmar")
                }
                Section("Perfil") {
                    if let frozen = record.decision {
                        if authorized {
                            Label(frozen.profile.name, systemImage: frozen.scope == "organization" ? "building.2.fill" : "person")
                            Text("A escolha anterior foi guardada para uma retomada segura.").font(.footnote).foregroundStyle(.secondary)
                            if record.result == nil {
                                Button("Escolher outro perfil") { resetConfirmation = true }
                                    .disabled(saving)
                            }
                        } else {
                            Text("Entre na conta que iniciou a confirmação para continuar.").foregroundStyle(.orange)
                        }
                    } else {
                        ForEach(profiles.scopedProfiles) { option in
                            Button {
                                selected = option.reference
                                stamp = option.reference.scope == .organization || option.reference.id != profiles.personalID
                            } label: {
                                HStack {
                                    Label(option.profile.name, systemImage: option.reference.scope == .organization ? "building.2.fill" : "person")
                                    Spacer()
                                    if selected == option.reference { Image(systemName: "checkmark").foregroundStyle(.yellow) }
                                }
                            }
                        }
                        if let selected, !(selected.scope == .local && selected.id == profiles.personalID) {
                            Toggle("Aplicar o carimbo atual", isOn: $stamp)
                        }
                        if selected?.scope == .organization && choice == nil {
                            Text("Confirme a conta e a conexão da organização para continuar.").font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }
                if let choice {
                    Section("Destino") {
                        if let target = choice.target {
                            let provider = target.provider == .googleDrive ? "Google Drive" : "OneDrive"
                            Label("\(provider) · \(choice.profile.name)", systemImage: "building.2.fill")
                            if let email = identity.email { LabeledContent("Conta do Photomark", value: email) }
                            Text("A foto poderá ser vista por você, pelo responsável e pelos administradores da organização.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text("Somente neste aparelho")
                            Text("O Padrão não recebe carimbo. Nenhum envio pessoal será iniciado por esta confirmação.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Text("O original é preservado. Data, localização e outros dados ausentes não são inventados.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button(record.decision == nil ? "Confirmar perfil e destino" : "Retomar confirmação") { confirmation = true }
                        .disabled(choice == nil || loading || image == nil || saving || !authorized)
                    if saving { ProgressView("Preparando foto…") }
                    if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .navigationTitle("Confirmar captura")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Depois") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .confirmationDialog("Confirmar perfil e destino?", isPresented: $confirmation, titleVisibility: .visible) {
                Button(choice?.target == nil ? "Confirmar neste aparelho" : "Confirmar envio à organização") { submit() }
                Button("Cancelar", role: .cancel) {}
            } message: {
                if let choice {
                    if let target = choice.target {
                        let provider = target.provider == .googleDrive ? "Google Drive" : "OneDrive"
                        Text("Perfil: \(choice.profile.name). Destino: \(provider) da organização. Conta do Photomark: \(identity.email ?? "conta verificada"). A foto ficará visível ao responsável e aos administradores.")
                    } else {
                        Text("Perfil: \(choice.profile.name). A foto permanecerá no aparelho.")
                    }
                }
            }
            .confirmationDialog("Escolher outro perfil?", isPresented: $resetConfirmation, titleVisibility: .visible) {
                Button("Escolher outro perfil") { clearUnstartedChoice() }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("A foto e o original permanecem no aparelho. A confirmação ainda não preparou nenhum envio.")
            }
            .task { await load() }
            .onChange(of: identity.userID) { _, _ in
                if !authorized { image = nil } else if image == nil { Task { await load() } }
            }
            .onChange(of: identity.emailVerified) { _, _ in
                if !authorized { image = nil } else if image == nil { Task { await load() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func load() async {
        guard authorized else { loading = false; return }
        do {
            let url = LockedCaptureReviewStore.processedURL(record.id, root: root)
            let expected = record.processed
            let reviewed = record.result
            let thumbnail = try await Task.detached(priority: .utility) {
                let current = try CloudFileFingerprint.read(url)
                guard current == expected || current == reviewed,
                      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1000
                      ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
                guard let bytes = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return bytes
            }.value
            guard authorized, !Task.isCancelled, let preview = UIImage(data: thumbnail) else { loading = false; return }
            image = preview
        } catch { self.error = "Não foi possível abrir a foto. O original foi preservado." }
        loading = false
    }

    private func submit() {
        guard !saving, let choice, authorized else { return }
        saving = true; error = nil
        Task { @MainActor in
            do {
                try await LockedCaptureReviewCoordinator.resolve(record.id, choice: choice, personalID: profiles.personalID,
                    root: root, validate: { try await LockedCaptureReviewCoordinator.validate($0, profiles: profiles) })
                saving = false
                onComplete()
                dismiss()
            } catch {
                if let current = try? LockedCaptureReviewStore.read(record.id, root: root) { record = current }
                saving = false
                self.error = "Não foi possível concluir. A foto foi preservada; confira a conta, o destino e o espaço e tente novamente."
            }
        }
    }

    private func clearUnstartedChoice() {
        guard authorized, !saving else { return }
        do {
            record = try LockedCaptureReviewStore.clearUnstartedDecision(record.id, root: root)
            selected = nil
            error = nil
        } catch {
            self.error = "Não foi possível alterar a escolha com segurança. A foto foi preservada; retome a confirmação anterior."
        }
    }
}
