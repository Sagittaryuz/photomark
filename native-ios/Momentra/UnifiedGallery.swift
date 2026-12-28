import SwiftUI
import Photos
import UniformTypeIdentifiers
import UIKit

struct OriginalsView: View {
    @ObservedObject var stampProfiles: StampProfilesStore
    var entryProgress: CGFloat = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var storageBandHeight = 44.0
    @StateObject private var archive = CloudArchiveAccounts.shared
    @ObservedObject private var organizationActions = GalleryOrganizationActions.shared
    @StateObject private var mapStore = GalleryMapStore()
    @AppStorage("native.gallery.favoriteCaptureKeys") private var captureFavorites = Data()
    @AppStorage("native.gallery.favoriteCloudKeys") private var cloudFavorites = Data()
    @AppStorage("native.gallery.favoriteOwnerKeys.v1") private var ownerFavorites = Data()
    @AppStorage(GallerySharedFilters.defaultsKey) private var persistedFilters = Data()
    @State private var deviceFavorites: [String: Bool] = [:]
    @State private var local: [GalleryItem] = []
    @State private var trackedPhotos: [GalleryItem] = []
    @State private var localTrash: [GalleryItem] = []
    @State private var businessVideoAccess = BusinessVideoAccess()
    @State private var remote: [GalleryItem] = []
    @State private var remoteTrash: [GalleryItem] = []
    @State private var cloudPages: [CloudDeliveryPlan.Destination: GalleryCloudItem.Page] = [:]
    @ObservedObject private var business = BusinessIdentity.shared
    @State private var ownerPhotos: [GalleryOwnerPhoto] = []
    @State private var storageBatch: GalleryStorageBatch?
    @State private var ownerDetail: GalleryOwnerPhoto?
    @State private var loadedArchive: GalleryArchiveRequest?
    @State private var ownerLoading = false
    @State private var ownerFailure: String?
    private var ownerError: Bool { ownerFailure != nil }
    @State private var ownerActivation = 0
    @State private var ownerLoadID = UUID()
    @State private var visibleIDs: Set<String> = []
    @State private var ownerAPI = BusinessAPIClient.configured()
    @State private var projection = GalleryProjection()
    @State private var projectionVersion = 0
    @State private var mapRetryVersion = 0
    @State private var mapFrameGeneration = 0
    @State private var mapLookup = PhotoProfileLookup()
    @State private var catalogLoaded = false
    @State private var cloudRefresh = 0
    @State private var cloudActivation = 0
    @State private var cloudSyncing = false
    @State private var quotaSyncing = false
    @State private var tab: Tab = .captures
    @State private var origin: GalleryOrigin?
    @State private var destination: CloudDeliveryPlan.Destination?
    @State private var uploadFilter: GalleryUploadFilter = .all
    @State private var pendingUploadIDs = Set<UUID>()
    @State private var profile: UUID?
    @State private var profileScope: StampProfilesStore.Scope?
    @State private var historicalScope: String?
    @State private var dateFilter: GalleryDateFilter? = .today()
    @State private var followsToday = true
    @State private var visibleHistoryCount = 90
    @State private var manualRefreshGeneration = 0
    @State private var showsManualRefresh = false
    @State private var showDateFilter = false
    @State private var columns = 3
    @State private var selecting = false
    @State private var selected: Set<GalleryItem.ID> = []
    @State private var pane: Pane?
    @State private var detail: GalleryItem?
    @State private var trashItem: GalleryItem?
    @State private var shared: GalleryShareReview?
    @State private var shareProgress: GalleryShareProgress?
    @State private var confirmBatch = false
    @State private var migrationPlan: GalleryMigrationPlan?
    @State private var migrationProgress: GalleryShareProgress?
    @State private var bulkPlan: GalleryBulkTrashPlan?
    @State private var showBulkConfirmation = false
    @State private var bulkConfirmation = ""
    @State private var busy = false
    @State private var loading = false
    @State private var message: String?
    @State private var cloudError = false
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var reloadVersion = 0
    @State private var loadedLocalVersion: Int?
    @State private var scrollRequest = 0
    @State private var galleryVisible = false
    @GestureState(resetTransaction: Transaction(animation: .interactiveSpring(response: 0.30, dampingFraction: 1)))
    private var headerDrag = CGSize.zero
    @State private var gridDrag: CGFloat = 0
    @State private var galleryExit: ExitDirection?
    @State private var galleryFooterHeight: CGFloat = 74

    init(stampProfiles: StampProfilesStore, entryProgress: CGFloat = 0) {
        self._stampProfiles = ObservedObject(wrappedValue: stampProfiles)
        self.entryProgress = entryProgress
        guard let saved = GallerySharedFilters.decode(UserDefaults.standard.data(forKey: GallerySharedFilters.defaultsKey) ?? Data()) else { return }
        _dateFilter = State(initialValue: saved.resolvedDate())
        _followsToday = State(initialValue: saved.followsToday)
        _origin = State(initialValue: saved.origin.flatMap(GalleryOrigin.init(rawValue:)))
        _destination = State(initialValue: saved.destination)
        _uploadFilter = State(initialValue: GalleryUploadFilter(rawValue: saved.upload) ?? .all)
        _profile = State(initialValue: saved.profile)
        _profileScope = State(initialValue: saved.profileScope.flatMap(StampProfilesStore.Scope.init(rawValue:)))
        _historicalScope = State(initialValue: saved.historicalScope)
    }

    private var sharedFilters: GallerySharedFilters {
        GallerySharedFilters(date: dateFilter, followsToday: followsToday, origin: origin?.rawValue,
            destination: destination, upload: uploadFilter.rawValue, profile: profile,
            profileScope: profileScope?.rawValue, historicalScope: historicalScope)
    }

    private typealias ExitDirection = GalleryPull.Direction

    private enum Tab: String, CaseIterable {
        case captures = "Capturas", favorites = "Favoritos", map = "Mapa", trash = "Lixeira"

        var icon: String {
            switch self {
            case .captures: "photo.on.rectangle"
            case .favorites: "heart.fill"
            case .map: "map.fill"
            case .trash: "trash"
            }
        }
    }

    private enum Pane: String, Identifiable {
        case search, selection, shareSelection
        var id: Self { self }
    }

    private struct GalleryProjection {
        var items: [GalleryItem] = []
        var mapHistory: [GalleryItem] = []
        var sections: [GalleryGroup<GalleryCaptureRow>] = []
        var rows: [GalleryCaptureRow] = []
        var total = 0
        var latest: Date?
        var hasOlderItems = false
    }

    private var archiveRequest: GalleryArchiveRequest? {
        scenePhase == .active ? archiveScope : nil
    }

    private var archiveScope: GalleryArchiveRequest? {
        let provider: CloudDeliveryPlan.Provider? = origin == .google ? .googleDrive : (origin == .oneDrive ? .oneDrive : nil)
        return GalleryArchiveRequest(user: business.userID, verified: business.emailVerified,
            profileUser: stampProfiles.organizationIdentityUserID,
            profiles: Set(stampProfiles.organizationProfiles.map(\.id)),
            selected: profile, corporate: profileScope == .organization && historicalScope == nil,
            eligible: (tab == .captures || tab == .map || tab == .favorites) && destination == nil &&
                origin != .local && uploadFilter != .pending,
            refresh: manualRefreshGeneration, activation: ownerActivation, provider: provider)
    }

    private struct BusinessCatalogIncomplete: Error {}

