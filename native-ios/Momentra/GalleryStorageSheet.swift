import SwiftUI

struct GalleryStorageSheet: View {
    let batch: GalleryStorageBatch
    @State private var targets: [GalleryStorageDestination] = []
    @State private var destination: GalleryStorageDestination?
    @State private var checking = true
    @State private var release = false
    @State private var confirmation = false
    @State private var progress: GalleryStorageProgress?
    @State private var work: Task<Void, Never>?
    @State private var done: Set<String> = []
    @State private var issues: [BatchIssue] = []

    private struct BatchIssue: Identifiable {
        let id: String
        let position: Int
        let reason: String
    }

    @ObservedObject private var identity = BusinessIdentity.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(batch.rows.count) itens selecionados").font(.headline)
                    if batch.offline {
                        Text("Guarda uma cópia integral no armazenamento privado do Photomark. Não exporta ao Fotos. O acervo empresarial exige validação online e não permite acesso offline.")
                    } else {
                        Text("O Photomark verifica cada original no destino. Os arquivos de Capturas, do Fotos e das outras nuvens são preservados.")
                    }
                    Text("Vídeos, envios pendentes e origens sem confirmação serão ignorados.").font(.footnote).foregroundStyle(.secondary)
                }
                if !batch.offline {
                    Section("Destino") {
                        if checking { ProgressView("Verificando permissões") }
                        else if targets.isEmpty { Text("Nenhum destino com permissão confirmada.") }
                        Text("Nesta operação em lote, contas pessoais conectadas podem usar Google Drive ou OneDrive. A cópia empresarial privada está disponível no Google Drive quando autorizada; o envio automático de capturas continua seguindo a configuração da organização.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(targets, id: \.self) { target in
                            Button { destination = target } label: {
                                HStack {
                                    Label(target.title, systemImage: target.corporate ? "building.2.fill" : "icloud")
                                    Spacer()
                                    if destination == target { Image(systemName: "checkmark").foregroundStyle(.yellow) }
                                }
                            }.disabled(progress != nil)
                        }
                    }
                    if let destination {
                        Section {
                            if destination.corporate {
                                Label(destination.title, systemImage: "building.2.fill").font(.headline)
                                Text("Fotos pessoais elegíveis serão copiadas para a pasta empresarial privada. Acesso somente do proprietário. Sem catálogo da equipe ou RDO. JPEG até 20 MB. Arquivos históricos já existentes são apenas conferidos.")
                            }
                            Toggle("Liberar cópia offline após verificar", isOn: $release).disabled(progress != nil)
                            Text("Só remove a cópia criada por Disponível offline e conferida byte a byte ou por SHA-256.").font(.footnote)
                        }
                    }
                }
                if let progress {
                    Section {
                        ProgressView(value: Double(progress.processed), total: Double(max(progress.total, 1)))
                        Text("\(progress.processed) de \(progress.total) • \(progress.completed) concluídos")
                        Text("\(progress.ignored) ignorados • \(progress.failures) falhas")
                        if progress.noSpace { Label("Espaço insuficiente", systemImage: "exclamationmark.triangle") }
                        if work == nil {
                            Text(progress.complete ? "Concluído" : (progress.cancelled ? "Interrompido" : "Resultado parcial"))
                                .font(.headline)
                        }
                    }
                }
                if work == nil && !issues.isEmpty {
                    DisclosureGroup("Itens que precisam de atenção") {
                        ForEach(issues) { issue in
                            LabeledContent("Foto \(issue.position)", value: issue.reason)
                        }
                    }
                }
                if work != nil {
                    Button("Cancelar operação", role: .cancel) { work?.cancel() }
                } else if progress?.complete != true {
                    Button(progress == nil ? (batch.offline ? "Guardar originais" : "Continuar") : "Retomar pendentes") {
                        if batch.offline { start() } else { confirmation = true }
                    }.disabled(!batch.offline && destination == nil)
                }
            }
            .navigationTitle(batch.offline ? "Disponível offline" : "Somente na nuvem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fechar") { dismiss() }.disabled(work != nil) }
            .confirmationDialog("Confirmar destino", isPresented: $confirmation, titleVisibility: .visible) {
                Button(destination?.corporate == true ? "Confirmar cópia empresarial privada" : "Confirmar destino") { start() }
                Button("Cancelar", role: .cancel) {}
            } message: {
                if let destination {
                    Text(destination.title + (destination.corporate
                        ? "\nFotos pessoais elegíveis irão para a pasta empresarial. Somente o proprietário terá acesso."
                        : "\nConta pessoal selecionada.") + (release ? "\nLiberar apenas as cópias offline verificadas." : "\nManter as cópias offline."))
                }
            }
        }
        .interactiveDismissDisabled(work != nil)
        .task {
            if !batch.offline { targets = await GalleryStorageTransfer.destinations(batch) }
            checking = false
        }
        .onChange(of: identity.userID) { _, _ in work?.cancel(); dismiss() }
        .onChange(of: phase) { _, next in if next != .active { work?.cancel() } }
        .onDisappear { work?.cancel() }
    }

    private func start() {
        guard work == nil, batch.offline || destination != nil else { return }
        work = Task { @MainActor in
            defer {
                work = nil
                if !batch.offline { NotificationCenter.default.post(name: CloudGalleryCatalog.deliveryChanged, object: nil) }
            }
            var state = GalleryStorageProgress(total: batch.rows.count, completed: done.count)
            issues = []
            progress = state
            let maintenance = GalleryStorageTransfer.Maintenance()
            for (index, row) in batch.rows.enumerated() where !done.contains(row.id) {
                @MainActor func recordIssue(_ reason: String) {
                    issues.append(.init(id: row.id, position: index + 1, reason: reason))
                }
                do {
                    try Task.checkCancellation()
                    try await GalleryStorageTransfer.process(row, batch: batch, destination: destination,
                                                             confirmed: !batch.offline, release: release, maintenance: maintenance)
                    done.insert(row.id)
                    state.completed += 1
                } catch is CancellationError { state.cancelled = true; break }
                catch GalleryOfflineStore.Failure.unsupported {
                    state.ignored += 1
                    recordIssue("Indisponível para esta operação")
                } catch GalleryOfflineStore.Failure.unauthorized {
                    state.failures += 1
                    recordIssue("Acesso não confirmado")
                } catch GalleryOfflineStore.Failure.noSpace {
                    state.noSpace = true
                    state.failures += 1
                    recordIssue("Sem espaço no iPhone")
                    break
                } catch GoogleDriveArchive.ArchiveError.insufficientStorage, OneDriveArchive.Failure.http(507) {
                    state.noSpace = true
                    state.failures += 1
                    recordIssue("Sem espaço no destino")
                    break
                } catch {
                    if Task.isCancelled { state.cancelled = true; break }
                    state.failures += 1
                    if (error as NSError).code == NSFileWriteOutOfSpaceError {
                        state.noSpace = true
                        recordIssue("Sem espaço no iPhone")
                        break
                    }
                    recordIssue("Não foi possível concluir")
                }
                progress = state
                await Task.yield()
            }
            progress = state
        }
    }
}
