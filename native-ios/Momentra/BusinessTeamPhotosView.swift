import SwiftUI
import UIKit

/// Thumbnails remain in memory only and are isolated by the signed-in account.
@MainActor private final class TeamPhotoCache {
    static let shared = TeamPhotoCache()
    let images = NSCache<NSString, UIImage>()
    private init() { images.countLimit = 160; images.totalCostLimit = 32 * 1024 * 1024 }
}

/// Prepares small previews only after the server has listed the photos allowed
/// for this identity. It never persists team images across app launches.
@MainActor final class BusinessGalleryWarmup {
    static let shared = BusinessGalleryWarmup()
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var cachedUser: String?

    func start() {
        let identity = BusinessIdentity.shared
        let user = identity.userID
        if cachedUser != user {
            stop()
            TeamPhotoCache.shared.images.removeAllObjects()
            cachedUser = user
        }
        guard task == nil, let user, identity.emailVerified, let api = BusinessAPIClient.configured() else { return }
        let current = UUID()
        generation = current
        task = Task(priority: .utility) { [weak self] in
            defer { if self?.generation == current { self?.task = nil } }
            do {
                let token = try await identity.verifiedToken()
                let organizations = try await api.myOrganizations(token: token).organizations
                var pending: [(String, BusinessAPIClient.TeamPhoto)] = []
                for organization in organizations {
                    var cursor = "", seen = Set<String>()
                    repeat {
                        guard !Task.isCancelled, identity.userID == user else { return }
                        let page = try await api.listTeamPhotos(organizationID: organization.id, cursor: cursor, token: token)
                        guard page.photos.count <= 200 else { throw BusinessAPIClient.Failure.invalidResponse }
                        pending.append(contentsOf: page.photos.map { (organization.id, $0) })
                        cursor = page.nextCursor
                        guard cursor.isEmpty || seen.insert(cursor).inserted else { throw BusinessAPIClient.Failure.invalidResponse }
                    } while !cursor.isEmpty
                }
                for (organizationID, photo) in pending.sorted(by: { $0.1.createdAt > $1.1.createdAt }).prefix(160) {
                    guard !Task.isCancelled, identity.userID == user else { return }
                    let key = "\(user):\(organizationID):\(photo.id):true" as NSString
                    if TeamPhotoCache.shared.images.object(forKey: key) != nil { continue }
                    do {
                        let data = try await api.teamPhotoData(organizationID: organizationID, captureID: photo.id, thumbnail: true, token: token)
                        guard !Task.isCancelled, identity.userID == user else { return }
                        guard let image = UIImage(data: data) else { continue }
                        TeamPhotoCache.shared.images.setObject(image, forKey: key, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count)
                    } catch {
                        guard !Task.isCancelled, identity.userID == user else { return }
                        if case .unauthorized? = error as? BusinessAPIClient.Failure { TeamPhotoCache.shared.images.removeAllObjects(); return }
                    }
                }
            } catch {
                guard !Task.isCancelled, identity.userID == user else { return }
                if case .unauthorized? = error as? BusinessAPIClient.Failure { TeamPhotoCache.shared.images.removeAllObjects() }
            }
        }
    }

    func stop() { task?.cancel(); task = nil; generation = UUID() }
}

struct BusinessTeamPhotosView: View {
    let api: BusinessAPIClient
    let scope: BusinessGalleryScope
    var authorID: String? = nil
    var title: String = "Fotos da organização"
    @State private var photos: [BusinessGalleryScope.Item] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selected: BusinessGalleryScope.Item?
    @State private var showPhotoInfo = false
    @State private var loadID = UUID()
    @ObservedObject private var identity = BusinessIdentity.shared
    @Environment(\.scenePhase) private var phase

    private var authorized: Bool {
        identity.userID == scope.viewerID && identity.emailVerified && phase == .active
    }

