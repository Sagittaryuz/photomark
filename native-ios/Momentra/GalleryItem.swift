import SwiftUI
import Photos

enum GalleryOrigin: String, CaseIterable, Identifiable {
    case local, google, oneDrive
    var id: Self { self }
    var title: String {
        switch self {
        case .local: "Local"
        case .google: "Google Drive"
        case .oneDrive: "OneDrive"
        }
    }
}

struct GalleryOriginMark: View {
    let origin: GalleryOrigin
    let size: CGFloat

    var body: some View {
        switch origin {
        case .local:
            Image("IPhonePhotosMark").renderingMode(.original).resizable().scaledToFit().frame(width: size, height: size)
        case .google, .oneDrive:
            Image(origin == .google ? "GoogleDriveMark" : "OneDriveMark")
                .renderingMode(.original).resizable().scaledToFit().frame(width: size, height: size)
        }
    }
}

struct GalleryItem: Identifiable {
    enum Source {
        case capture(OriginalFile)
        case device(PHAsset)
        case cloud(GalleryCloudItem)
    }

    let source: Source
    let date: Date?
    let profile: CaptureProfileTag?
    var deviceCaptureID: UUID? = nil
    var copies: [Source] = []
    /// True only for an exact provider/account/file receipt in the local journal.
    var verifiedCloudCopy = false
    /// Older favorite keys did not include the profile. Never apply one to an
    /// identity that is now represented by more than one independent row.
    var allowsLegacyFavorite = true

    struct StorageBadge: Identifiable {
        let id: String
        let origin: GalleryOrigin
        let label: String
        var usesInternalDrive = false

        static let photomark = Self(id: "local/momentra", origin: .local, label: "No iPhone · Photomark",
                                    usesInternalDrive: true)
        static let photos = Self(id: "local/photos", origin: .local, label: "No iPhone · Fotos")
    }

    var photoIdentity: String? {
        let captureID: UUID?
        let variant: String
        switch source {
        case .capture(let item):
            guard !item.isVideo else { return nil }
            captureID = UUID(uuidString: item.url.deletingPathExtension().lastPathComponent)
            variant = item.isProcessed ? "processed" : "original"
        case .device(let asset):
            guard asset.mediaType == .image else { return nil }
            captureID = deviceCaptureID
            variant = "processed"
        case .cloud(let item):
            captureID = item.captureID
            variant = item.isOriginal ? "original" : "processed"
        }
        return captureID.map { "photo/\($0.uuidString)/\(variant)" }
    }

    var scopedPhotoIdentity: String? {
        guard let photoIdentity, let profile,
              (profile.scope == "local" && profile.organizationID == nil ||
               profile.scope == "organization" && profile.organizationID == profile.id) else { return nil }
        switch source {
        case .capture: break
        case .device: guard deviceCaptureID != nil else { return nil }
        case .cloud: guard verifiedCloudCopy else { return nil }
        }
        let scope = profile.scope ?? ""
        let organization = profile.organizationID?.uuidString ?? ""
        return "profile/\(scope)/\(organization)/\(profile.id.uuidString)/\(photoIdentity)"
    }

    var id: String { scopedPhotoIdentity ?? storageID }

    var captureIDForUpload: UUID? {
        switch source {
        case .capture(let item): return UUID(uuidString: item.url.deletingPathExtension().lastPathComponent)
        case .device: return deviceCaptureID
        case .cloud(let item): return item.captureID
        }
    }

    /// An unchanged cloud listing need not rebuild the visible gallery.
    /// Compare all metadata used by the gallery, including remote revision and account.
    static func sameCloudSnapshot(_ left: [GalleryItem], _ right: [GalleryItem]) -> Bool {
        guard left.count == right.count else { return false }
        return zip(left, right).allSatisfy { old, new in
            guard case .cloud(let a) = old.source, case .cloud(let b) = new.source else { return false }
            return a.destination == b.destination && a.catalogEntry == b.catalogEntry &&
                a.accountLabel == b.accountLabel && a.trashedAt == b.trashedAt && a.canRestore == b.canRestore &&
                old.date == new.date && old.profile == new.profile && old.verifiedCloudCopy == new.verifiedCloudCopy
        }
    }

    var storageID: String {
        switch source {
        case .capture(let item): "capture/" + item.url.path
        case .device(let asset): "device/" + asset.localIdentifier
        case .cloud(let item): "cloud/" + item.id
        }
    }

    var origin: GalleryOrigin {
        switch source {
        case .capture, .device: .local
        case .cloud(let item): item.provider == .googleDrive ? .google : .oneDrive
        }
    }