    @MainActor private func loadOwnerArchive(_ request: GalleryArchiveRequest?) async {
        guard scenePhase == .active, archiveRequest == request, !Task.isCancelled else { return }
        if request != nil, loadedArchive == request, !ownerError { return }
        if request == nil, loadedArchive == nil, !ownerLoading, !ownerError { return }
        let loadID = UUID()
        ownerLoadID = loadID
        if request?.sharesScope(with: loadedArchive) != true {
            ownerDetail = nil
            ownerPhotos = []
            loadedArchive = nil
        }
        ownerFailure = nil
        ownerLoading = false
        updateProjection()
        guard let request, let api = ownerAPI else { return }
        ownerLoading = true
        defer { if !Task.isCancelled && ownerLoadID == loadID && archiveRequest == request { ownerLoading = false } }
        var step = "sessão"
        do {
            let token = try await business.verifiedToken(expectedUserID: request.owner)
            step = "perfis"
            let organizations = try await retryRead {
                try await api.myOrganizations(token: token).organizations
            }
            guard !Task.isCancelled, archiveRequest?.accepts(request, currentLoad: ownerLoadID, responseLoad: loadID) == true else { return }
            if ownerPhotos.contains(where: { row in
                guard let org = organizations.first(where: { $0.id.lowercased() == row.organization.lowercased() }) else { return true }
                if row.business != nil {
                    return !request.permitsBusiness(org) || !row.allowed(by: request)
                }
                return !request.permits(org)
            }) {
                ownerDetail = nil
                ownerPhotos = []
                loadedArchive = nil
                updateProjection()
            }
            step = "lista"
            var photos: [GalleryOwnerPhoto] = []
            let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let references = try BusinessCloudOnlyIndex(root: root).list(expectedUserID: request.owner,
                                                                           organizations: request.organizations)
            for organization in organizations {
                guard !Task.isCancelled, archiveRequest?.accepts(request, currentLoad: ownerLoadID, responseLoad: loadID) == true else { return }
                if request.permits(organization) {
                    let page = try await retryRead {
                        try await api.ownerPhotos(organizationID: organization.id, token: token)
                    }
                    photos += page.map { GalleryOwnerPhoto(organization: organization.id, owner: request.owner, photo: $0) }
                }
                guard request.permitsBusiness(organization), let orgID = UUID(uuidString: organization.id) else { continue }
                let scoped = references.filter { $0.organizationID == orgID &&
                    (request.provider == nil || $0.provider == request.provider) &&
                    !FileManager.default.fileExists(atPath: root.appendingPathComponent("Processed")
                        .appendingPathComponent($0.id.uuidString + ".jpg").path) }
                if scoped.isEmpty { continue }
                var cursor = "", seen = Set<String>(), team: [BusinessAPIClient.TeamPhoto] = []
                repeat {
                    try Task.checkCancellation()
                    let page = try await retryRead {
                        try await api.listTeamPhotos(organizationID: organization.id, cursor: cursor, token: token)
                    }
                    guard page.photos.count <= 200 else { throw BusinessAPIClient.Failure.invalidResponse }
                    team.append(contentsOf: page.photos)
                    cursor = page.nextCursor
                    guard cursor.isEmpty || seen.insert(cursor).inserted else { throw BusinessAPIClient.Failure.invalidResponse }
                } while !cursor.isEmpty
                let matched = try BusinessCloudOnlyCatalog.matched(scoped, photos: team, userID: request.owner,
                    organizationID: orgID)
                if matched.count != scoped.count {
                    let unmatched = Set(scoped.map(\.id)).subtracting(matched.map(\.id))
                    ownerPhotos.removeAll { row in
                        guard let reference = row.business else { return false }
                        return reference.organizationID == orgID && unmatched.contains(reference.id)
                    }
                    if let detail = ownerDetail, !ownerPhotos.contains(where: { $0.id == detail.id }) { ownerDetail = nil }
                    updateProjection()
                    throw BusinessCatalogIncomplete()
                }
                for reference in matched {
                    guard let row = GalleryOwnerPhoto.fromBusiness(reference) else { throw BusinessAPIClient.Failure.invalidResponse }
                    photos.append(row)
                }
            }
            guard !Task.isCancelled, archiveRequest?.accepts(request, currentLoad: ownerLoadID, responseLoad: loadID) == true else { return }
            ownerPhotos = try GalleryOwnerPhoto.unique(photos)
            if let detail = ownerDetail, !ownerPhotos.contains(where: { $0.key(thumbnail: false) == detail.key(thumbnail: false) }) {
                ownerDetail = nil
            }
            loadedArchive = request
            updateProjection()
            if !selecting && openedAtNewest { scrollRequest += 1 }
            var storedLocations: [GalleryOwnerPhoto] = []
            for row in ownerPhotos where row.photo.location == nil {
                guard !Task.isCancelled else { return }
                let hydrated = await row.withStoredLocation()
                if hydrated.photo.location != nil { storedLocations.append(hydrated) }
            }
            guard !Task.isCancelled, archiveRequest?.accepts(request, currentLoad: ownerLoadID, responseLoad: loadID) == true else { return }
            if !storedLocations.isEmpty { applyOwnerLocations(storedLocations) }
        } catch {
            guard !Task.isCancelled, archiveRequest?.accepts(request, currentLoad: ownerLoadID, responseLoad: loadID) == true else { return }
            let transient = (error as? URLError).map {
                [.resourceUnavailable, .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost].contains($0.code)
            } ?? (error is GalleryPreviewQueue.Throttled || error is BusinessCatalogIncomplete)
            if !transient || step == "sessão" || request.canRetain(loadedArchive) == false {
                ownerDetail = nil
                ownerPhotos = []
                loadedArchive = nil
                updateProjection()
            }
            switch error {
            case is BusinessCatalogIncomplete: ownerFailure = "Uma foto empresarial ainda não pôde ser confirmada. Tente novamente."
            case is GalleryPreviewQueue.Throttled: ownerFailure = "Limite temporário (\(step), 429). Aguarde um minuto."
            case BusinessAPIClient.Failure.unauthorized: ownerFailure = "Acesso não autorizado (\(step))."
            case BusinessAPIClient.Failure.invalidResponse: ownerFailure = "Resposta inválida (\(step))."
            case let e as URLError where e.code == .resourceUnavailable: ownerFailure = "Serviço indisponível (\(step), 503)."
            default: ownerFailure = "Não foi possível consultar \(step)."
            }
        }
    }

    @MainActor private func retryRead<T>(_ read: () async throws -> T) async throws -> T {
        do { return try await read() }
        catch let error as URLError where error.code == .resourceUnavailable {
            try await Task.sleep(for: .seconds(2))
            return try await read()
        }
    }

    @ViewBuilder private func ownerImage(_ row: GalleryOwnerPhoto, thumbnail: Bool) -> some View {
        if row.allowed(by: archiveRequest), archiveRequest?.canRetain(loadedArchive) == true,
           let api = ownerAPI {
            OwnerArchiveImage(api: api, organizationID: row.organization, ownerID: row.owner,
                              photo: row.photo, thumbnail: thumbnail, business: row.business)
                .id(row.id)
        }
    }

    @ViewBuilder private func captureTile(_ row: GalleryCaptureRow) -> some View {
        switch row {
        case .ordinary(let item): tile(item)
        case .privatePhoto(let entry):
            let origin: GalleryOrigin = entry.business?.provider == .oneDrive ? .oneDrive : .google
            Color.black.overlay { ownerImage(entry, thumbnail: true) }.clipped()
                .overlay(alignment: .topTrailing) {
                    GalleryStorageBadges(badges: [.init(id: "private", origin: origin, label: origin.title)],
                                         captureID: nil)
                }
        }
    }

    private func applyOwnerLocations(_ locations: [GalleryOwnerPhoto]) {
        let cached = Dictionary(locations.map { ($0.key(thumbnail: false), $0) }, uniquingKeysWith: { current, _ in current })
        ownerPhotos = ownerPhotos.map { row in
            guard row.photo.location == nil else { return row }
            return cached[row.key(thumbnail: false)] ?? row
        }
        updateProjection()
    }

    private var mapOwnerPhotos: [GalleryOwnerPhoto] {
        let request = archiveRequest
        guard request?.canRetain(loadedArchive) == true else { return [] }
        let deviceBusiness = origin == nil ? Set((local + trackedPhotos).compactMap { item -> String? in
            switch item.source {
            case .device: break
            case .capture(let file) where file.isProcessed: break
            default: return nil
            }
            guard item.profile?.scope == "organization", let org = item.profile?.organizationID,
                  let id = item.captureIDForUpload else { return nil }
            return org.uuidString + "/" + id.uuidString
        }) : []
        return ownerPhotos.filter { row in
            guard row.allowed(by: request) else { return false }
            guard let reference = row.business else { return true }
            return !deviceBusiness.contains(reference.organizationID.uuidString + "/" + reference.id.uuidString)
        }
    }

    private func openRow(_ row: GalleryCaptureRow) {
        switch row {
        case .ordinary(let item): open(item)
        case .privatePhoto(let entry):
            if entry.allowed(by: archiveRequest), archiveRequest?.canRetain(loadedArchive) == true { ownerDetail = entry }
        }
    }

    private func openPrivateMapPhoto(_ photo: GalleryOwnerPhoto) {
        let request = archiveRequest
        guard request?.canRetain(loadedArchive) == true, photo.allowed(by: request) else { return }
        if let copy = photo.localStampedCopy(in: local, request: request) {
            open(copy)
        } else {
            openRow(.privatePhoto(photo))
        }
    }

    private func viewer(_ items: [GalleryItem], initialID: String) -> some View {
        let request = archiveRequest
        let archive = tab == .map ? mapOwnerPhotos : projection.rows.compactMap { row -> GalleryOwnerPhoto? in
            guard case .privatePhoto(let entry) = row, entry.allowed(by: request),
                  request?.canRetain(loadedArchive) == true else { return nil }
            return entry
        }
        let revalidating = archiveScope?.sharesScope(with: loadedArchive) == true &&
            request?.canRetain(loadedArchive) != true
        return MomentraGalleryDetail(items: items, initialID: initialID, archive: archive, mapStore: mapStore,
                                  revalidatingPrivateArchive: revalidating, explainsReadOnlyArchive: tab == .map,
                                  profiles: stampProfiles.availableProfiles, activeProfileID: stampProfiles.selected.id,
                                  isFavorite: isFavorite, favorite: toggleFavorite,
                                  isOwnerFavorite: isOwnerFavorite, favoriteOwner: toggleOwnerFavorite,
                                  onTrash: { item in
                                      local.removeAll { $0.storageID == item.storageID }
                                      trackedPhotos.removeAll { $0.storageID == item.storageID }
                                      remote.removeAll { $0.storageID == item.storageID }
                                      updateProjection()
                                      if item.origin != .local { cloudRefresh += 1 }
                                  },
                                  onSavedCopy: { reloadVersion += 1 })
    }

