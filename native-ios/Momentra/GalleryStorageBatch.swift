import Foundation
import Photos
import ImageIO
import UniformTypeIdentifiers
import SwiftUI

extension GalleryItem {
    var pinFilename: String? {
        switch source {
        case .capture(let file): file.url.lastPathComponent
        case .cloud(let cloud): cloud.name
        case .device: nil
        }
    }

    @MainActor var personalPinKey: GalleryStorageKey? {
        guard !isVideo, trashedAt == nil, let profile, profile.organizationID == nil, profile.scope == "local",
              let id = captureIDForUpload, PhotoProfileIndex.explicitlyPersonal(id, profileID: profile.id) else { return nil }
        var sourceKey = storageID
        let version: String
        switch source {
        case .cloud(let cloud):
            guard let metadata = CloudArchiveFilename(cloud.name), metadata.profile?.id == profile.id,
                  metadata.captureID == id, CloudArchiveAccounts.shared.accounts.contains(where: { $0.id == cloud.destination }),
                  let revision = cloud.catalogEntry.revision, !revision.isEmpty else { return nil }
            version = revision
        case .device(let asset):
            guard PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject != nil,
                  let modified = asset.modificationDate else { return nil }
            version = String(modified.timeIntervalSinceReferenceDate)
        case .capture(let file):
            sourceKey = "capture/" + (file.isProcessed ? "processed/" : "original/") + file.url.lastPathComponent
            guard let facts = try? file.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let date = facts.contentModificationDate, let bytes = facts.fileSize else { return nil }
            version = "\(date.timeIntervalSinceReferenceDate)/\(bytes)"
        }
        let owner = BusinessIdentity.shared.userID.map { "user/" + $0 } ?? "local-device"
        return .init(owner: owner, profile: profile.historicalKey, source: sourceKey, version: version)
    }
}

struct GalleryStorageBatch: Identifiable {
    let id = UUID()
    let rows: [GalleryCaptureRow]
    let offline: Bool
    let owner: String?
    let pending: Set<UUID>
    let profiles: Set<UUID>
    let organizations: Set<UUID>
}

enum GalleryStorageDestination: Hashable {
    case personal(CloudDeliveryPlan.Destination, String)
    case organization(String, String)
    var title: String {
        switch self {
        case .personal(_, let name): name
        case .organization(_, let name): name + " · Google Drive"
        }
    }
    var corporate: Bool { if case .organization = self { return true }; return false }
}

@MainActor
enum GalleryStorageTransfer {
    // Existing owner files require no write or removal. Fetch a fresh server
    // manifest once per attempt and match every item in the selection to it.
    @MainActor final class Maintenance {
        private var manifest: [String: BusinessAPIClient.ArchivePhoto]?
        private var scope: String?
        func verify(_ entry: GalleryOwnerPhoto, org: String, api: BusinessAPIClient) async throws {
            let identity = BusinessIdentity.shared
            guard identity.userID == entry.owner, identity.emailVerified else { throw Failure.unauthorized }
            if manifest == nil {
                let token = try await identity.verifiedToken(expectedUserID: entry.owner)
                guard try await api.privateCapability(org, token: token) else { throw Failure.unauthorized }
                let list = try await api.ownerPhotos(organizationID: org, token: token)
                manifest = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
                scope = org
            }
            try Task.checkCancellation()
            guard scope == org, let photo = manifest?[entry.photo.id], photo.fileID == entry.photo.fileID,
                  photo.sha256 == entry.photo.sha256, photo.bytes == entry.photo.bytes,
                  identity.userID == entry.owner, identity.emailVerified else { throw Failure.unauthorized }
        }
    }

    typealias Failure = GalleryOfflineStore.Failure
    static func destinations(_ batch: GalleryStorageBatch) async -> [GalleryStorageDestination] {
        let accounts = CloudArchiveAccounts.shared
        let identity = BusinessIdentity.shared
        var result: [GalleryStorageDestination] = []
        let personal = batch.rows.contains { $0.ordinaryItem?.profile?.scope == "local" }
        if personal {
            for account in accounts.accounts {
                do {
                    try Task.checkCancellation()
                    let token = try await accounts.accessToken(for: account.id)
                    let provider = account.id.provider
                    if provider == .googleDrive { try await GoogleDriveArchive().checkBatchFolder(accessToken: token) }
                    else { try await OneDriveArchive().checkBatchFolder(accessToken: token) }
                    guard accounts.accounts.contains(where: { $0.id == account.id }) else { continue }
                    let name = (provider == .googleDrive ? "Google Drive" : "OneDrive") + " · " + account.label
                    result.append(.personal(account.id, name))
                } catch { continue }
            }
        }
        if let owner = batch.owner, identity.emailVerified, let api = BusinessAPIClient.configured(),
           let token = try? await identity.verifiedToken(expectedUserID: owner),
           let list = try? await api.myOrganizations(token: token) {
            for org in list.organizations {
                guard let id = UUID(uuidString: org.id), batch.organizations.contains(id), org.profileReady == true,
                      BusinessGalleryScope(organization: org, viewerID: owner).includesPrivate,
                      (try? await api.privateCapability(org.id, token: token)) == true,
                      identity.userID == owner, identity.emailVerified else { continue }
                result.append(.organization(org.id, org.name))
            }
        }
        return identity.userID == batch.owner ? result : []
    }