    var body: some View {
        ScrollView {
            if authorized {
                if !photos.isEmpty {
                    Text("\(photos.count) fotos").font(.subheadline).foregroundStyle(.white).padding(.vertical, 6)
                } else if loading {
                    ProgressView("Carregando fotos…").padding()
                } else if error == nil {
                    ContentUnavailableView("Nenhuma foto", systemImage: "photo.on.rectangle",
                        description: Text("As capturas da organização aparecerão aqui."))
                }
                if let error {
                    VStack(spacing: 8) {
                        Text(error).font(.footnote).foregroundStyle(.white)
                        Button("Tentar novamente") { Task { await load() } }
                    }.padding()
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(photos) { photo in
                        Button { selected = photo } label: {
                            Color.black.aspectRatio(1, contentMode: .fit)
                                .overlay { picture(photo, thumbnail: true) }.clipped()
                        }.buttonStyle(.plain)
                    }
                }.id(loadID)
                if loading && !photos.isEmpty { ProgressView().padding() }
            }
        }
        .background(.black)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: authorized) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: GalleryOwnerPhoto.accessDenied)) { notice in
            guard let row = notice.object as? GalleryOwnerPhoto, row.owner == scope.viewerID,
                  row.organization == scope.organizationID else { return }
            loadID = UUID()
            loading = false
            photos.removeAll { if case .owner = $0.source { return true }; return false }
            selected = nil
            error = "Acesso ao acervo privado não autorizado."
        }
        .refreshable { await load() }
        .fullScreenCover(item: $selected) { photo in
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()
                if authorized {
                    VStack {
                        picture(photo, thumbnail: false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        HStack(spacing: 4) {
                            let tag = UUID(uuidString: scope.organizationID).map { id in
                                CaptureProfileTag(id: id, name: title, organizationID: id, scope: "organization")
                            }
                            OrganizationPhotoTools(organizationID: scope.organizationID, expectedUser: scope.viewerID,
                                                  photoID: photo.id.capture, date: photoDate(photo), profile: tag) {
                                try await originalBytes(photo)
                            }.id(photo.id.capture)
                            Button { showPhotoInfo = true } label: {
                                Image(systemName: "info.circle").frame(width: 44, height: 44)
                            }.accessibilityLabel("Informações")
                        }.modifier(GalleryControlSurface(rounded: true, interactive: false)).padding(8)
                    }
                }
                Button { selected = nil } label: {
                    Image(systemName: "xmark").font(.headline).padding(16).background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel("Fechar").padding()
            }
            .sheet(isPresented: $showPhotoInfo) {
                NavigationStack {
                    Form {
                        if authorized {
                            LabeledContent("Data", value: PhotomarkLocalization.abbreviatedDate(photoDate(photo)))
                            if case .team(let item) = photo.source {
                                LabeledContent("Arquivo", value: item.filename)
                                LabeledContent("Tamanho", value: ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file))
                            } else {
                                LabeledContent("Origem", value: "Acervo privado da organização")
                            }
                        }
                    }
                    .navigationTitle("Informações")
                    .toolbar { Button("Concluído") { showPhotoInfo = false } }
                }
            }
        }
    }

    private func photoDate(_ item: BusinessGalleryScope.Item) -> Date {
        Date(timeIntervalSince1970: Double(item.createdAt) / 1000)
    }

    @MainActor private func originalBytes(_ item: BusinessGalleryScope.Item) async throws -> Data {
        guard authorized, item.id.organization == scope.organizationID else { throw BusinessAPIClient.Failure.unauthorized }
        switch item.source {
        case .team(let photo):
            let token = try await identity.verifiedToken(expectedUserID: scope.viewerID)
            let data = try await api.teamPhotoData(organizationID: scope.organizationID, captureID: photo.id,
                                                  thumbnail: false, token: token)
            guard authorized, !Task.isCancelled else { throw CancellationError() }
            return data
        case .owner(let photo):
            guard item.id.author == scope.viewerID, scope.allowsPrivate(currentUser: identity.userID, author: authorID)
            else { throw BusinessAPIClient.Failure.unauthorized }
            return try await GalleryOwnerPhoto(organization: scope.organizationID, owner: scope.viewerID, photo: photo)
                .bytes(api: api, priority: .original)
        }
    }

    @ViewBuilder private func picture(_ item: BusinessGalleryScope.Item, thumbnail: Bool) -> some View {
        switch item.source {
        case .team(let photo):
            TeamPhotoImage(api: api, organizationID: scope.organizationID, photo: photo, thumbnail: thumbnail)
        case .owner(let photo):
            if scope.allowsPrivate(currentUser: identity.userID, author: authorID),
               item.id.organization == scope.organizationID, item.id.author == scope.viewerID {
                OwnerArchiveImage(api: api, organizationID: scope.organizationID, ownerID: scope.viewerID,
                                  photo: photo, thumbnail: thumbnail)
            }
        }
    }

    @MainActor private func load() async {
        let requestID = UUID()
        loadID = requestID
        photos = []
        selected = nil
        error = nil
        loading = true
        guard authorized else { return }
        defer { if loadID == requestID { loading = false } }
        do {
            let token = try await identity.verifiedToken(expectedUserID: scope.viewerID)
            var cursor = "", seen = Set<String>()
            var team: [BusinessAPIClient.TeamPhoto] = []
            repeat {
                guard !Task.isCancelled, authorized, loadID == requestID else { return }
                let page = try await api.listTeamPhotos(organizationID: scope.organizationID, cursor: cursor, token: token)
                guard page.photos.count <= 200 else { throw BusinessAPIClient.Failure.invalidResponse }
                team.append(contentsOf: page.photos)
                cursor = page.nextCursor
                guard cursor.isEmpty || seen.insert(cursor).inserted else { throw BusinessAPIClient.Failure.invalidResponse }
            } while !cursor.isEmpty
            guard !Task.isCancelled, authorized, loadID == requestID else { return }
            var archive: [BusinessAPIClient.ArchivePhoto] = []
            if scope.allowsPrivate(currentUser: identity.userID, author: authorID) {
                do {
                    archive = try await api.ownerPhotos(organizationID: scope.organizationID, token: token)
                } catch {
                    guard !Task.isCancelled, authorized, loadID == requestID else { return }
                    self.error = "Não foi possível carregar as fotos privadas desta organização."
                }
            }
            guard !Task.isCancelled, authorized, loadID == requestID else { return }
            photos = scope.items(currentUser: identity.userID, author: authorID, team: team, personalArchive: archive)
        } catch {
            guard !Task.isCancelled, authorized, loadID == requestID else { return }
            if case .unauthorized? = error as? BusinessAPIClient.Failure {
                TeamPhotoCache.shared.images.removeAllObjects()
            }
            self.error = "Não foi possível carregar as fotos. Confira sua conexão e seu acesso."
        }
    }
}