    private func updateProjection() {
        let source = (tab == .trash ? localTrash + remoteTrash : local + trackedPhotos + remote).filter(videoIsVisible)
        let captures = tab == .favorites ? Self.decode(captureFavorites) : []
        let cloud = tab == .favorites ? Self.decode(cloudFavorites) : []
        let owner = tab == .favorites ? Self.decode(ownerFavorites) : []
        let ambiguous = profile.map { id in stampProfiles.profiles.contains { $0.id == id } && stampProfiles.organizationProfiles.contains { $0.id == id } } ?? false
        let permittedArchive = mapOwnerPhotos
        let privateRows = permittedArchive.filter {
            (dateFilter?.includes($0.photo.date) ?? true) && (tab != .favorites || owner.contains($0.favoriteKey))
        }
        // A private row that is not a favorite must not suppress an older
        // independently favorited account copy in the Favorites tab.
        let ordinary = GalleryCaptureRow.excludingVerifiedFiles(source,
            archive: tab == .favorites ? privateRows : permittedArchive)
        let history = GalleryItem.grouped(ordinary, origin: origin, profile: profile, destination: destination,
                                          profileScope: historicalScope ?? profileScope?.rawValue ?? (ambiguous ? "unknown" : nil),
                                          requiresKnownScope: ambiguous || historicalScope != nil).filter {
            (tab != .favorites || $0.isFavorite(in: captures, cloud: cloud, device: deviceFavorites)) &&
            uploadFilter.includes($0, pendingIDs: pendingUploadIDs)
        }
        let items = history.filter { dateFilter?.includes($0.date) ?? true }
        let rows = GalleryCaptureRow.merge(items, archive: privateRows)
        let shown = tab == .captures ? GalleryCaptureRow.visible(rows, limit: visibleHistoryCount) : rows
        let sections = GalleryGrouping.groups(shown, date: \.date, profile: { _ in nil }).reversed().map {
            GalleryGroup(date: $0.date, profile: nil, items: $0.items, showsProfile: false)
        }
        projection = GalleryProjection(items: rows.compactMap(\.ordinaryItem), mapHistory: tab == .map ? history : [],
            sections: sections, rows: rows,
            total: rows.count, latest: rows.last?.date, hasOlderItems: shown.count < rows.count)
        projectionVersion += 1
    }

    private func refreshToday() {
        guard followsToday else { return }
        let today = GalleryDateFilter.today()
        if dateFilter != today { dateFilter = today }
    }

    private var editableDateFilter: Binding<GalleryDateFilter?> {
        Binding(get: { dateFilter }, set: { value in
            followsToday = value?.isToday() == true
            dateFilter = followsToday ? .today() : value
        })
    }