    var isVideo: Bool {
        switch source {
        case .capture(let item): item.isVideo
        case .device(let asset): asset.mediaType == .video
        case .cloud: false
        }
    }

    private var sources: [Source] { [source] + copies }

    var storageBadges: [StorageBadge] {
        var seen = Set<String>()
        return sources.compactMap { source in
            let badge: StorageBadge
            switch source {
            case .capture:
                badge = .photomark
            case .device:
                badge = .photos
            case .cloud(let item):
                let origin: GalleryOrigin = item.provider == .googleDrive ? .google : .oneDrive
                badge = .init(id: origin.rawValue + "/" + item.destination.accountHash,
                              origin: origin, label: "\(origin.title) · \(item.accountLabel)")
            }
            return seen.insert(badge.id).inserted ? badge : nil
        }
    }

    static func grouped(_ items: [GalleryItem], origin: GalleryOrigin?, profile: UUID?,
                        destination: CloudDeliveryPlan.Destination? = nil, profileScope: String? = nil,
                        requiresKnownScope: Bool = false) -> [GalleryItem] {
        let legacyCandidates = Dictionary(grouping: items.filter { $0.photoIdentity != nil }, by: { $0.photoIdentity! })
        let ambiguousLegacy = Set(legacyCandidates.compactMap { key, values in
            Set(values.map(\.id)).count > 1 ? key : nil
        })
        func matches(_ item: GalleryItem) -> Bool {
            guard let tag = item.profile else { return profile == nil }
            return GalleryProfileVisibility.matches(id: tag.id, scope: tag.scope, organizationID: tag.organizationID,
                selectedID: profile, selectedScope: profileScope, requiresKnownScope: requiresKnownScope)
        }
        // A matching copy cannot promote a different file with the same UUID.
        let scoped: [GalleryItem]
        if profile != nil && profileScope == "organization" {
            scoped = items.filter(matches)
        } else if profile != nil && profileScope == "local" {
            scoped = items.filter { $0.profile?.organizationID == nil && $0.profile?.scope != "organization" }
        } else { scoped = items }
        return Dictionary(grouping: scoped, by: \.id).values.compactMap { copies in
            guard profile == nil || copies.contains(where: matches),
                  let primary = copies.first(where: { item in
                      guard origin == nil || item.origin == origin else { return false }
                      guard let destination else { return true }
                      guard case .cloud(let cloud) = item.source else { return false }
                      return cloud.destination == destination
                  }) else { return nil }
            var unique = Set([primary.storageID])
            let allowsLegacy = primary.photoIdentity.map { !ambiguousLegacy.contains($0) } ?? true
            guard copies.count > 1 else {
                var single = primary
                single.allowsLegacyFavorite = allowsLegacy
                return single
            }
            return GalleryItem(source: primary.source, date: copies.compactMap(\.date).first,
                               profile: primary.profile, deviceCaptureID: primary.deviceCaptureID,
                               copies: copies.compactMap { unique.insert($0.storageID).inserted ? $0.source : nil },
                               verifiedCloudCopy: primary.verifiedCloudCopy, allowsLegacyFavorite: allowsLegacy)
        }
    }