/// Uses a protected temporary copy only after the server revalidates access.
@MainActor
struct OrganizationPhotoTools: View {
    let organizationID: String
    let expectedUser: String
    let photoID: String
    let date: Date
    let profile: CaptureProfileTag?
    let original: () async throws -> Data
    @ObservedObject private var identity = BusinessIdentity.shared
    @Environment(\.scenePhase) private var phase
    @State private var canEdit = false
    @State private var share: GalleryShareBatch?
    @State private var editing = false
    @State private var work: Task<Void, Never>?
    @State private var failure = false

    private var active: Bool {
        phase == .active && identity.emailVerified && identity.userID == expectedUser
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: prepareShare) {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }.accessibilityLabel("Compartilhar")
            if canEdit && active {
                Button { editing = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }.accessibilityLabel("Editar foto")
            }
        }
        .disabled(!active || work != nil)
        .task(id: "\(photoID)/\(active)") {
            canEdit = false
            guard active, profile != nil else { return }
            canEdit = (try? await requireManager()) != nil && !Task.isCancelled
        }
        .onChange(of: active) { _, now in
            if !now { work?.cancel(); work = nil; share = nil; editing = false; canEdit = false }
        }
        .onDisappear { work?.cancel(); work = nil }
        .sheet(item: $share) { batch in
            if active { batch.sheet { share = nil } }
        }
        .sheet(isPresented: $editing) {
            if active, let profile {
                MomentraPhotoEditor(load: {
                    try await requireManager()
                    let data = try await original()
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension("jpg")
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                    return PhotoEditorInput(url: url, temporary: true)
                }, date: date, profile: profile, authorizeSave: { try await requireManager() }) { _ in
                    NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
                }
            }
        }
        .alert("Ação indisponível", isPresented: $failure) {
            Button("OK", role: .cancel) {}
        } message: { Text("Não foi possível confirmar o acesso à foto da organização.") }
    }

    private func requireManager() async throws {
        guard active, let id = UUID(uuidString: organizationID),
              let role = try await GalleryOrganizationActions.currentRole(organizationID: id, expectedUser: expectedUser),
              GalleryOrganizationActions.canManage(role), active else { throw BusinessAPIClient.Failure.unauthorized }
    }

    private func prepareShare() {
        guard active, work == nil else { return }
        work = Task {
            defer { work = nil }
            do {
                let batch = try await GalleryShareBatch.prepare([photoID]) { _, folder in
                    let data = try await original()
                    guard active else { throw CancellationError() }
                    let caption = "Photomark-" + UUID().uuidString + ".jpg"
                    let url = folder.appendingPathComponent(caption)
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                    return url
                }
                guard active, !Task.isCancelled else { return }
                share = batch
            } catch { if active && !Task.isCancelled { failure = true } }
        }
    }
}