    var body: some View {
        GeometryReader { geometry in
            let galleryDrag: CGSize = reduceMotion || busy || selecting ? .zero :
                (gridDrag > 0 ? CGSize(width: gridDrag, height: 0) : headerDrag)
            let distance = max(abs(galleryDrag.width), abs(galleryDrag.height))
            let dragOpacity = 1 - min(0.22, Double(distance) / 650)
            galleryContent
                .blur(radius: reduceMotion ? 0 : !galleryVisible || galleryExit != nil ? 16 : min(9, distance / 20))
                .opacity(reduceMotion ? 1 : !galleryVisible || galleryExit != nil ? 0 : dragOpacity)
                .offset(x: galleryExit == .right ? geometry.size.width + 30 :
                            (!galleryVisible && !reduceMotion ? CameraHorizontalSwipe.entryOffset(width: geometry.size.width, progress: entryProgress) : galleryDrag.width),
                        y: galleryExit == .down ? geometry.size.height + 30 : galleryDrag.height)
                .allowsHitTesting(galleryExit == nil)
        }
        .overlay { if let shareProgress { GalleryShareProgressOverlay(progress: shareProgress) } }
        .overlay { if let migrationProgress { GalleryMigrationProgress(progress: migrationProgress) } }
        .modifier(CameraAwakeProbe(identifier: "debug.gallery.screen-awake"))
        .presentationBackground(.clear)
        .task {
            guard !galleryVisible else { return }
            refreshToday()
            updateProjection()
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0)) { galleryVisible = true }
        }
    }

    private var galleryContent: some View {
        let items = projection.items
        return galleryObserved(items: items)
        .sheet(isPresented: $showDateFilter) { GalleryDateFilterView(filter: editableDateFilter) }
        .onChange(of: captureFavorites) { _, _ in if tab == .favorites { updateProjection() } }
        .onChange(of: cloudFavorites) { _, _ in if tab == .favorites { updateProjection() } }
        .onChange(of: ownerFavorites) { _, _ in if tab == .favorites { updateProjection() } }
        .fullScreenCover(item: $detail) { item in
            viewer(detailItems(fallback: item), initialID: item.id)
        }
        .fullScreenCover(item: $ownerDetail) { row in viewer(projection.items, initialID: row.id) }
        .sheet(item: $trashItem) { item in trashDetail(item) }
        .sheet(item: $shared) { review in
            if let current = review.items.first {
                GalleryShareComposer(items: review.items, current: current,
                                     initialSelection: Set(review.items.map(\.id)),
                                     copyWithProgress: { item, directory, progress in
                    try await item.copy(to: directory, progress: progress)
                }, onSuccess: { shared = nil; resetSelection() }) { $0.thumbnail() }
            }
        }
        .sheet(item: $storageBatch) { GalleryStorageSheet(batch: $0) }
        .sheet(item: $migrationPlan) { plan in
            GalleryMigrationSheet(plan: plan) { route in
                migrationPlan = nil
                runMigration(plan, route: route)
            }.preferredColorScheme(.dark)
        }
        .fullScreenCover(item: $pane, onDismiss: selectionCoverDismissed) { active in
            if active == .search {
                GalleryContentSearch(items: Array(items.reversed()), keywords: \.keywordText,
                                     visualKey: \.visualSearchKey,
                                     image: { try await $0.visualSearchImage() }, onOpen: { item in
                                         pendingSearchResult = item
                                         pane = nil
                                     }) { item in item.thumbnail() }
            } else {
                if active == .selection {
                    GallerySelectionSheet(items: projection.rows, selected: $selected) { captureTile($0) }
                } else {
                    GallerySelectionSheet(items: items, selected: $selected,
                                      onShare: active == .shareSelection ? {
                                          pendingSelectionShare = items.filter { selected.contains($0.id) }
                                          pane = nil
                                      } : nil) { $0.thumbnail() }
                }
            }
        }
        .confirmationDialog("Mover a seleção para a lixeira?", isPresented: $confirmBatch, titleVisibility: .visible) {
            Button("Mover para a lixeira", role: .destructive) { FotomarcoHaptics.play(.gallery); trashSelection(items) }
            Button("Cancelar", role: .cancel) { FotomarcoHaptics.play(.gallery) }
        } message: {
            Text("A cópia exibida de cada foto vai para a lixeira da sua origem. As demais cópias continuam disponíveis.")
        }
        .alert("Excluir tudo do filtro?", isPresented: $showBulkConfirmation) {
            TextField("Digite EXCLUIR", text: $bulkConfirmation)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Mover para a lixeira", role: .destructive) { confirmBulkTrash() }
                .disabled(bulkConfirmation.trimmingCharacters(in: .whitespacesAndNewlines) != "EXCLUIR")
            Button("Cancelar", role: .cancel) { bulkPlan = nil; bulkConfirmation = "" }
        } message: {
            if let plan = bulkPlan {
                Text("\(plan.items.count) foto(s) de \(plan.label), no filtro \(plan.filter), irão para a lixeira dessa conta. Outras cópias e fotos fora do filtro permanecem. Digite EXCLUIR para confirmar.")
            }
        }
        .alert("Photomark", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { FotomarcoHaptics.play(.gallery); message = nil }
        } message: { Text(message ?? "") }
    }

    private struct WarmRequest: Equatable {
        let version: Int
        let visible: Set<String>
        let archive: GalleryArchiveRequest?
        let accounts: [CloudDeliveryPlan.Destination]
    }

    private var warmRequest: WarmRequest? {
        guard scenePhase == .active, tab == .captures, detail == nil, ownerDetail == nil,
              pane == nil, !visibleIDs.isEmpty else { return nil }
        return WarmRequest(version: projectionVersion, visible: visibleIDs, archive: archiveRequest,
                           accounts: archive.accounts.map(\.id))
    }

    @MainActor private func prefetch(_ request: WarmRequest) async {
        do {
            try await Task.sleep(for: .milliseconds(300))
            let rows = projection.rows
            let indices = rows.indices.filter { request.visible.contains(rows[$0].id) }
            guard let first = indices.first, let last = indices.last else { return }
            let lower = max(0, first - 12), upper = min(rows.count, last + 13)
            let near = (lower..<upper).filter { !request.visible.contains(rows[$0].id) }
            // Stop at the cache horizon instead of churning the visible entries.
            let idle = rows.indices.reversed().filter { $0 < lower || $0 >= upper }.prefix(300)
            for (indices, priority) in [(near, GalleryPreviewQueue.Priority.near), (Array(idle), .idle)] {
                for (offset, index) in indices.enumerated() {
                    if priority == .idle, offset % 6 == 0 { try await Task.sleep(for: .seconds(1)) }
                    try Task.checkCancellation()
                    guard request == warmRequest else { return }
                    switch rows[index] {
                    case .privatePhoto(let row):
                        guard loadedArchive == request.archive, row.allowed(by: request.archive), let api = ownerAPI else { return }
                        do { _ = try await row.bytes(api: api, priority: priority) }
                        catch { return }
                    case .ordinary(let item):
                        switch item.source {
                        case .cloud(let cloud):
                            if request.accounts.contains(cloud.destination) { await cloud.warmThumbnail() }
                        case .capture(let file):
                            if !file.isVideo { _ = await Thumbnail.bitmap(file: file.url, video: false) }
                        case .device: break // PhotoKit manages its own derivatives.
                        }
                    }
                }
            }
        } catch { return }
    }

    private func galleryPrivateArchive(items: [GalleryItem]) -> some View {
        galleryMain(items: items)
        .background(.black)
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: GalleryOwnerPhoto.accessDenied)) { notice in
            guard let row = notice.object as? GalleryOwnerPhoto, row.allowed(by: archiveScope) else { return }
            ownerLoadID = UUID()
            ownerLoading = false
            ownerPhotos = []
            loadedArchive = nil
            ownerDetail = nil
            ownerFailure = "Acesso não autorizado."
            updateProjection()
        }
        .onReceive(NotificationCenter.default.publisher(for: GalleryOwnerPhoto.locationAvailable)) { notice in
            guard let row = notice.object as? GalleryOwnerPhoto, row.allowed(by: archiveRequest),
                  archiveRequest?.canRetain(loadedArchive) == true else { return }
            applyOwnerLocations([row])
        }
        .onReceive(NotificationCenter.default.publisher(for: .momentraBusinessCloudOnlyChanged)) { notice in
            if let reference = notice.object as? BusinessCloudOnlyReference, reference.userID == business.userID,
               business.emailVerified, let request = archiveRequest, request.canRetain(loadedArchive),
               let row = GalleryOwnerPhoto.fromBusiness(reference), row.allowed(by: request) {
                ownerPhotos.removeAll { $0.id == row.id }
                ownerPhotos.append(row)
                updateProjection()
            }
            reloadVersion += 1
            manualRefreshGeneration += 1
        }
        .task(id: warmRequest) { [request = warmRequest] in
            if let request { await prefetch(request) }
        }
        .task(id: archiveRequest) { [request = archiveRequest] in await loadOwnerArchive(request) }
        .task(id: organizationRoleSession) {
            if scenePhase == .active { await organizationActions.refresh() }
        }
    }

    private var organizationRoleSession: String {
        "\(business.userID ?? "")/\(business.emailVerified)/\(scenePhase == .active)"
    }

    private var videoAccessScope: String {
        let orgs = stampProfiles.organizationProfiles.map { $0.id.uuidString }.sorted().joined(separator: ",")
        return "\(business.userID ?? "")/\(business.emailVerified)/\(stampProfiles.organizationIdentityUserID ?? "")/\(orgs)"
    }

    private func videoIsVisible(_ item: GalleryItem) -> Bool {
        businessVideoAccess.allows(isVideo: item.isVideo, id: item.captureIDForUpload, profile: item.profile,
            currentUser: business.userID, verified: business.emailVerified,
            profileUser: stampProfiles.organizationIdentityUserID, organizations: Set(stampProfiles.organizationProfiles.map(\.id)))
    }

    private func galleryCatalog(items: [GalleryItem]) -> some View {
        galleryPrivateArchive(items: items)
        .task(id: reloadVersion) {
            guard loadedLocalVersion != reloadVersion else { return }
            await reloadLocal(version: reloadVersion)
        }
        .task(id: "\(projectionVersion):\(mapRetryVersion)") {
            let source = tab == .map ? projection.mapHistory :
                GalleryItem.grouped((local + trackedPhotos + remote).filter(videoIsVisible), origin: nil, profile: nil)
            let all = source
                .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            let visible = tab == .map ? Set(projection.items.map(\.mapRecordKey)) : []
            await mapStore.prepare(items: all, priorityKeys: visible, lookup: mapLookup)
        }
        .task(id: CatalogRequest(trash: tab == .trash, destinations: archive.accounts.map(\.id),
                                 refresh: cloudRefresh, activation: cloudActivation)) {
            await reloadCloud(trash: tab == .trash)
        }
        .onChange(of: archive.accounts.map(\.id)) { _, destinations in
            remote.removeAll { item in
                if case .cloud(let cloud) = item.source { return !destinations.contains(cloud.destination) }
                return false
            }
            remoteTrash.removeAll { item in
                if case .cloud(let cloud) = item.source { return !destinations.contains(cloud.destination) }
                return false
            }
            cloudPages = cloudPages.filter { destinations.contains($0.key) }
            catalogLoaded = false
            updateProjection()
        }
        .onChange(of: scenePhase) { previous, phase in
            if previous == .active && phase != .active { ownerActivation += 1 }
            if phase == .active {
                refreshToday()
                reloadVersion += 1
                cloudActivation += 1
            }
        }
        .onChange(of: videoAccessScope) { _, _ in
            if let detail, !videoIsVisible(detail) { self.detail = nil }
            shared = nil; storageBatch = nil; resetSelection(); updateProjection()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshToday() }
        .onReceive(NotificationCenter.default.publisher(for: CloudGalleryCatalog.deliveryChanged)) { _ in
            catalogLoaded = false
            reloadVersion += 1
            cloudActivation += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .momentraLocalCaptureChanged).receive(on: RunLoop.main)) { _ in
            reloadVersion += 1
        }
    }

    private func galleryObserved(items: [GalleryItem]) -> some View {
        galleryCatalog(items: items)
        .onChange(of: tab) { _, _ in
            resetSelection()
            openedAtNewest = true
            scrollRequest += 1
            updateProjection()
            reloadVersion += 1
        }
        .onChange(of: origin) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: destination) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: uploadFilter) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: profile) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: profileScope) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: historicalScope) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: dateFilter) { _, _ in mapFrameGeneration += 1; resetSelection(); openedAtNewest = true; scrollRequest += 1; updateProjection() }
        .onChange(of: sharedFilters) { _, filters in
            if let data = filters.encoded(), data != persistedFilters { persistedFilters = data }
        }
        .task(id: manualRefreshGeneration) {
            guard showsManualRefresh else { return }
            do {
                while loading || ownerLoading || cloudSyncing || (!archive.accounts.isEmpty && cloudRefresh != lastCatalogRefresh) {
                    try await Task.sleep(for: .milliseconds(200))
                }
                try await Task.sleep(for: .seconds(4))
                showsManualRefresh = false
            } catch { /* a new refresh or navigation supersedes the previous feedback */ }
        }
        .modifier(GalleryPendingObserver { ids in
            pendingUploadIDs = ids
            if uploadFilter != .all { updateProjection() }
        })
    }

    private func galleryMain(items: [GalleryItem]) -> some View {
        VStack(spacing: 0) {
            header(total: projection.total, latest: projection.latest)
                .contentShape(Rectangle())
                .simultaneousGesture(gallerySwipe(toward: .down))
            if tab != .captures {
                GalleryCapacitySummary(section: 0, accounts: archive.accounts, compact: true,
                                   syncingCatalog: cloudSyncing, syncingQuota: $quotaSyncing,
                                   refresh: cloudActivation + cloudRefresh)
                .frame(height: storageBandHeight)
                .clipped()
            }
            if let ownerFailure, archiveRequest != nil {
                Button { manualRefreshGeneration += 1 } label: {
                    Label("Acervo privado. \(ownerFailure) Tentar novamente", systemImage: "arrow.clockwise")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 5)
            }
            if cloudError, origin != .local {
                Button { FotomarcoHaptics.play(.gallery); cloudRefresh += 1 } label: {
                    Label("Algumas contas estão indisponíveis. Tentar novamente", systemImage: "arrow.clockwise")
                        .font(.caption).lineLimit(2)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
            }
            if tab == .trash {
                trashSources
            }
            ZStack(alignment: .bottom) {
                galleryBrowser(items: items)
                if showsManualRefresh, tab == .captures, !selecting {
                    refreshPill.padding(.bottom, galleryFooterHeight + 8).zIndex(2)
                }
                galleryBottomControls(items: items)
            }
        }
    }

    @ViewBuilder private func galleryBrowser(items: [GalleryItem]) -> some View {
        if tab == .map {
            GalleryCaptureMap(items: items,
                              allItems: projection.mapHistory,
                              open: open, store: mapStore, bottomInset: galleryFooterHeight,
                              privatePhotos: mapOwnerPhotos.filter { dateFilter?.includes($0.photo.date) ?? true },
                              privateLocationsLoading: ownerLoading,
                              allPrivatePhotos: mapOwnerPhotos,
                              openPrivate: openPrivateMapPhoto,
                              privateThumbnail: { AnyView(ownerImage($0, thumbnail: true)) },
                              retryLocations: { mapRetryVersion += 1 }, frameGeneration: mapFrameGeneration)
        } else if projection.total == 0 {
            emptyState
                .contentShape(Rectangle())
                .simultaneousGesture(gallerySwipe(toward: .right))
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                    let movement = CGPoint(x: value.translation.width, y: value.translation.height)
                    if tab == .captures && GalleryEndRefresh.reached(offset: 0, maximum: 0,
                                                                    initialDistance: 0, fingerMovement: movement) {
                        refreshFromEnd()
                    }
                })
        } else {
            galleryGrid()
        }
    }

    private func galleryGrid() -> some View {
        let older: (() -> Void)? = tab == .captures && projection.hasOlderItems ? { showOlderCaptures() } : nil
        let refresh: (() -> Void)? = tab == .captures ? { refreshFromEnd() } : nil
        return GalleryGrid<GalleryCaptureRow, AnyView>(groups: projection.sections, selecting: $selecting, selected: $selected, columns: $columns,
                    contentVersion: projectionVersion, newestScrollRequest: scrollRequest,
                    bottomInset: galleryFooterHeight,
                    tile: { AnyView(captureTile($0)) }, open: openRow, canSelect: { $0.ordinaryItem != nil || selecting },
                    longPress: { row in
                        pane = row.ordinaryItem != nil && !protectedSelection ? .shareSelection : .selection
                    },
                    dragItems: { makeDragItems($0.compactMap(\.ordinaryItem)) },
                    reachedStart: older, reachedEnd: refresh,
                    dragToCamera: trackGridSwipe,
                    userStartedScrolling: { openedAtNewest = false },
                    visibleItems: { ids in if ids != visibleIDs { visibleIDs = ids } })
            .accessibilityIdentifier("momentra-gallery-grid")
    }

    @ViewBuilder private func galleryBottomControls(items: [GalleryItem]) -> some View {
        if selecting {
            gallerySelectionControls(items: items)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { galleryFooterHeight = $0 }
            .zIndex(1)
        } else {
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { galleryFooterHeight = $0 }
                .zIndex(1)
        }
    }

    private func gallerySelectionControls(items: [GalleryItem]) -> some View {
        let selectAll: (() -> Void)? = tab == .captures ? { selectAllRows() } : nil
        let storage: ((Bool) -> Void)? = tab == .captures ? { offline in prepareStorage(offline) } : nil
        let allowsDelete = !protectedSelection && items.filter { selected.contains($0.id) }
            .allSatisfy { organizationActions.canModify($0) && $0.canTrash }
        let migrate: (() -> Void)? = migrationAction(items)
        let deleteAll: (() -> Void)? = bulkAction(items)
        return GallerySelectionBar(count: selected.count, busy: busy,
                                   review: { pane = .selection }, delete: { confirmBatch = true },
                                   showsActionMenu: true, selectAll: selectAll, storage: storage,
                                   shareAction: { shareSelection(items) }, protectedSelection: protectedSelection,
                                   allowsDelete: allowsDelete, migrate: migrate, deleteAll: deleteAll) {
            Button { FotomarcoHaptics.play(.gallery); shareSelection(items) } label: { GalleryShareIcon() }
        }
    }

    @State private var pendingSearchResult: GalleryItem?
    @State private var pendingSelectionShare: [GalleryItem] = []

    private func header(total: Int, latest: Date?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button { FotomarcoHaptics.play(.gallery); closeGallery(toward: .down) } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                        .modifier(GalleryControlSurface(rounded: true))
                }.accessibilityLabel("Fechar galeria")
                Text(tab.rawValue).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                originMenu
                profileMenu
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(total == 1 ? "1 item" : "\(total.formatted()) itens")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(latest.map { (Calendar.current.isDateInToday($0) ? "Hoje · " : "") +
                         $0.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(GalleryDateSelection.brazilianLocale)) } ?? " ")
                        .font(.caption2).foregroundStyle(.secondary)
                        .accessibilityHidden(latest == nil)
                }
                Spacer()
                if tab != .trash, tab != .map, !projection.rows.isEmpty {
                    Button {
                        FotomarcoHaptics.play(.gallery)
                        if selecting { resetSelection() } else { selecting = true }
                    } label: {
                        Text(selecting ? "Cancelar" : "Selecionar").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).frame(minHeight: 42)
                            .modifier(GalleryControlSurface(rounded: true))
                    }.disabled(busy)
                }
                calendarButton
            }.frame(minHeight: 42)
            if !selectedProfileAvailable {
                filterUnavailable("Perfil selecionado indisponível") {
                    profile = nil; profileScope = nil; historicalScope = nil
                }
            }
            if !GalleryFilterAvailability.destination(destination, connected: Set(archive.accounts.map(\.id))) {
                filterUnavailable("Conta selecionada indisponível") { destination = nil }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13).padding(.top, 8).padding(.bottom, 5)
    }

    private var calendarButton: some View {
        Button {
            FotomarcoHaptics.play(.gallery)
            showDateFilter = true
        } label: {
            Text(dateFilterLabel)
                .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                .padding(.horizontal, 12).frame(minWidth: 42, minHeight: 42)
                .modifier(GalleryControlSurface(rounded: true, tint: dateFilter == nil ? .primary : .yellow))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery.date")
        .accessibilityLabel(dateFilter == nil ? "Filtrar por data" : "Alterar filtro de data")
        .accessibilityValue(dateFilterLabel)
    }

    private var dateFilterLabel: String {
        GalleryFilterAvailability.dateLabel(dateFilter)
    }

    private var selectedProfileAvailable: Bool {
        guard profile != nil else { return true }
        let historical: Set<UUID>
        if historicalScope != nil {
            historical = Set(GalleryItem.historicalProfiles(local + trackedPhotos + remote + localTrash + remoteTrash,
                localIDs: Set(stampProfiles.profiles.map(\.id)), personalID: stampProfiles.personalID).map(\.id))
        } else { historical = [] }
        return GalleryFilterAvailability.profile(selected: profile, scope: profileScope?.rawValue,
            historicalScope: historicalScope, local: Set(stampProfiles.profiles.map(\.id)),
            organizations: Set(stampProfiles.organizationProfiles.map(\.id)), historical: historical)
    }

    private func filterUnavailable(_ label: String, clear: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Limpar", action: clear).foregroundStyle(.yellow)
                .accessibilityLabel("Limpar filtro: \(label)")
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private var originMenu: some View {
        Menu {
            Button { FotomarcoHaptics.play(.gallery); destination = nil; origin = nil } label: { menuLabel("Todos", active: origin == nil && destination == nil) }
            ForEach(GalleryOrigin.allCases) { source in
                Button { FotomarcoHaptics.play(.gallery); destination = nil; origin = source } label: { menuLabel(source.title, active: origin == source && destination == nil) }
            }
            if !archive.accounts.isEmpty {
                Section("Contas") {
                    ForEach(archive.accounts) { account in
                        Button {
                            FotomarcoHaptics.play(.gallery)
                            origin = account.id.provider == .googleDrive ? .google : .oneDrive
                            destination = account.id
                        } label: {
                            menuLabel("\(account.id.provider == .googleDrive ? "Google Drive" : "OneDrive") · \(account.label)", active: destination == account.id)
                        }
                    }
                }
            }
            Section("Envio") {
                ForEach(GalleryUploadFilter.allCases) { option in
                    Button { FotomarcoHaptics.play(.gallery); uploadFilter = option } label: {
                        menuLabel(option.rawValue, active: uploadFilter == option)
                    }
                }
            }
            if authorization == .notDetermined {
                Button("Permitir acesso ao Fotos") {
                    FotomarcoHaptics.play(.gallery)
                    Task { _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite); reloadVersion += 1 }
                }
            } else if authorization == .denied || authorization == .restricted {
                if let url = URL(string: UIApplication.openSettingsURLString) { Link("Ajustes do Fotos", destination: url) }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease").frame(width: 44, height: 44)
                .modifier(GalleryControlSurface(rounded: true, tint: origin == nil && destination == nil && uploadFilter == .all ? .primary : .yellow))
        }
        .accessibilityLabel("Filtrar por origem")
        .accessibilityValue(destination.flatMap { selected in archive.accounts.first(where: { $0.id == selected })?.label } ?? origin?.title ?? "Todos")
    }

    private var profileMenu: some View {
        Menu {
            Button { FotomarcoHaptics.play(.gallery); profile = nil; profileScope = nil; historicalScope = nil } label: { menuLabel("Todos os perfis", active: profile == nil) }
            ForEach(stampProfiles.profiles) { item in
                Button { FotomarcoHaptics.play(.gallery); profile = item.id; profileScope = .local; historicalScope = nil } label: {
                    menuLabel(item.name.isEmpty ? "Sem nome" : item.name, active: profile == item.id && profileScope == .local && historicalScope == nil)
                }
            }
            ForEach(stampProfiles.organizationProfiles) { item in
                Button { FotomarcoHaptics.play(.gallery); profile = item.id; profileScope = .organization; historicalScope = nil } label: {
                    let active = profile == item.id && profileScope == .organization && historicalScope == nil
                    Label((item.name.isEmpty ? "Sem nome" : item.name) + (active ? " ✓" : ""),
                          systemImage: GalleryProfileVisibility.organizationIcon)
                }
            }
            let historical = GalleryItem.historicalProfiles(local + trackedPhotos + remote + localTrash + remoteTrash,
                localIDs: Set(stampProfiles.profiles.map(\.id)), personalID: stampProfiles.personalID)
            let organizationLabels = stampProfiles.organizationProfiles.map(\.name)
            ForEach(historical.filter { GalleryProfileVisibility.showsRemovedFilter(scope: $0.scope,
                label: $0.name, organizations: organizationLabels) }, id: \.historicalKey) { item in
                let scope = "local"
                Button { FotomarcoHaptics.play(.gallery); profile = item.id; profileScope = nil; historicalScope = scope } label: {
                    menuLabel((item.name.isEmpty ? "Sem nome" : item.name) + " · carimbo removido",
                              active: profile == item.id && historicalScope == scope)
                }
            }
        } label: {
            Image(systemName: "person.crop.circle").frame(width: 44, height: 44)
                .modifier(GalleryControlSurface(rounded: true, tint: profile == nil ? .primary : .yellow))
        }
        .accessibilityLabel("Filtrar por perfil")
    }

    @ViewBuilder private func menuLabel(_ title: String, active: Bool) -> some View {
        if active { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    @ViewBuilder private var footer: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 0) { footerControls }
        } else {
            footerControls
        }
    }

    private var footerControls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { choice in
                    Button {
                        FotomarcoHaptics.play(.gallery)
                        if tab == choice { openedAtNewest = true; scrollRequest += 1 }
                        else { tab = choice }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: choice.icon).font(.callout.weight(.semibold))
                            Text(choice.rawValue).font(.caption2.weight(.semibold)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(tab == choice ? .yellow : .white)
                        .background(tab == choice ? Color.white.opacity(0.08) : .clear, in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityAddTraits(tab == choice ? .isSelected : [])
                }
            }
            .padding(5).modifier(GalleryControlSurface(rounded: true, interactive: false))
            Button { FotomarcoHaptics.play(.gallery); pane = .search } label: {
                Image(systemName: "magnifyingglass").font(.title3.weight(.medium))
                    .frame(width: 54, height: 54)
                    .modifier(GalleryControlSurface(rounded: true, tint: .yellow))
                    .contentShape(Circle())
            }.accessibilityLabel("Buscar")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13).padding(.vertical, 7)
    }

    private var trashSources: some View {
        VStack(alignment: .leading, spacing: 4) {
            if origin == nil || origin == .local {
                Text("Apagados do Fotos fica no app Fotos.")
            }
            if origin == nil || origin == .oneDrive {
                Text("Arquivos excluídos no OneDrive podem ser recuperados na lixeira da conta.")
            }
        }
        .font(.caption2).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
    }

    @ViewBuilder private var emptyState: some View {
        if loading || ownerLoading {
            ProgressView("Carregando galeria…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(tab == .trash ? "Lixeira vazia" : tab == .favorites ?
                                   "Nenhum favorito" : "Nenhuma captura",
                                   systemImage: tab.icon).frame(maxHeight: .infinity)
        }
    }

    private func tile(_ item: GalleryItem) -> some View {
        item.thumbnail()
            .overlay(alignment: .topTrailing) {
                GalleryStorageBadges(badges: item.storageBadges, captureID: item.captureIDForUpload)
            }
            .overlay(alignment: .bottomTrailing) {
                if tab == .trash {
                    let days = item.daysRemaining()
                    Text(days.map { $0 == 1 ? "1 dia" : "\($0) dias" } ?? "Prazo no provedor")
                        .font(.caption2.weight(.semibold)).padding(5)
                        .background(.black.opacity(0.8), in: Capsule()).padding(4)
                }
            }
    }

    private func trashDetail(_ item: GalleryItem) -> some View {
        NavigationStack {
            VStack(spacing: 14) {
                item.preview(active: true)
                if let days = item.daysRemaining() {
                    Text(days == 1 ? "1 dia para exclusão definitiva" : "\(days) dias para exclusão definitiva")
                        .font(.footnote)
                } else { Text("Consulte o prazo na lixeira do provedor.").font(.footnote) }
                if item.canRestore, organizationActions.canModify(item) {
                    Button("Restaurar") { FotomarcoHaptics.play(.gallery); restore(item) }.buttonStyle(.borderedProminent)
                        .tint(.yellow).foregroundStyle(.black).disabled(busy)
                }
            }.padding()
                .navigationTitle("Lixeira")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Concluído") { FotomarcoHaptics.play(.gallery); trashItem = nil }.disabled(busy) }
                .alert("Photomark", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                    Button("OK") { FotomarcoHaptics.play(.gallery); message = nil }
                } message: { Text(message ?? "") }
        }
        .interactiveDismissDisabled(busy)
    }

    private func open(_ item: GalleryItem) {
        if tab == .trash { trashItem = item } else { detail = item }
    }

    private func detailItems(fallback: GalleryItem) -> [GalleryItem] {
        let items = projection.items
        if tab == .map {
            return items.map { $0.id == fallback.id ? fallback : $0 }
                + (items.contains { $0.id == fallback.id } ? [] : [fallback])
        }
        return items.contains { $0.id == fallback.id } ? items : [fallback]
    }

    private func selectionCoverDismissed() {
        if !pendingSelectionShare.isEmpty {
            let items = pendingSelectionShare
            pendingSelectionShare = []
            shareItems(items)
        }
        if let item = pendingSearchResult {
            pendingSearchResult = nil
            open(item)
        }
    }

    private func resetSelection() { selecting = false; selected.removeAll() }

    private func gallerySwipe(toward direction: ExitDirection) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($headerDrag) { value, state, _ in
                guard !busy, !selecting, galleryExit == nil, !reduceMotion else { return }
                let delta = GalleryPull.distance(value.translation, toward: direction)
                state = direction == .right ? CGSize(width: delta, height: 0) : CGSize(width: 0, height: delta)
            }
            .onEnded { value in
                guard !busy, !selecting,
                      GalleryPull.commits(value.translation, predicted: value.predictedEndTranslation, toward: direction)
                else { return }
                closeGallery(toward: direction)
            }
    }

    private func trackGridSwipe(_ translation: CGSize, predicted: CGSize?) {
        guard !busy, !selecting, galleryExit == nil else { gridDrag = 0; return }
        if let predicted {
            if GalleryPull.commits(translation, predicted: predicted, toward: .right) {
                closeGallery(toward: .right)
            } else {
                withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.30, dampingFraction: 1)) {
                    gridDrag = 0
                }
            }
        } else if !reduceMotion {
            gridDrag = GalleryPull.distance(translation, toward: .right)
        }
    }

    private func closeGallery(toward direction: ExitDirection) {
        guard galleryExit == nil else { return }
        if reduceMotion { dismissWithoutAnimation(); return }
        withAnimation(.spring(duration: 0.32, bounce: 0), completionCriteria: .logicallyComplete) {
            galleryExit = direction
            gridDrag = 0
        } completion: {
            dismissWithoutAnimation()
        }
    }

    private func dismissWithoutAnimation() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { dismiss() }
    }

    private func showOlderCaptures() {
        guard tab == .captures, projection.hasOlderItems else { return }
        openedAtNewest = false
        visibleHistoryCount += 90
        updateProjection()
    }

    private func refreshFromEnd() {
        guard tab == .captures, !selecting, !busy, !loading, !cloudSyncing,
              archive.accounts.isEmpty || cloudRefresh == lastCatalogRefresh else { return }
        FotomarcoHaptics.play(.gallery)
        openedAtNewest = true
        reloadVersion += 1
        if !archive.accounts.isEmpty { cloudRefresh += 1 }
        showsManualRefresh = true
        manualRefreshGeneration += 1
    }

    private var refreshPill: some View {
        let updating = loading || ownerLoading || cloudSyncing || (!archive.accounts.isEmpty && cloudRefresh != lastCatalogRefresh)
        return HStack(spacing: 8) {
            if updating { ProgressView().controlSize(.small) }
            else { Image(systemName: (cloudError || ownerError) ? "exclamationmark.icloud" : "checkmark.circle") }
            if updating {
                Text("Atualizando galeria…")
            } else if ownerError {
                Text("Falha no acervo privado")
            } else if cloudError {
                Text("Algumas contas não responderam")
            } else if !pendingUploadIDs.isEmpty {
                Text(pendingUploadIDs.count == 1 ? "1 foto com envio pendente" :
                     "\(pendingUploadIDs.count) fotos com envio pendente")
            } else {
                Text("Galeria atualizada")
            }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 13).padding(.vertical, 8)
        .modifier(GalleryControlSurface(rounded: true, interactive: false))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private struct CatalogRequest: Equatable {
        let trash: Bool
        let destinations: [CloudDeliveryPlan.Destination]
        let refresh: Int
        let activation: Int
    }

    private func reloadLocal(version: Int) async {
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        let activeTab = tab
        let source = await Task.detached(priority: .userInitiated) { () -> (files: [GalleryItem], lookup: PhotoProfileLookup, access: BusinessVideoAccess)? in
            let lookup = PhotoProfileIndex.load()
            guard let files = try? OriginalStore.files(inTrash: activeTab == .trash) else { return nil }
            guard let root = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
            return (files.map { Self.capture($0, lookup: lookup) }, lookup, BusinessVideoAccess.read(root: root))
        }.value
        guard !Task.isCancelled, activeTab == tab, version == reloadVersion, let source else { return }
        // The files saved by Photomark are visible before any PhotoKit or cloud work.
        mapLookup = source.lookup
        businessVideoAccess = source.access
        if activeTab == .trash { localTrash = source.files }
        else { local = source.files }
        updateProjection()
        loading = false
        if !selecting && openedAtNewest { scrollRequest += 1 }
        if activeTab == .trash {
            loadedLocalVersion = version
            return
        }

        let lookup = source.lookup
        let tracked = await Task.detached(priority: .utility) { () -> [GalleryItem] in
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard status == .authorized || status == .limited else { return [] }
            let imageTypes = [PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue]
            func galleryItems(_ assets: PHFetchResult<PHAsset>) -> [GalleryItem] {
                var photos: [GalleryItem] = []
                photos.reserveCapacity(assets.count)
                assets.enumerateObjects { asset, _, _ in
                    let captureID = lookup.assetCaptures[asset.localIdentifier]
                    photos.append(GalleryItem(source: .device(asset),
                        date: captureID.flatMap { lookup.dates[$0] } ?? asset.creationDate,
                        profile: lookup.assets[asset.localIdentifier], deviceCaptureID: captureID))
                }
                return photos
            }
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType IN %@", imageTypes)
            let ids = Array(lookup.assets.keys)
            return ids.isEmpty ? [] : galleryItems(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options))
        }.value
        guard !Task.isCancelled, activeTab == tab, version == reloadVersion else { return }
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        trackedPhotos = tracked
        updateProjection()
        loadedLocalVersion = version
        if !selecting && openedAtNewest { scrollRequest += 1 }
    }

    private func reloadCloud(trash: Bool) async {
        cloudSyncing = false
        let accounts = archive.accounts
        let refresh = cloudRefresh
        guard !accounts.isEmpty else { remote = []; remoteTrash = []; cloudError = false; updateProjection(); return }
        let catalog = CloudGalleryCatalog.shared
        let force = refresh != lastCatalogRefresh
        var snapshots: [CloudDeliveryPlan.Destination: CloudGalleryCatalog.Snapshot] = [:]
        if !trash {
            for account in accounts { snapshots[account.id] = await catalog.snapshot(for: account.id) }
            guard !Task.isCancelled else { return }
        }
        let stale = accounts.filter { snapshots[$0.id]?.needsRefresh() != false }
        if !trash && catalogLoaded && !force && stale.isEmpty { return }
        let lookup = await Task.detached(priority: .utility) { PhotoProfileIndex.load() }.value
        guard !Task.isCancelled else { return }
        if !trash && !catalogLoaded && !snapshots.isEmpty {
            let cached = accounts.flatMap { account -> [GalleryCloudItem] in
                guard let snapshot = snapshots[account.id] else { return [] }
                let page = GalleryCloudItem.cachedPage(snapshot.entries, for: account, reusing: cloudPages[account.id])
                cloudPages[account.id] = page
                return page.items
            }
            catalogLoaded = true
            let retained = remote.filter { item in
                guard case .cloud(let cloud) = item.source else { return true }
                return snapshots[cloud.destination] == nil
            }
            applyCloud(retained + cached.map { galleryItem($0, lookup: lookup) }, trash: false)
        }
        if !trash && !force && stale.isEmpty { return }
        cloudSyncing = true
        defer { if !Task.isCancelled { cloudSyncing = false } }
        var results: [GalleryItem] = []
        var failed = false
        let priorItems = Dictionary(grouping: trash ? remoteTrash : remote) { item -> CloudDeliveryPlan.Destination? in
            if case .cloud(let cloud) = item.source { return cloud.destination }
            return nil
        }
        for account in accounts {
            let previous = priorItems[account.id] ?? []
            let snapshot = snapshots[account.id]
            if !trash && !force && snapshot?.needsRefresh() == false {
                results += previous
                continue
            }
            do {
                var next: String?
                var prior = cloudPages[account.id]
                var seen: Set<String> = []
                var accountItems: [GalleryCloudItem] = []
                repeat {
                    try Task.checkCancellation()
                    let page: GalleryCloudItem.Page
                    if trash {
                        page = try await GalleryCloudItem.loadTrash(for: account, pageToken: next, reusing: prior)
                    } else {
                        page = try await GalleryCloudItem.load(for: account, pageToken: next, reusing: prior)
                    }
                    try Task.checkCancellation()
                    if next == nil { cloudPages[account.id] = page }
                    accountItems.append(contentsOf: page.items)
                    prior = page
                    next = page.nextPage
                    if let next, !seen.insert(next).inserted { throw URLError(.cannotParseResponse) }
                } while next != nil
                if !trash {
                    let saved = await catalog.replace(accountItems.map(\.catalogEntry), for: account.id,
                                                      replacing: snapshot?.revision)
                    try Task.checkCancellation()
                    if !saved {
                        guard let current = await catalog.snapshot(for: account.id) else {
                            results += previous
                            continue
                        }
                        accountItems = GalleryCloudItem.cachedPage(current.entries, for: account, reusing: prior).items
                    }
                }
                results += accountItems.map { galleryItem($0, lookup: lookup) }
            } catch {
                if Task.isCancelled { return }
                failed = true
                results += previous
            }
        }
        guard !Task.isCancelled else { return }
        if !trash {
            catalogLoaded = true
            lastCatalogRefresh = refresh
        }
        cloudError = failed
        applyCloud(results, trash: trash)
    }

    private func galleryItem(_ cloud: GalleryCloudItem, lookup: PhotoProfileLookup) -> GalleryItem {
        GalleryItem(source: .cloud(cloud), date: cloud.captureDate(lookup: lookup),
                    profile: cloud.profileTag(lookup: lookup), verifiedCloudCopy: cloud.hasVerifiedCopy(lookup: lookup))
    }

    private func applyCloud(_ results: [GalleryItem], trash: Bool) {
        var ids = Set<String>()
        let unique = results.filter { ids.insert($0.storageID).inserted }
        let previous = trash ? remoteTrash : remote
        guard !GalleryItem.sameCloudSnapshot(previous, unique) else { return }
        if trash {
            remoteTrash = unique
        } else {
            remote = unique
        }
        updateProjection()
        if !selecting && openedAtNewest { scrollRequest += 1 }
    }

    @State private var lastCatalogRefresh = 0
    @State private var openedAtNewest = true

    nonisolated private static func capture(_ item: OriginalFile, lookup: PhotoProfileLookup) -> GalleryItem {
        let id = UUID(uuidString: item.url.deletingPathExtension().lastPathComponent)
        return GalleryItem(source: .capture(item), date: id.flatMap { lookup.dates[$0] } ?? item.date,
                           profile: id.flatMap { lookup.captures[$0] })
    }

    private static func decode(_ value: Data) -> Set<String> {
        (try? JSONDecoder().decode(Set<String>.self, from: value)) ?? []
    }

    private func isFavorite(_ item: GalleryItem) -> Bool {
        item.isFavorite(in: Self.decode(captureFavorites), cloud: Self.decode(cloudFavorites), device: deviceFavorites)
    }

    private func isOwnerFavorite(_ item: GalleryOwnerPhoto) -> Bool {
        Self.decode(ownerFavorites).contains(item.favoriteKey)
    }

    private func toggleOwnerFavorite(_ item: GalleryOwnerPhoto) -> Bool {
        guard item.allowed(by: archiveRequest), archiveRequest?.canRetain(loadedArchive) == true,
              business.emailVerified, business.userID == item.owner else { return false }
        var favorites = Self.decode(ownerFavorites)
        if !favorites.insert(item.favoriteKey).inserted { favorites.remove(item.favoriteKey) }
        guard let encoded = try? JSONEncoder().encode(favorites) else { return false }
        ownerFavorites = encoded
        return true
    }

    private func toggleFavorite(_ item: GalleryItem) async throws {
        if item.photoIdentity != nil {
            let identity = item.id
            let excluded = "unfavorite/" + identity
            var keys = Self.decode(captureFavorites)
            if isFavorite(item) {
                keys.remove(identity)
                keys.insert(excluded)
            } else {
                keys.remove(excluded)
                keys.insert(identity)
            }
            captureFavorites = try JSONEncoder().encode(keys)
            return
        }
        switch item.source {
        case .capture(let capture):
            captureFavorites = try toggled(captureFavorites, key: GalleryItem.captureFavoriteKey(capture))
        case .cloud(let cloud):
            cloudFavorites = try toggled(cloudFavorites, key: cloud.favoriteKey)
        case .device(let asset):
            let value = !isFavorite(item)
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: asset).isFavorite = value
            }
            deviceFavorites[asset.localIdentifier] = value
            if tab == .favorites { updateProjection() }
        }
    }

    private func toggled(_ data: Data, key: String) throws -> Data {
        var keys = Self.decode(data)
        if !keys.insert(key).inserted { keys.remove(key) }
        return try JSONEncoder().encode(keys)
    }

    private var protectedSelection: Bool {
        !selected.isSubset(of: Set(projection.items.map(\.id)))
    }

    private func selectAllRows() {
        visibleHistoryCount = max(visibleHistoryCount, projection.rows.count)
        selected = Set(projection.rows.map(\.id))
        updateProjection()
    }

    private func prepareStorage(_ offline: Bool) {
        let rows = projection.rows.filter { selected.contains($0.id) }
        guard !rows.isEmpty, rows.count == selected.count else {
            message = "A seleção mudou. Confira as fotos e tente novamente."
            return
        }
        let organizations = stampProfiles.organizationIdentityUserID == business.userID
            ? Set(stampProfiles.organizationProfiles.map(\.id)) : []
        storageBatch = GalleryStorageBatch(rows: rows, offline: offline, owner: business.userID,
            pending: pendingUploadIDs, profiles: Set(stampProfiles.profiles.map(\.id)), organizations: organizations)
    }

    private func shareSelection(_ items: [GalleryItem]) {
        guard !protectedSelection else { return }
        shareItems(items.filter { selected.contains($0.id) })
    }

    private func makeDragItems(_ items: [GalleryItem]) -> [UIDragItem] {
        guard !items.isEmpty else { return [] }
        return items.map { item in
            let provider = NSItemProvider()
            let type = item.isVideo ? UTType.movie.identifier : UTType.image.identifier
            provider.registerFileRepresentation(forTypeIdentifier: type, fileOptions: [], visibility: .all) { completion in
                let progress = Progress(totalUnitCount: 100)
                let task = Task { @MainActor in
                    let directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent("PhotomarkDrag-\(UUID().uuidString)", isDirectory: true)
                    do {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let file = try await item.copy(to: directory) { fraction in
                            progress.completedUnitCount = Int64(max(0, min(1, fraction)) * 100)
                        }
                        try Task.checkCancellation()
                        progress.completedUnitCount = 100
                        completion(file, false, nil)
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 600) {
                            try? FileManager.default.removeItem(at: directory)
                        }
                    } catch {
                        try? FileManager.default.removeItem(at: directory)
                        completion(nil, false, error)
                    }
                }
                progress.cancellationHandler = { task.cancel() }
                return progress
            }
            return UIDragItem(itemProvider: provider)
        }
    }

    private func shareItems(_ chosen: [GalleryItem]) {
        guard !busy, !chosen.isEmpty else { return }
        FotomarcoHaptics.play(.quickShare)
        shared = GalleryShareReview(items: chosen)
    }

    private func trashSelection(_ items: [GalleryItem]) {
        let chosen = items.filter { selected.contains($0.id) }
        guard !busy, !protectedSelection, !chosen.isEmpty,
              chosen.allSatisfy({ organizationActions.canModify($0) && $0.canTrash }) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                for item in chosen where item.hasOrganizationScope {
                    try await GalleryOrganizationActions.requireModification(of: item)
                }
            } catch {
                message = "Nenhuma foto foi movida. Não foi possível validar a permissão da organização."
                await organizationActions.refresh()
                return
            }
            var failed = false
            var deleted = Set<String>()
            for item in chosen {
                if case .device = item.source, !item.hasOrganizationScope { continue }
                do { try await item.moveToTrash(); deleted.insert(item.storageID) } catch { failed = true }
            }
            let assets = chosen.compactMap { item -> PHAsset? in
                if case .device(let asset) = item.source, !item.hasOrganizationScope { return asset }
                return nil
            }
            if !assets.isEmpty {
                if assets.allSatisfy({ $0.canPerform(.delete) }) {
                    do {
                        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
                        deleted.formUnion(assets.map { "device/" + $0.localIdentifier })
                        for item in chosen where deleted.contains(item.storageID) {
                            if let id = item.captureIDForUpload { CloudThumbnailCache.setHidden(true, captureID: id) }
                        }
                    } catch {
                        if (error as NSError).code != PHPhotosError.Code.userCancelled.rawValue { failed = true }
                    }
                } else { failed = true }
            }
            if !deleted.isEmpty {
                local.removeAll { deleted.contains($0.storageID) }
                trackedPhotos.removeAll { deleted.contains($0.storageID) }
                remote.removeAll { deleted.contains($0.storageID) }
                resetSelection()
                updateProjection()
                if chosen.contains(where: { $0.origin != .local && deleted.contains($0.storageID) }) { cloudRefresh += 1 }
            }
            if failed { message = "Alguns itens não puderam ser movidos. Verifique as permissões e os envios pendentes." }
            reloadVersion += 1
        }
    }

    private func personalBatchItem(_ item: GalleryItem) -> Bool {
        guard !stampProfiles.isOrganizationSelected, !item.isVideo, item.trashedAt == nil,
              let profileID = item.profile?.id, stampProfiles.profiles.contains(where: { $0.id == profileID }),
              let captureID = item.captureIDForUpload else { return false }
        if stampProfiles.organizationProfiles.contains(where: { $0.id == profileID }), item.profile?.scope != "local" { return false }
        if item.profile?.scope == "organization" { return false }
        return !pendingUploadIDs.contains(captureID)
    }

    private func validateBatchSource(_ source: GalleryMigrationSource, requireRecord: Bool = false) async -> Bool {
        guard personalBatchItem(source.item), let profileID = source.item.profile?.id,
              archive.accounts.contains(where: { $0.id == source.cloud.destination }) else { return false }
        let captureID = source.cloud.captureID
        let valid = await Task.detached(priority: .utility) {
            PhotoProfileIndex.permitsPersonalBatch(captureID: captureID, profileID: profileID, requireRecord: requireRecord)
        }.value
        return valid && personalBatchItem(source.item)
            && archive.accounts.contains(where: { $0.id == source.cloud.destination })
    }

    private func accountLabel(_ account: CloudArchiveAccounts.Account) -> String {
        let provider = account.id.provider == .googleDrive ? "Google Drive" : "OneDrive"
        return "\(provider) · \(account.label)"
    }

    private func migrationAction(_ items: [GalleryItem]) -> (() -> Void)? {
        guard (tab == .captures || tab == .favorites), !selected.isEmpty,
              !stampProfiles.isOrganizationSelected else { return nil }
        let chosen = items.filter { selected.contains($0.id) }
        guard !chosen.isEmpty, chosen.count == selected.count else { return nil }
        return {
            FotomarcoHaptics.play(.gallery)
            guard !busy, chosen.allSatisfy(personalBatchItem) else {
                message = "Selecione fotos de perfis pessoais, sem envios pendentes. Fotos de organizações seguem as permissões da organização."
                return
            }
            let accounts = archive.accounts
            let routes = accounts.flatMap { originAccount -> [GalleryMigrationRoute] in
                if let destination, originAccount.id != destination { return [] }
                if origin == .local || (origin == .google && originAccount.id.provider != .googleDrive)
                    || (origin == .oneDrive && originAccount.id.provider != .oneDrive) { return [] }
                let sources = chosen.compactMap { item -> GalleryMigrationSource? in
                    for copy in [item.source] + item.copies {
                        if case .cloud(let cloud) = copy, cloud.destination == originAccount.id, cloud.trashedAt == nil {
                            return .init(item: item, cloud: cloud)
                        }
                    }
                    return nil
                }
                guard sources.count == chosen.count else { return [] }
                return accounts.filter { $0.id.provider != originAccount.id.provider }.map { target in
                    .init(sources: sources, from: accountLabel(originAccount), target: target.id, to: accountLabel(target))
                }
            }
            guard !routes.isEmpty else {
                message = "Selecione fotos da mesma conta de origem e conecte uma conta do outro serviço em Configurações."
                return
            }
            migrationPlan = .init(routes: routes, count: chosen.count)
        }
    }

    private func bulkAction(_ items: [GalleryItem]) -> (() -> Void)? {
        guard tab == .captures, let accountID = destination,
              let account = archive.accounts.first(where: { $0.id == accountID }),
              catalogLoaded, !cloudSyncing, !cloudError, !projection.hasOlderItems, !items.isEmpty else { return nil }
        let sources = items.compactMap { item -> GalleryMigrationSource? in
            guard personalBatchItem(item), case .cloud(let cloud) = item.source, cloud.destination == accountID else { return nil }
            return .init(item: item, cloud: cloud)
        }
        guard sources.count == items.count else { return nil }
        return {
            guard !busy else { return }
            FotomarcoHaptics.play(.gallery)
            bulkConfirmation = ""
            bulkPlan = .init(items: sources, account: accountID, label: accountLabel(account),
                             filter: dateFilterLabel, dateFilter: dateFilter)
            showBulkConfirmation = true
        }
    }

    private func confirmBulkTrash() {
        defer { bulkPlan = nil; bulkConfirmation = "" }
        guard !busy, let plan = bulkPlan, bulkConfirmation.trimmingCharacters(in: .whitespacesAndNewlines) == "EXCLUIR",
              tab == .captures, destination == plan.account, dateFilter == plan.dateFilter,
              !cloudError, !cloudSyncing, !projection.hasOlderItems else { return }
        let shown = Set(projection.items.map(\.storageID))
        guard shown == Set(plan.items.map { $0.item.storageID }) else {
            message = "A galeria mudou. Confira o filtro e confirme novamente."
            return
        }
        busy = true
        Task {
            defer { busy = false }
            // Authorize the full frozen batch before making the first change.
            for source in plan.items {
                guard await validateBatchSource(source, requireRecord: true) else {
                    message = "Nenhuma foto foi excluída. Há itens sem permissão ou com envio pendente."
                    return
                }
            }
            var removed = Set<String>()
            for source in plan.items {
                guard await validateBatchSource(source, requireRecord: true) else { continue }
                do {
                    try await source.cloud.moveToTrash()
                    removed.insert(source.item.storageID)
                } catch { continue }
            }
            updateAfterCloudBatch(removed)
            if removed.count == plan.items.count { resetSelection() }
            message = "\(removed.count) de \(plan.items.count) foto(s) movidas para a lixeira. Outras cópias e fotos fora do filtro foram mantidas."
        }
    }

    private func updateAfterCloudBatch(_ removed: Set<String>) {
        remote.removeAll { removed.contains($0.storageID) }
        catalogLoaded = false
        cloudRefresh += 1
        updateProjection()
    }

    private func runMigration(_ plan: GalleryMigrationPlan, route: GalleryMigrationRoute) {
        guard !busy, route.sources.count == plan.count, plan.count > 0,
              archive.accounts.contains(where: { $0.id == route.target }) else { return }
        busy = true
        migrationProgress = .init(completed: 0, total: plan.count)
        Task {
            defer { busy = false; migrationProgress = nil }
            var copied = 0
            var existing = 0
            for (index, source) in route.sources.enumerated() {
                defer { migrationProgress = .init(completed: index + 1, total: plan.count) }
                guard await validateBatchSource(source), let profileID = source.item.profile?.id,
                      archive.accounts.contains(where: { $0.id == route.target }) else { continue }
                do {
                    switch try await GalleryCloudMigration.shared.copy(source.cloud, to: route.target, profileID: profileID) {
                    case .copied: copied += 1
                    case .alreadyPresent: existing += 1
                    }
                } catch { continue }
            }
            if copied > 0 || existing > 0 { updateAfterCloudBatch([]) }
            let failed = plan.count - copied - existing
            if failed == 0 { resetSelection() }
            message = "Copiadas: \(copied). Já estavam no destino: \(existing)."
                + (failed > 0 ? " Não copiadas: \(failed)." : "")
                + " Nenhum original foi excluído."
        }
    }

    private func restore(_ item: GalleryItem) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await item.restore()
                localTrash.removeAll { $0.storageID == item.storageID }
                remoteTrash.removeAll { $0.storageID == item.storageID }
                trashItem = nil
                updateProjection()
                if item.origin != .local { catalogLoaded = false; cloudRefresh += 1 }
                reloadVersion += 1
            } catch { message = "Não foi possível restaurar este item." }
        }
    }
}
