import Foundation
import Photos
import Combine
import UIKit
import ImageIO

/// A single full-size read supplies both the viewport and its information panel.
/// No thumbnail, editor export or filename is used to infer camera metadata.
struct GalleryOpenedPhoto {
    let image: UIImage
    let details: GalleryPhotoMetadata
    let filename: String?
    let variant: String?
    let availability: Availability

    enum Availability: Sendable {
        case device, pendingSync, offline, cachedPrivate, cachedTemporary, cloud, photoLibrary

        var label: String {
            switch self {
            case .device: return "No aparelho"
            case .pendingSync: return "No aparelho · aguardando sincronização"
            case .offline: return "Disponível offline"
            case .cachedPrivate: return "Em cache · exige confirmação de acesso online"
            case .cachedTemporary: return "Em cache temporário"
            case .cloud: return "Disponível pela nuvem"
            case .photoLibrary: return "Biblioteca do Fotos"
            }
        }

        var symbol: String {
            switch self {
            case .device: return "iphone"
            case .pendingSync: return "arrow.clockwise"
            case .offline: return "arrow.down.circle"
            case .cachedPrivate: return "externaldrive"
            case .cachedTemporary: return "externaldrive"
            case .cloud: return "cloud"
            case .photoLibrary: return "photo.on.rectangle"
            }
        }
    }

    static func decode(_ data: Data, name: String?, variant: String?, availability: Availability) async throws -> Self {
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetStatus(source) == .statusComplete else { throw CocoaError(.fileReadCorruptFile) }
            return Self(image: image, details: GalleryPhotoMetadata(source: source, bytes: data.count),
                        filename: name, variant: variant, availability: availability)
        }.value
    }

    @MainActor static func read(_ row: GalleryCaptureRow) async throws -> Self {
        switch row {
        case .privatePhoto(let owner):
            guard let api = BusinessAPIClient.configured() else { throw BusinessAPIClient.Failure.notConfigured }
            let data = try await owner.bytes(api: api, priority: .original)
            // A successful network read is not proof that the bounded private
            // cache accepted the bytes. Check the scoped file and its digest.
            let key = owner.key(thumbnail: false)
            let cached = await GalleryOriginalStore.ownerOriginals.read(key.originalFields,
                expectedSHA: owner.photo.sha256, bytes: owner.photo.bytes) != nil
            guard !Task.isCancelled, BusinessIdentity.shared.userID == owner.owner,
                  BusinessIdentity.shared.emailVerified else { throw CancellationError() }
            let result = try await decode(data, name: nil, variant: owner.business == nil ? "Privada" : "Processada",
                                          availability: cached ? .cachedPrivate : .cloud)
            guard !Task.isCancelled, BusinessIdentity.shared.userID == owner.owner,
                  BusinessIdentity.shared.emailVerified else { throw CancellationError() }
            await owner.rememberLocation(result.details)
            return result
        case .ordinary(let item):
            if let key = item.personalPinKey, let data = try? await GalleryOfflineStore.shared.read(key),
               item.personalPinKey == key {
                let result = try await decode(data, name: item.pinFilename, variant: nil, availability: .offline)
                guard !Task.isCancelled, item.personalPinKey == key else { throw CancellationError() }
                return result
            }
            switch item.source {
            case .capture(let file):
                let accounts = Set(CloudArchiveAccounts.shared.accounts.map(\.id))
                let result = try await Task.detached(priority: .userInitiated) {
                    try GalleryCaptureRead.resolve(url: file.url, stamped: file.isProcessed,
                        inTrash: file.trashedAt != nil, destinations: accounts)
                }.value
                let data: Data
                let availability: Availability
                let transferredDestination: CloudDeliveryPlan.Destination?
                switch result {
                case .local(let local, let pendingSync):
                    data = local
                    availability = pendingSync ? .pendingSync : .device
                    transferredDestination = nil
                case .transferred(let transfer):
                    availability = .cloud
                    transferredDestination = transfer.destination
                    data = try await GalleryCloudItem.delivered(transfer,
                        root: file.url.deletingLastPathComponent().deletingLastPathComponent())
                }
                let opened = try await decode(data, name: file.url.lastPathComponent,
                                              variant: file.isProcessed ? "Processada" : "Original", availability: availability)
                if let destination = transferredDestination {
                    guard !Task.isCancelled, CloudArchiveAccounts.shared.accounts.contains(where: { $0.id == destination }) else {
                        throw CancellationError()
                    }
                }
                return opened
            case .cloud(let cloud):
                let result = try await cloud.fullBytesWithCacheStatus()
                let opened = try await decode(result.data, name: cloud.name, variant: cloud.isOriginal ? "Original" : "Processada",
                                              availability: result.cached ? .cachedTemporary : .cloud)
                guard !Task.isCancelled, CloudArchiveAccounts.shared.accounts.contains(where: { $0.id == cloud.destination }) else {
                    throw CancellationError()
                }
                return opened
            case .device(let asset):
                let input = try await DevicePhotoFile.editorInput(asset)
                defer { input.close() }
                let url = input.url
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url, options: .mappedIfSafe)
                }.value
                let resources = PHAssetResource.assetResources(for: asset)
                let name = (resources.first { $0.type == .fullSizePhoto } ?? resources.first { $0.type == .photo })?.originalFilename
                return try await decode(data, name: name, variant: nil, availability: .photoLibrary)
            }
        }
    }
}

@MainActor final class GalleryPhotoReader: ObservableObject {
    struct Request: Equatable {
        let storage: String
        let version: String?
        let destinations: [CloudDeliveryPlan.Destination]
        let owner: String?
        let retry: Int
    }
    @Published private(set) var loaded: GalleryOpenedPhoto?
    @Published private(set) var failed = false
    @Published private(set) var request: Request?
    @Published var retry = 0
    private var generation = UUID()

    func load(_ next: Request?, operation: () async throws -> GalleryOpenedPhoto) async {
        guard !Task.isCancelled else { return }
        if let next, request == next, loaded != nil { return }
        let current = UUID()
        generation = current
        loaded = nil
        failed = false
        request = next
        guard next != nil else { return }
        do {
            let photo = try await operation()
            guard generation == current, !Task.isCancelled else { return }
            loaded = photo
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            failed = true
        }
    }
}