private struct TeamPhotoImage: View {
    let api: BusinessAPIClient
    let organizationID: String
    let photo: BusinessAPIClient.TeamPhoto
    let thumbnail: Bool
    @ObservedObject private var identity = BusinessIdentity.shared
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color(white: 0.12)
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else if failed { Image(systemName: "photo").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .task(id: "\(identity.userID ?? ""):\(photo.id):\(thumbnail)") { await load() }
    }

    @MainActor private func load() async {
        image = nil; failed = false
        guard let userID = identity.userID else { return }
        let key = "\(userID):\(organizationID):\(photo.id):\(thumbnail)" as NSString
        if let cached = TeamPhotoCache.shared.images.object(forKey: key) { image = cached; return }
        do {
            let token = try await identity.cachedVerifiedToken()
            let data = try await api.teamPhotoData(organizationID: organizationID, captureID: photo.id, thumbnail: thumbnail, token: token)
            guard !Task.isCancelled, identity.userID == userID, let decoded = UIImage(data: data) else { return }
            TeamPhotoCache.shared.images.setObject(decoded, forKey: key, cost: decoded.cgImage.map { $0.bytesPerRow * $0.height } ?? data.count)
            image = decoded
        } catch { if !Task.isCancelled && identity.userID == userID { failed = true } }
    }
}

/// Private images never enter the team cache, warmup, or delivery paths.
extension GalleryOwnerPhoto {
    static let accessDenied = Notification.Name("PhotomarkOwnerArchiveDenied")
    static let locationAvailable = Notification.Name("PhotomarkOwnerLocationAvailable")

    private var locationFields: [String] { key(thumbnail: false).originalFields + ["location"] }

    func withStoredLocation() async -> Self {
        guard photo.location == nil,
              let bytes = await GalleryOriginalStore.ownerCoordinates.read(locationFields),
              let location = try? JSONDecoder().decode(BusinessAPIClient.ArchiveLocation.self, from: bytes)
        else { return self }
        return withLocation(location)
    }

