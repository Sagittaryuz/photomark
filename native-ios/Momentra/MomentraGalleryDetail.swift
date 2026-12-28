import SwiftUI
import Photos
import CoreLocation

struct MomentraGalleryDetail: View {
    private enum Panel: String, Identifiable {
        case grid, share, information, edit, stamp, text
        var id: Self { self }
    }

    let archive: [GalleryOwnerPhoto]
    let revalidatingPrivateArchive: Bool
    let explainsReadOnlyArchive: Bool
    @ObservedObject private var mapStore: GalleryMapStore
    @StateObject private var reader = GalleryPhotoReader()
    @ObservedObject private var organizationActions = GalleryOrganizationActions.shared
    @ObservedObject private var identity = BusinessIdentity.shared
    @ObservedObject private var accounts = CloudArchiveAccounts.shared
    @Environment(\.scenePhase) private var phase
    @State private var afterInfo: Panel?
    let profiles: [StampProfile]
    let activeProfileID: UUID
    let isFavorite: (GalleryItem) -> Bool
    let favorite: (GalleryItem) async throws -> Void
    let isOwnerFavorite: (GalleryOwnerPhoto) -> Bool
    let favoriteOwner: (GalleryOwnerPhoto) -> Bool
    let onTrash: (GalleryItem) -> Void
    let onSavedCopy: () -> Void
    @State private var items: [GalleryItem]
    @State private var selection: GalleryItem.ID
    @State private var favoriteStates: [GalleryItem.ID: Bool] = [:]
    @State private var ownerFavoriteStates: [String: Bool] = [:]
    @State private var panel: Panel?
    @State private var fullscreen = false
    @State private var zoomed = false
    @State private var busy = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(items: [GalleryItem], initialID: String, archive: [GalleryOwnerPhoto], mapStore: GalleryMapStore, revalidatingPrivateArchive: Bool = false,
         explainsReadOnlyArchive: Bool = false, profiles: [StampProfile], activeProfileID: UUID,
         isFavorite: @escaping (GalleryItem) -> Bool, favorite: @escaping (GalleryItem) async throws -> Void,
         isOwnerFavorite: @escaping (GalleryOwnerPhoto) -> Bool, favoriteOwner: @escaping (GalleryOwnerPhoto) -> Bool,
         onTrash: @escaping (GalleryItem) -> Void, onSavedCopy: @escaping () -> Void) {
        self.archive = archive
        self._mapStore = ObservedObject(wrappedValue: mapStore)
        self.revalidatingPrivateArchive = revalidatingPrivateArchive
        self.explainsReadOnlyArchive = explainsReadOnlyArchive
        self.profiles = profiles
        self.activeProfileID = activeProfileID
        self.isFavorite = isFavorite
        self.favorite = favorite
        self.isOwnerFavorite = isOwnerFavorite
        self.favoriteOwner = favoriteOwner
        self.onTrash = onTrash
        self.onSavedCopy = onSavedCopy
        _items = State(initialValue: GalleryTimelineOrder.indices(for: items.map(\.date)).map { items[$0] })
        _selection = State(initialValue: initialID)
    }

