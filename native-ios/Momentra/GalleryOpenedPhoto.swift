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

    static func decode(_ data: Data, name: String?, variant: String?) async throws -> Self {
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetStatus(source) == .statusComplete else { throw CocoaError(.fileReadCorruptFile) }
            return Self(image: image, details: GalleryPhotoMetadata(source: source, bytes: data.count),
                        filename: name, variant: variant)
        }.value
    }

    @MainActor static func read(_ row: GalleryCaptureRow) async throws -> Self {
        switch row {
        case .privatePhoto(let owner):
            guard let api = BusinessAPIClient.configured() else { throw BusinessAPIClient.Failure.notConfigured }
            let data = try await owner.bytes(api: api, priority: .original)
            return try await decode(data, name: nil, variant: "Privada")
        case .ordinary(let item):
            if let key = item.personalPinKey, let data = try? await GalleryOfflineStore.shared.read(key),
               item.personalPinKey == key {
                return try await decode(data, name: item.pinFilename, variant: "Disponível offline")
            }
            switch item.source {
            case .capture(let file):
                let accounts = Set(CloudArchiveAccounts.shared.accounts.map(\.id))
                let result = try await Task.detached(priority: .userInitiated) {
                    try GalleryCaptureRead.resolve(url: file.url, stamped: file.isProcessed,
                        inTrash: file.trashedAt != nil, destinations: accounts)
                }.value
                let data: Data
                switch result {
                case .local(let local): data = local
                case .transferred(let transfer):
                    data = try await GalleryCloudItem.delivered(transfer,
                        root: file.url.deletingLastPathComponent().deletingLastPathComponent())
                }
                return try await decode(data, name: file.url.lastPathComponent,
                                        variant: file.isProcessed ? "Processada" : "Original")
            case .cloud(let cloud):
                let data = try await cloud.fullBytes()
                return try await decode(data, name: cloud.name, variant: cloud.isOriginal ? "Original" : "Processada")
            case .device(let asset):
                let input = try await DevicePhotoFile.editorInput(asset)
                defer { input.close() }
                let url = input.url
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url, options: .mappedIfSafe)
                }.value
                let resources = PHAssetResource.assetResources(for: asset)
                let name = (resources.first { $0.type == .fullSizePhoto } ?? resources.first { $0.type == .photo })?.originalFilename
                return try await decode(data, name: name, variant: nil)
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