    @MainActor func rememberLocation(_ metadata: GalleryPhotoMetadata) async {
        let identity = BusinessIdentity.shared
        guard photo.location == nil, identity.userID == owner, identity.emailVerified,
              let latitude = metadata.latitude, let longitude = metadata.longitude else { return }
        let location = BusinessAPIClient.ArchiveLocation(latitude: latitude, longitude: longitude)
        guard let bytes = try? JSONEncoder().encode(location) else { return }
        await GalleryOriginalStore.ownerCoordinates.save(bytes, fields: locationFields)
        guard !Task.isCancelled, identity.userID == owner, identity.emailVerified else { return }
        NotificationCenter.default.post(name: Self.locationAvailable, object: withLocation(location))
    }

    private func withLocation(_ location: BusinessAPIClient.ArchiveLocation) -> Self {
        var photo = photo
        photo.location = location
        return Self(organization: organization, owner: owner, photo: photo, business: business)
    }
    func key(thumbnail: Bool) -> GalleryPreviewQueue.Key {
        .init(owner: owner, organization: organization, capture: photo.id, file: photo.fileID,
              digest: photo.sha256, bytes: photo.bytes, thumbnail: thumbnail)
    }

    @MainActor func bytes(api: BusinessAPIClient, priority: GalleryPreviewQueue.Priority) async throws -> Data {
        let identity = BusinessIdentity.shared
        let thumbnail = priority != .original
        let key = self.key(thumbnail: thumbnail)
        if let business {
            guard business.valid, business.userID == owner,
                  business.organizationID.uuidString.lowercased() == organization.lowercased(),
                  business.id.uuidString.lowercased() == photo.id.lowercased(),
                  business.stamped.sha256 == photo.sha256, business.stamped.byteCount == Int64(photo.bytes)
            else { throw BusinessAPIClient.Failure.unauthorized }
        }
        for attempt in 0...1 {
            guard identity.userID == owner, identity.emailVerified else { throw CancellationError() }
            do {
                if thumbnail, let cached = await GalleryOriginalStore.ownerThumbnails.read(key.originalFields),
                   identity.userID == owner, identity.emailVerified, !Task.isCancelled {
                    return cached
                }
                let data = try await GalleryPreviewQueue.shared.fetch(key, priority: priority) {
                    let token = try await BusinessTokenBinding.acquire(expectedUserID: owner,
                        currentUserID: { identity.userID }, operation: { try await identity.cachedVerifiedToken() })
                    try Task.checkCancellation()
                    if !thumbnail, let cached = await cachedOriginal(for: key) {
                        // A local file is never a grant. Recheck the manifest, folder,
                        // current role, Drive owner and exact version before reuse.
                        let valid: Bool
                        if let business {
                            valid = try await api.confirmsOwnCapture(business, token: token)
                        } else {
                            let request = GalleryOwnerManifestQueue.Key(owner: owner, organization: organization, credential: token)
                            let manifest = try await GalleryOwnerManifestQueue.shared.fetch(request) {
                                try await api.ownerPhotos(organizationID: organization, token: token)
                            }
                            valid = manifest.contains(where: { $0.id == photo.id && $0.fileID == photo.fileID &&
                                $0.bytes == photo.bytes && $0.sha256 == photo.sha256 })
                        }
                        guard valid else {
                            throw business == nil ? BusinessAPIClient.Failure.unauthorized : BusinessAPIClient.Failure.invalidResponse
                        }
                        guard identity.userID == owner, identity.emailVerified else {
                            throw BusinessAPIClient.Failure.unauthorized
                        }
                        if cached.fromDiscardableCache {
                            await GalleryOriginalStore.ownerOriginals.save(cached.data, fields: key.originalFields)
                        }
                        return cached.data
                    }
                    try Task.checkCancellation()
                    let bytes: Data
                    if let business {
                        bytes = try await api.ownStampedCapture(business, thumbnail: thumbnail, token: token)
                        if !thumbnail {
                            let stillAllowed = try await api.confirmsOwnCapture(business, token: token)
                            guard stillAllowed else { throw BusinessAPIClient.Failure.invalidResponse }
                        }
                    } else {
                        bytes = try await api.ownerImage(organizationID: organization, photo: photo,
                                                         thumbnail: thumbnail, token: token)
                    }
                    guard identity.userID == owner, identity.emailVerified else { throw CancellationError() }
                    guard UIImage(data: bytes) != nil else { throw BusinessAPIClient.Failure.invalidResponse }
                    let store = thumbnail ? GalleryOriginalStore.ownerThumbnails : GalleryOriginalStore.ownerOriginals
                    await store.save(bytes, fields: key.originalFields)
                    return bytes
                }
                guard identity.userID == owner, identity.emailVerified else { throw CancellationError() }
                return data
            } catch let error as URLError where attempt == 0 && (priority == .visible || priority == .original) && error.code == .resourceUnavailable {
                try await Task.sleep(for: .seconds(2))
            } catch BusinessAPIClient.Failure.unauthorized {
                if identity.userID == owner && !Task.isCancelled {
                    NotificationCenter.default.post(name: Self.accessDenied, object: self)
                }
                throw BusinessAPIClient.Failure.unauthorized
            }
        }
        throw BusinessAPIClient.Failure.unavailable
    }