    static func process(_ row: GalleryCaptureRow, batch: GalleryStorageBatch,
                        destination: GalleryStorageDestination?, confirmed: Bool, release: Bool, maintenance: Maintenance) async throws {
        let identity = BusinessIdentity.shared
        let store = GalleryOfflineStore.shared
        try Task.checkCancellation()
        guard identity.userID == batch.owner else { throw Failure.unauthorized }
        if case .privatePhoto(let entry) = row {
            // No independent offline grant exists for the private archive.
            // Revalidate the existing file in place. Never copy it to a personal account.
            guard entry.business == nil, !batch.offline, confirmed, case .organization(let org, _) = destination,
                  org.lowercased() == entry.organization.lowercased(), entry.owner == batch.owner,
                  let api = BusinessAPIClient.configured() else { throw Failure.unsupported }
            try await maintenance.verify(entry, org: org, api: api)
            return
        }
        guard let item = row.ordinaryItem, let profile = item.profile, batch.profiles.contains(profile.id),
              let capture = item.captureIDForUpload, !batch.pending.contains(capture),
              let key = item.personalPinKey else { throw Failure.unsupported }

        let check: () throws -> Void = {
            try Task.checkCancellation()
            guard identity.userID == batch.owner, item.personalPinKey == key else { throw Failure.unauthorized }
            if case .personal(let account, _) = destination {
                guard CloudArchiveAccounts.shared.accounts.contains(where: { $0.id == account }) else { throw Failure.unauthorized }
            }
        }
        try check()
        let bytes: Data
        if let pinned = try await store.read(key) {
            bytes = pinned
        } else {
            switch item.source {
            case .cloud(let cloud):
                let token = try await CloudArchiveAccounts.shared.accessToken(for: cloud.destination)
                let version: String
                if cloud.provider == .googleDrive {
                    version = try await GoogleDriveArchive().galleryVersion(id: cloud.catalogEntry.id, name: cloud.name,
                                                                            trashed: false, accessToken: token)
                } else {
                    version = try await OneDriveArchive().galleryVersion(id: cloud.catalogEntry.id, name: cloud.name, accessToken: token)
                }
                guard version == key.version else { throw Failure.conflict }
                bytes = try await cloud.fullBytes()
                let after: String
                if cloud.provider == .googleDrive {
                    after = try await GoogleDriveArchive().galleryVersion(id: cloud.catalogEntry.id, name: cloud.name,
                                                                          trashed: false, accessToken: token)
                } else {
                    after = try await OneDriveArchive().galleryVersion(id: cloud.catalogEntry.id, name: cloud.name, accessToken: token)
                }
                guard after == version else { throw Failure.conflict }
            default:
                let input = try await item.input()
                defer { input.close() }
                let url = input.url
                bytes = try await Task.detached(priority: .utility) { try Data(contentsOf: url) }.value
            }
        }
        let (digest, ext) = try await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  let type = CGImageSourceGetType(source), let ext = UTType(type as String)?.preferredFilenameExtension
            else { throw Failure.unsupported }
            return (GalleryOfflineStore.digest(bytes), ext)
        }.value
        try check()
        if batch.offline {
            try await store.pin(bytes, key: key)
            try check()
            return
        }
        guard let destination, confirmed else { throw Failure.unauthorized }
        switch destination {
        case .personal(let account, _):
            guard let date = item.date else { throw Failure.unsupported }
            let original = item.photoIdentity?.hasSuffix("/original") == true
            guard original || ["jpeg","jpg"].contains(ext) else { throw Failure.unsupported }
            let name = CloudArchiveFilename.make(captureID: capture, capturedAt: date, profile: profile,
                                                 originalExtension: original ? ext : nil)
            try await GalleryCloudMigration.shared.storeOriginal(bytes, name: name, destination: account, check: check)
        case .organization(let org, _):
            guard let owner = batch.owner, let orgID = UUID(uuidString: org), batch.organizations.contains(orgID),
                  let api = BusinessAPIClient.configured(), ["jpeg","jpg"].contains(ext), bytes.count <= 20_000_000
            else { throw Failure.unsupported }
            let token = try await identity.verifiedToken(expectedUserID: owner)
            var receipt = try await api.privateReceipt(org, token: token, digest: digest)
            if !receipt.verified {
                try check()
                receipt = try await api.privateReceipt(org, token: token, digest: digest, confirmedBytes: bytes)
            }
            guard receipt.verified, receipt.bytes == bytes.count, receipt.sha256 == digest,
                  identity.emailVerified else { throw Failure.conflict }
        }
        try check()
        if release { try await store.release(key, verified: digest, bytes: bytes.count, confirmed: confirmed) }
    }
}