    var body: some View {
        let rows = GalleryCaptureRow.merge(items, archive: permittedArchive)
        let index = rows.firstIndex { $0.id == selection }
        let row = index.map { rows[$0] }
        let current = row?.ordinaryItem
        let isPhoto = row != nil && current?.isVideo != true
        let request = row.flatMap { requestFor($0) }
        let loaded = request != nil && request == reader.request ? reader.loaded : nil
        let failed = request == nil || (reader.request == request && reader.failed)
        VStack(spacing: 0) {
            if !fullscreen {
                GalleryDetailHeader(date: row?.date, position: (index ?? 0) + 1, count: rows.count,
                                    close: { dismiss() }, overview: { panel = .grid }) {
                    if let current { menu(current) }
                }
            }
            TabView(selection: $selection) {
                ForEach(rows) { entry in
                    let active = entry.id == selection
                    Group {
                        if let item = entry.ordinaryItem, item.isVideo {
                            item.preview(active: active)
                        } else {
                            GalleryPhotoViewport(active: active, controlsHidden: $fullscreen, zoomed: $zoomed,
                                image: active ? loaded?.image : nil, failed: failed, retry: { reader.retry += 1 }) {
                                if request != nil { thumbnail(entry) }
                            }
                        }
                    }.tag(entry.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(isPhoto && fullscreen ? .container : [], edges: .all)
            .clipped()
            .modifier(GalleryViewerPull(enabled: phase == .active && panel == nil && !busy && !zoomed,
                                        isPhoto: isPhoto, information: { panel = .information }, close: { dismiss() }))
            .overlay(alignment: .topTrailing) {
                if current?.isVideo == true {
                    button(fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           label: fullscreen ? "Mostrar controles" : "Expandir visualização") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { fullscreen.toggle() }
                    }.padding(12)
                }
            }
            if !fullscreen {
                strip(rows)
                if case .privatePhoto(let entry)? = row, let api = BusinessAPIClient.configured() {
                    let tag = entry.business?.profile ?? UUID(uuidString: entry.organization).map { id in
                        CaptureProfileTag(id: id, name: "Organização", organizationID: id, scope: "organization")
                    }
                    HStack(spacing: 4) {
                        OrganizationPhotoTools(organizationID: entry.organization, expectedUser: entry.owner,
                                               photoID: entry.id, date: entry.photo.date, profile: tag) {
                            try await entry.bytes(api: api, priority: .original)
                        }.id(entry.id)
                        let starred = ownerFavoriteStates[entry.favoriteKey] ?? isOwnerFavorite(entry)
                        grouped(starred ? "heart.fill" : "heart", label: starred ? "Remover dos favoritos" : "Favoritar",
                                tint: starred ? .yellow : .primary) {
                            if favoriteOwner(entry) { ownerFavoriteStates[entry.favoriteKey] = !starred }
                            else { message = "Não foi possível confirmar o acesso ao acervo." }
                        }
                        informationButton
                    }.modifier(GalleryControlSurface(rounded: true, interactive: false)).padding(8)
                } else if isPhoto { controls(current) }
                else if let current { footer(current) }
            }
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .onChange(of: selection) { _, _ in zoomed = false }
        .task(id: identity.userID) {
            if items.contains(where: \.hasOrganizationScope) { await organizationActions.refresh() }
        }
        .task(id: request) {
            await reader.load(request) {
                guard let row else { throw CancellationError() }
                return try await GalleryOpenedPhoto.read(row)
            }
        }
        .onChange(of: identity.userID) { _, _ in dismiss() }
        .onChange(of: rows.map(\.id)) { _, ids in
            if phase == .active && !revalidatingPrivateArchive && !ids.contains(selection) { dismiss() }
        }
        .onChange(of: revalidatingPrivateArchive) { _, revalidating in
            if phase == .active && !revalidating && !rows.contains(where: { $0.id == selection }) { dismiss() }
        }
        .sheet(item: $panel, onDismiss: { panel = afterInfo; afterInfo = nil }) { route in
            if route == .grid {
                GalleryDetailGrid(items: rows, choose: { selection = $0.id }) { thumbnail($0) }
            } else if route == .information, isPhoto, let row {
                GalleryPhotoInformation(photo: loaded, date: row.date, origin: current?.displaySource ?? archiveOrigin(row),
                    profile: current?.profile, allowsExternalSearch: current?.personalPinKey != nil,
                    indexedLocation: informationLocation(for: row), failed: failed, retry: { reader.retry += 1 }) { controls(current) }
            } else if let current {
                if (route == .edit || route == .stamp) && !organizationActions.canModify(current) {
                    ContentUnavailableView("Ação não autorizada", systemImage: "lock")
                } else {
                    sheet(route, item: current)
                }
            }
        }
        .alert("Photomark", isPresented: Binding(get: { message != nil && panel == nil },
                                                set: { if !$0, panel == nil { message = nil } })) {
            Button("OK") { FotomarcoHaptics.play(.gallery); message = nil }
        } message: { Text(message ?? "") }
    }

    private var permittedArchive: [GalleryOwnerPhoto] {
        guard phase == .active, identity.emailVerified else { return [] }
        return archive.filter { $0.owner == identity.userID }
    }

    private func informationLocation(for row: GalleryCaptureRow) -> GalleryMapRecord? {
        switch row {
        case .ordinary(let item):
            return mapStore.records.first { $0.id == item.mapRecordKey }
        case .privatePhoto(let entry):
            guard let point = entry.photo.location else { return nil }
            return GalleryMapRecord(id: entry.id, latitude: point.latitude, longitude: point.longitude)
        }
    }

    private func requestFor(_ row: GalleryCaptureRow) -> GalleryPhotoReader.Request? {
        guard phase == .active, row.ordinaryItem?.isVideo != true else { return nil }
        let destinations = accounts.accounts.map(\.id)
        var version: String?
        switch row {
        case .privatePhoto(let entry):
            guard identity.emailVerified, identity.userID == entry.owner else { return nil }
            version = entry.photo.fileID + "/" + entry.photo.sha256
        case .ordinary(let item):
            if case .cloud(let cloud) = item.source {
                guard destinations.contains(cloud.destination) else { return nil }
                version = cloud.catalogEntry.revision
            }
        }
        return .init(storage: row.ordinaryItem?.storageID ?? row.id, version: version,
                     destinations: destinations, owner: identity.userID, retry: reader.retry)
    }

    @ViewBuilder private func thumbnail(_ row: GalleryCaptureRow) -> some View {
        switch row {
        case .ordinary(let item): item.thumbnail()
        case .privatePhoto(let entry):
            if phase == .active, identity.emailVerified, identity.userID == entry.owner,
               let api = BusinessAPIClient.configured() {
                OwnerArchiveImage(api: api, organizationID: entry.organization, ownerID: entry.owner,
                                  photo: entry.photo, thumbnail: true, business: entry.business).id(entry.id)
            }
        }
    }

    private func archiveOrigin(_ row: GalleryCaptureRow) -> String {
        guard case .privatePhoto(let entry) = row else { return "" }
        if let business = entry.business { return StorageProviderPresentation.title(business.provider) + " • Organização" }
        return "Google Drive • Acervo privado"
    }

    private func strip(_ rows: [GalleryCaptureRow]) -> some View {
        GalleryFilmstrip(items: rows, selection: $selection, overlayBackground: true, date: { $0.date }) { thumbnail($0) }
            .environment(\.layoutDirection, .leftToRight)
    }

    private func present(_ next: Panel, for item: GalleryItem? = nil) {
        func show() {
            if panel == .information { afterInfo = next; panel = nil }
            else { panel = next }
        }
        guard let item, item.hasOrganizationScope, next == .edit || next == .stamp else { show(); return }
        guard !busy, organizationActions.canModify(item) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await GalleryOrganizationActions.requireModification(of: item)
                guard selection == item.id, phase == .active else { return }
                show()
            } catch {
                message = "Somente proprietários e administradores podem editar fotos da organização."
                await organizationActions.refresh()
            }
        }
    }

    @ViewBuilder private func controls(_ item: GalleryItem?) -> some View {
        if let item { footer(item) }
        else {
            VStack(spacing: 3) {
                informationButton.padding(6).modifier(GalleryControlSurface(rounded: true))
                if explainsReadOnlyArchive {
                    Text("Acervo privado · somente leitura")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(8)
        }
    }

    private var informationButton: some View {
        grouped(panel == .information ? "info.circle.fill" : "info.circle", label: "Informações",
                tint: panel == .information ? .yellow : .primary) {
            panel = panel == .information ? nil : .information
        }.accessibilityAddTraits(panel == .information ? .isSelected : [])
    }

    private func menu(_ item: GalleryItem) -> some View {
        Menu {
            if case .capture = item.source {
                Button { saveToPhotos(item) } label: { Label("Salvar no Fotos", systemImage: "square.and.arrow.down") }
            }
            Button { panel = .information } label: { Label("Informações", systemImage: "info.circle") }
            if !item.isVideo {
                Button { panel = .text } label: { Label("Ler texto da foto", systemImage: "text.viewfinder") }
            }
            if organizationActions.canModify(item) {
                Button { present(.edit, for: item) } label: {
                    Label(item.isVideo ? "Editar vídeo" : "Editar foto", systemImage: "slider.horizontal.3")
                }
                if !item.isVideo && !item.hasOrganizationScope {
                    Button { present(.stamp, for: item) } label: { Label("Adicionar carimbo", systemImage: "seal") }
                }
            }
        } label: { icon("ellipsis").modifier(GalleryControlSurface(rounded: true)) }
            .accessibilityLabel("Mais opções")
            .disabled(busy)
    }

    private func footer(_ item: GalleryItem) -> some View {
        let starred = favoriteStates[item.id] ?? isFavorite(item)
        return HStack(spacing: 8) {
            button("square.and.arrow.up", label: "Compartilhar") { present(.share) }
            Spacer(minLength: 1)
            HStack(spacing: 4) {
                if organizationActions.canModify(item) {
                    grouped(starred ? "heart.fill" : "heart", label: starred ? "Remover dos favoritos" : "Favoritar",
                            tint: starred ? .yellow : .primary) { markFavorite(item, starred: starred) }
                        .disabled(!item.canFavorite)
                }
                informationButton
                if organizationActions.canModify(item) {
                    grouped("slider.horizontal.3", label: item.isVideo ? "Editar vídeo" : "Editar foto") { present(.edit, for: item) }
                }
            }
            .padding(.horizontal, 4).modifier(GalleryControlSurface(rounded: true, interactive: false))
            Spacer(minLength: 1)
            if organizationActions.canModify(item), item.canTrash {
                GalleryTrashButton(label: "Excluir captura", message: item.trashMessage) { trash(item) }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.vertical, 7)
        .disabled(busy)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.body.weight(.semibold))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func grouped(_ name: String, label: String, tint: Color = .primary,
                         action: @escaping () -> Void) -> some View {
        Button(action: { FotomarcoHaptics.play(.gallery); action() }) { icon(name).foregroundStyle(tint) }.accessibilityLabel(label)
    }

    private func button(_ name: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: { FotomarcoHaptics.play(.gallery); action() }) { icon(name).modifier(GalleryControlSurface(rounded: true)) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    @ViewBuilder private func sheet(_ route: Panel, item: GalleryItem) -> some View {
        switch route {
        case .grid:
            GalleryDetailGrid(items: items, choose: { selection = $0.id }) { $0.thumbnail() }
        case .share:
            GalleryShareComposer(items: items, current: item, copyWithProgress: { item, directory, progress in
                try await item.copy(to: directory, progress: progress)
            }, onSuccess: { panel = nil }) { $0.thumbnail() }
        case .information:
            NavigationStack {
                GalleryItemInformation(item: item)
                    .navigationTitle("Informações")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Concluído") { FotomarcoHaptics.play(.gallery); panel = nil } }
            }
        case .edit:
            if item.isVideo {
                GalleryVideoStampEditor(item: item, profiles: item.hasOrganizationScope ? profiles.filter { $0.id == item.profile?.id } : profiles,
                                        activeProfileID: activeProfileID) { url, profile in
                    let file = OriginalFile(url: url, isVideo: true, isProcessed: true, date: item.date)
                    let tag = item.hasOrganizationScope ? item.profile : CaptureProfileTag(id: profile.id, name: profile.name)
                    let copy = GalleryItem(source: .capture(file), date: item.date, profile: tag)
                    items.append(copy)
                    selection = copy.id
                    panel = nil
                    onSavedCopy()
                }
            } else {
                MomentraPhotoEditor(load: {
                    try await GalleryOrganizationActions.requireModification(of: item)
                    return try await item.input()
                }, date: item.date, profile: item.profile,
                    stampProfiles: item.hasOrganizationScope ? [] : profiles,
                    authorizeSave: { try await GalleryOrganizationActions.requireModification(of: item) }) { url in
                    let file = OriginalFile(url: url, isVideo: false, isProcessed: true, date: item.date)
                    let copy = GalleryItem(source: .capture(file), date: item.date, profile: item.profile)
                    items.append(copy)
                    selection = copy.id
                    onSavedCopy()
                }
            }
        case .stamp:
            NavigationStack {
                GalleryItemStamp(item: item, profiles: profiles) {
                    onSavedCopy()
                    message = "Cópia com carimbo criada em Capturas."
                    panel = nil
                }
            }
        case .text:
            NavigationStack {
                GalleryLoadedText(item: item)
                    .navigationTitle("Texto da foto").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Concluído") { FotomarcoHaptics.play(.gallery); panel = nil } }
            }
        }
    }

    private func markFavorite(_ item: GalleryItem, starred: Bool) {
        guard !busy, item.canFavorite else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await favorite(item); favoriteStates[item.id] = !starred }
            catch { message = "Não foi possível atualizar os favoritos." }
        }
    }

    private func trash(_ item: GalleryItem) {
        guard !busy, item.canTrash else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await item.moveToTrash()
                onTrash(item)
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    items.remove(at: index)
                    if items.isEmpty { dismiss() }
                    else if selection == item.id { selection = items[min(index, items.count - 1)].id }
                }
            } catch {
                if (error as NSError).code != PHPhotosError.Code.userCancelled.rawValue {
                    message = "Não foi possível mover o item para a lixeira. Verifique as permissões e os envios pendentes."
                }
            }
        }
    }