    private func cachedOriginal(for key: GalleryPreviewQueue.Key) async -> (data: Data, fromDiscardableCache: Bool)? {
        if let stored = await GalleryOriginalStore.ownerOriginals.read(key.originalFields,
            expectedSHA: photo.sha256, bytes: photo.bytes) { return (stored, false) }
        if let stored = await GalleryOriginalStore.shared.read(key.originalFields,
            expectedSHA: photo.sha256, bytes: photo.bytes) { return (stored, true) }
        return nil
    }
}

struct OwnerArchiveImage: View {
    let api: BusinessAPIClient
    let organizationID: String
    let ownerID: String
    let photo: BusinessAPIClient.ArchivePhoto
    let thumbnail: Bool
    var business: BusinessCloudOnlyReference? = nil
    @ObservedObject private var identity = BusinessIdentity.shared
    @Environment(\.scenePhase) private var phase
    @State private var loaded: (key: GalleryPreviewQueue.Key, image: UIImage)?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        let row = GalleryOwnerPhoto(organization: organizationID, owner: ownerID, photo: photo, business: business)
        let key = row.key(thumbnail: thumbnail)
        let allowed = phase == .active && identity.userID == ownerID && identity.emailVerified
        ZStack {
            Color.black
            if allowed {
                if let loaded, loaded.key == key {
                    Image(uiImage: loaded.image).resizable().aspectRatio(contentMode: thumbnail ? .fill : .fit)
                } else if failed {
                    if thumbnail { Image(systemName: "exclamationmark.icloud").accessibilityLabel("Miniatura indisponível") }
                    else { Button("Tentar abrir novamente") { retry += 1 } }
                } else {
                    if !thumbnail, let data = GalleryPreviewQueue.shared.cached(row.key(thumbnail: true)),
                       let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                    ProgressView()
                }
            }
        }
        .task(id: Request(key: key, allowed: allowed, retry: retry)) {
            failed = false
            loaded = nil
            guard allowed else { return }
            do {
                let data = try await row.bytes(api: api, priority: thumbnail ? .visible : .original)
                guard !Task.isCancelled, identity.userID == ownerID, identity.emailVerified, phase == .active else { return }
                guard let decoded = UIImage(data: data) else { throw BusinessAPIClient.Failure.invalidResponse }
                loaded = (key, decoded)
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private struct Request: Equatable {
        let key: GalleryPreviewQueue.Key
        let allowed: Bool
        let retry: Int
    }
}