    /// Removed local profiles remain discoverable only through existing capture
    /// tags. Unknown origins are kept separate and are never assigned to a team.
    static func historicalProfiles(_ items: [GalleryItem], localIDs: Set<UUID>, personalID: UUID) -> [CaptureProfileTag] {
        var seen = Set<String>()
        return items.compactMap(\.profile).filter { tag in
            guard GalleryProfileVisibility.isHistorical(id: tag.id, scope: tag.scope, organizationID: tag.organizationID,
                  localIDs: localIDs, personalID: personalID) else { return false }
            return seen.insert(tag.id.uuidString + "|" + (tag.scope ?? "unscoped")).inserted
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var displaySource: String {
        switch source {
        case .capture: "Capturas do Photomark"
        case .device: "Fotos do iPhone"
        case .cloud(let item): "\(origin.title) · \(item.accountLabel)"
        }
    }

    var keywordText: String {
        let names = sources.compactMap { source -> String? in
            if case .cloud(let item) = source { return item.name }
            return nil
        }
        return ([isVideo ? "Vídeo" : "Foto", displaySource, profile?.name ?? "",
                 date?.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(GalleryDateSelection.brazilianLocale)) ?? ""] + storageBadges.map(\.label) + names)
            .joined(separator: " ")
    }

    var trashedAt: Date? {
        switch source {
        case .capture(let item): item.trashedAt
        case .cloud(let item): item.trashedAt
        case .device: nil
        }
    }

    func daysRemaining(at now: Date = .now) -> Int? {
        guard let trashedAt else { return nil }
        let remaining = OriginalStore.retention - now.timeIntervalSince(trashedAt)
        return min(30, max(0, Int(ceil(remaining / 86_400))))
    }

    var hasOrganizationScope: Bool {
        profile?.organizationID != nil || profile?.scope == "organization"
    }

    var canRestore: Bool {
        switch source {
        case .capture: true
        case .cloud(let item): item.canRestore
        case .device: false
        }
    }

    var canTrash: Bool {
        if case .device(let asset) = source { return asset.canPerform(.delete) }
        return true
    }

    var trashMessage: String {
        let message = switch source {
        case .capture: "Restaure pela Lixeira do Photomark em até 30 dias."
        case .device: "O item vai para o álbum Apagados do app Fotos, onde pode ser recuperado por até 30 dias."
        case .cloud: "O arquivo vai para a lixeira da conta \(origin.title)."
        }
        guard !copies.isEmpty else { return message }
        return "A cópia de \(displaySource) será movida. As demais continuam disponíveis. \(message)"
    }

    var canFavorite: Bool {
        if case .device(let asset) = source { return asset.canPerform(.properties) }
        return true
    }

    func isFavorite(in captures: Set<String>, cloud: Set<String>, device: [String: Bool]) -> Bool {
        if photoIdentity != nil {
            if captures.contains("unfavorite/" + id) { return false }
            if captures.contains(id) { return true }
        }
        if allowsLegacyFavorite, let photoIdentity {
            if captures.contains("unfavorite/" + photoIdentity) { return false }
            if captures.contains(photoIdentity) { return true }
        }
        return sources.contains { source in
            switch source {
            case .capture(let item): captures.contains(Self.captureFavoriteKey(item))
            case .device(let asset): device[asset.localIdentifier] ?? asset.isFavorite
            case .cloud(let item): cloud.contains(item.favoriteKey)
            }
        }
    }

    static func captureFavoriteKey(_ item: OriginalFile) -> String {
        item.url.deletingLastPathComponent().lastPathComponent + "/" + item.url.lastPathComponent
    }

    @MainActor @ViewBuilder func thumbnail() -> some View {
        switch source {
        case .capture(let item): Thumbnail(url: item.url, isVideo: item.isVideo)
        case .device(let asset): DeviceThumbnail(asset: asset)
        case .cloud(let item): item.thumb()
        }
    }

    @MainActor @ViewBuilder func mapThumbnail() -> some View {
        switch source {
        case .cloud(let item):
            if let local = copies.first(where: { source in
                switch source { case .capture, .device: true; case .cloud: false }
            }) {
                switch local {
                case .capture(let file): Thumbnail(url: file.url, isVideo: file.isVideo)
                case .device(let asset): DeviceThumbnail(asset: asset)
                case .cloud: item.mapThumb()
                }
            } else { item.mapThumb() }
        default: thumbnail()
        }
    }

    @MainActor @ViewBuilder func preview(active: Bool) -> some View {
        switch source {
        case .capture(let item): CapturePage(item: item, active: active)
        case .device(let asset):
            if isVideo { DeviceVideoPreview(asset: asset, active: active) }
            else if active { DeviceThumbnail(asset: asset, fullView: true) }
        case .cloud(let item): item.fullImage(active: active)
        }
    }

    var visualSearchKey: String? {
        guard !isVideo else { return nil }
        let revision: String
        switch source {
        case .capture(let file): revision = file.isProcessed ? "processed" : "original"
        case .device(let asset): revision = String(asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0)
        case .cloud(let item): revision = item.catalogEntry.revision ?? item.name
        }
        return GalleryVisualIndex.key(for: storageID + "|" + revision)
    }

    @MainActor
    func visualSearchImage() async throws -> GalleryVisualImage? {
        guard !isVideo else { return nil }
        switch source {
        case .capture(let file):
            return .file(PhotoEditorInput(url: file.url), stamped: file.isProcessed)
        case .device(let asset):
            guard let image = await Self.searchPreview(for: asset) else { return nil }
            return .thumbnail(image, stamped: deviceCaptureID != nil)
        case .cloud(let item):
            for copy in copies {
                if case .capture(let file) = copy, FileManager.default.fileExists(atPath: file.url.path) {
                    return .file(PhotoEditorInput(url: file.url), stamped: file.isProcessed)
                }
            }
            guard let thumbnail = await item.visualSearchThumbnail() else { return nil }
            return .thumbnail(thumbnail, stamped: !item.isOriginal)
        }
    }

    private static func searchPreview(for asset: PHAsset) async -> CGImage? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let options = PHImageRequestOptions()
                options.isSynchronous = true
                options.isNetworkAccessAllowed = false
                options.deliveryMode = .highQualityFormat
                options.resizeMode = .fast
                var bitmap: CGImage?
                PHImageManager.default().requestImage(for: asset,
                    targetSize: CGSize(width: 512, height: 512), contentMode: .aspectFit, options: options) { image, _ in
                    bitmap = image?.cgImage
                }
                continuation.resume(returning: bitmap)
            }
        }
    }

    @MainActor func input() async throws -> PhotoEditorInput {
        switch source {
        case .capture(let item):
            if !item.isVideo, let id = UUID(uuidString: item.url.deletingPathExtension().lastPathComponent) {
                let root = item.url.deletingLastPathComponent().deletingLastPathComponent()
                try await DeferredPhotoRecovery.waitForFinal(captureID: id, root: root)
            }
            return PhotoEditorInput(url: item.url)
        case .device(let asset): return try await DevicePhotoFile.editorInput(asset)
        case .cloud(let item): return try await item.load()
        }
    }

    @MainActor func copy(to directory: URL, progress: (@Sendable (Double) -> Void)? = nil,
                         cloudLocalRoot: URL? = nil) async throws -> URL {
        // The visible storage account decides the badge and destructive actions, not
        // which matching, full-resolution copy supplies bytes to the share sheet.
        for candidate in sources {
            guard case .capture(let file) = candidate else { continue }
            try Task.checkCancellation()
            if let copy = try await Self.copyLocalCaptureForShare(file, to: directory) { return copy }
        }
        // An iCloud-optimized Photos entry is not necessarily local. Don't wait
        // for it to download if we're only trying an alternate copy.
        if case .device(let asset) = source {
            return try await DevicePhotoFile.copy(asset, to: directory.appendingPathComponent("Foto"), progress: progress)
        }
        for candidate in copies {
            guard case .device(let asset) = candidate else { continue }
            try Task.checkCancellation()
            if let copy = try? await DevicePhotoFile.copy(asset, to: directory.appendingPathComponent("Foto"),
                                                          allowsNetwork: false) { return copy }
        }
        try Task.checkCancellation()
        if case .cloud(let item) = source {
            return try await item.copy(to: directory, progress: progress, localRoot: cloudLocalRoot)
        }
        if let alternate = copies.compactMap({ source -> GalleryCloudItem? in
            if case .cloud(let item) = source { return item }
            return nil
        }).first {
            return try await alternate.copy(to: directory, progress: progress, localRoot: cloudLocalRoot)
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private static func copyLocalCaptureForShare(_ file: OriginalFile, to directory: URL) async throws -> URL? {
        let source = file.url
        let root = source.deletingLastPathComponent().deletingLastPathComponent()
        let target = directory.appendingPathComponent(source.lastPathComponent)
        let cacheID = !file.isVideo && file.isProcessed && file.trashedAt == nil
            ? UUID(uuidString: source.deletingPathExtension().lastPathComponent) : nil
        if let cacheID { try await DeferredPhotoRecovery.waitForFinal(captureID: cacheID, root: root) }
        return try await Task.detached(priority: .userInitiated) { () -> URL? in
            try CloudArchiveJournal(root: root).serializeCleanup {
                do {
                    if try CloudThumbnailCache.copyFullResolutionFile(source, to: target) { return target }
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                    // The legacy Photos cleanup may have just moved this capture to the full-resolution cache.
                }
                if let cacheID, try CloudThumbnailCache.copyShareOriginal(root: root, captureID: cacheID, to: target) {
                    return target
                }
                return nil
            }
        }.value
    }

    @MainActor func moveToTrash() async throws {
        try await GalleryOrganizationActions.requireModification(of: self)
        switch source {
        case .capture(let item):
            try await Task.detached(priority: .utility) { try OriginalStore.moveToTrash(item) }.value
        case .device(let asset):
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets([asset] as NSArray) }
        case .cloud(let item):
            try await item.moveToTrash()
        }
        if let id = captureIDForUpload { CloudThumbnailCache.setHidden(true, captureID: id) }
    }

    @MainActor func restore() async throws {
        try await GalleryOrganizationActions.requireModification(of: self)
        switch source {
        case .capture(let item):
            try await Task.detached(priority: .utility) { try OriginalStore.restore(item) }.value
        case .cloud(let item):
            try await item.restore()
        case .device:
            throw CocoaError(.featureUnsupported)
        }
        if let id = captureIDForUpload { CloudThumbnailCache.setHidden(false, captureID: id) }
    }
}