    private func saveToPhotos(_ item: GalleryItem) {
        guard !busy, case .capture(let capture) = item.source else { return }
        busy = true
        Task {
            defer { busy = false }
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard access == .authorized || access == .limited else {
                message = "Permita o acesso ao Fotos nos Ajustes do iPhone."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: item.isVideo ? .video : .photo,
                                                                  fileURL: capture.url, options: nil)
                }
                message = "Arquivo salvo no Fotos."
            } catch { message = "Não foi possível salvar a captura no Fotos." }
        }
    }
}

private struct GalleryItemInformation: View {
    let item: GalleryItem
    @State private var details: GalleryFileInformation?

    var body: some View {
        Form {
            LabeledContent("Origem", value: item.displaySource)
            LabeledContent("Tipo", value: item.isVideo ? "Vídeo" : "Foto")
            if item.isVideo && item.hasOrganizationScope {
                Text("O envio pode ser acompanhado em Sincronização. Para reproduzir no Photomark, é necessária uma cópia disponível neste aparelho.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let date = item.date { LabeledContent("Data", value: date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(GalleryDateSelection.brazilianLocale))) }
            if let profile = item.profile { LabeledContent("Perfil", value: profile.name) }
            if let originalDate = details?.originalDate { LabeledContent("Data original", value: originalDate) }
            if let dimensions = details?.dimensions { LabeledContent("Dimensões", value: dimensions) }
            if let size = details?.size { LabeledContent("Tamanho", value: size) }
            if let point = details?.location?.coordinate {
                LabeledContent("Coordenadas", value: String(format: "%.6f, %.6f", point.latitude, point.longitude))
            }
        }
        .task(id: item.id) {
            if let input = try? await item.input() { details = GalleryFileInformation(url: input.url) }
        }
    }
}

private struct GalleryLoadedText: View {
    let item: GalleryItem
    @State private var input: PhotoEditorInput?
    @State private var failed = false

    var body: some View {
        Group {
            if let input { CaptureTextPanel(url: input.url) }
            else if failed { ContentUnavailableView("Foto indisponível", systemImage: "photo.badge.exclamationmark") }
            else { ProgressView("Abrindo foto…") }
        }
        .task(id: item.id) {
            do { input = try await item.input() }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct GalleryItemStamp: View {
    let item: GalleryItem
    let profiles: [StampProfile]
    let didSave: () -> Void
    @State private var profileID: UUID?
    @State private var saving = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Picker("Perfil do carimbo", selection: $profileID) {
                Text("Selecione").tag(UUID?.none)
                ForEach(profiles) { profile in
                    Text(profile.name.isEmpty ? "Sem nome" : profile.name).tag(Optional(profile.id))
                }
            }
            Button("Adicionar carimbo em uma cópia") { FotomarcoHaptics.play(.gallery); save() }
                .disabled(saving || item.date == nil || profileID == nil)
            if saving { ProgressView("Aplicando carimbo…") }
            if item.date == nil { Text("A data da foto não está disponível.").font(.footnote) }
        }
        .onAppear { profileID = item.profile?.id ?? profiles.first?.id }
        .navigationTitle("Adicionar carimbo").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Cancelar") { FotomarcoHaptics.play(.gallery); dismiss() }.disabled(saving) }
        .interactiveDismissDisabled(saving)
        .alert("Não foi possível criar a cópia com carimbo", isPresented: $failed) {
            Button("OK", role: .cancel) { FotomarcoHaptics.play(.gallery) }
        }
    }

    private func save() {
        guard !saving, let date = item.date, let profile = profiles.first(where: { $0.id == profileID }) else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let input = try await item.input()
                _ = try await GalleryPhotoActions.copyWithStamp(url: input.url, date: date, profile: profile)
                didSave()
            } catch { failed = true }
        }
    }
}
