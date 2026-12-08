import Foundation
import UniformTypeIdentifiers

/// Explicit copies between the user's connected archive accounts. No source
/// mutation, no re-encoding, and no use of the capture's auto-delivery queue.
@MainActor
final class GalleryCloudMigration {
    static let shared = GalleryCloudMigration()

    enum Failure: LocalizedError {
        case invalidSource, unavailableAccount, duplicateConflict, busy, protectedProfile

        var errorDescription: String? {
            switch self {
            case .invalidSource: "Selecione uma foto ativa e uma nuvem de destino diferente."
            case .unavailableAccount: "A conta de origem ou destino não está conectada."
            case .duplicateConflict: "Há um arquivo conflitante no destino. Nenhum arquivo foi substituído."
            case .busy: "Já existe uma migração em andamento."
            case .protectedProfile: "A foto não pertence a um perfil pessoal autorizado."
            }
        }
    }

    private struct DriveReservation: Codable {
        let id: String
        let folderID: String
        let fingerprint: CloudFileFingerprint
    }

    private let google = GoogleDriveArchive()
    private let microsoft = OneDriveArchive()
    private var copying = false

    func copy(_ photo: GalleryCloudItem, to destination: CloudDeliveryPlan.Destination, profileID: UUID) async throws {
        guard !copying else { throw Failure.busy }
        guard photo.trashedAt == nil,
              photo.provider != destination.provider,
              let metadata = CloudArchiveFilename(photo.name),
              metadata.captureID == photo.captureID, metadata.isOriginal == photo.isOriginal
        else { throw Failure.invalidSource }
        guard PhotoProfileIndex.permitsPersonalBatch(captureID: photo.captureID, profileID: profileID)
        else { throw Failure.protectedProfile }
        let name = Self.targetName(photo.name, provider: destination.provider,
                                   knownCaptureDate: photo.providerCaptureDate)
        let ext = (name as NSString).pathExtension
        guard let type = UTType(filenameExtension: ext)?.preferredMIMEType,
              ["image/jpeg", "image/heic", "image/heif", "image/png"].contains(type)
        else { throw Failure.invalidSource }

        copying = true
        defer { copying = false }
        let accounts = CloudArchiveAccounts.shared
        try accounts.reload()
        guard accounts.accounts.contains(where: { $0.id == photo.destination }),
              accounts.accounts.contains(where: { $0.id == destination })
        else { throw Failure.unavailableAccount }

        try Task.checkCancellation()
        let sourceToken = try await accounts.accessToken(for: photo.destination)
        let sourceID = photo.catalogEntry.id
        let file: URL
        switch photo.provider {
        case .googleDrive: file = try await google.downloadFile(id: sourceID, accessToken: sourceToken)
        case .oneDrive: file = try await microsoft.download(id: sourceID, accessToken: sourceToken)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let fingerprint = try await Task.detached(priority: .utility) {
            try CloudFileFingerprint.read(file)
        }.value
        try Task.checkCancellation()

        // A disconnected or switched account never falls back to another account.
        guard accounts.accounts.contains(where: { $0.id == photo.destination }),
              accounts.accounts.contains(where: { $0.id == destination })
        else { throw Failure.unavailableAccount }
        let destinationToken = try await accounts.accessToken(for: destination)
        let checkPermission: () throws -> Void = {
            guard accounts.accounts.contains(where: { $0.id == photo.destination }),
                  accounts.accounts.contains(where: { $0.id == destination })
            else { throw Failure.unavailableAccount }
            guard PhotoProfileIndex.permitsPersonalBatch(captureID: photo.captureID, profileID: profileID)
            else { throw Failure.protectedProfile }
        }
        try checkPermission()
        try Task.checkCancellation()
        switch destination.provider {
        case .googleDrive:
            try await copyToGoogle(file, name: name, type: type, metadata: metadata,
                                   fingerprint: fingerprint, destination: destination, token: destinationToken,
                                   checkPermission: checkPermission)
        case .oneDrive:
            try await copyToOneDrive(file, name: name, metadata: metadata,
                                     fingerprint: fingerprint, token: destinationToken, checkPermission: checkPermission)
        }
        await CloudGalleryCatalog.shared.invalidate(destination)
        NotificationCenter.default.post(name: CloudGalleryCatalog.deliveryChanged, object: nil)
    }

    /// Replace only the display prefix; preserve the capture identity and suffix that
    /// the gallery uses to match original/processed versions, dates, and profiles.
    static func targetName(_ name: String, provider: CloudDeliveryPlan.Provider,
                           knownCaptureDate: Date?) -> String {
        CloudArchiveFilename.renamed(name, provider: provider, timeZone: .current,
                                     knownCaptureDate: knownCaptureDate) ?? name
    }

    private static func matches(_ otherName: String, _ name: String, _ metadata: CloudArchiveFilename) -> Bool {
        if otherName.caseInsensitiveCompare(name) == .orderedSame { return true }
        guard let other = CloudArchiveFilename(otherName) else { return false }
        return other.captureID == metadata.captureID && other.isOriginal == metadata.isOriginal
    }

    private func copyToGoogle(_ file: URL, name: String, type: String, metadata: CloudArchiveFilename,
                              fingerprint: CloudFileFingerprint, destination: CloudDeliveryPlan.Destination,
                              token: String, checkPermission: () throws -> Void) async throws {
        let folder = try await google.folder(accessToken: token)
        var next: String?
        var visited = Set<String>()
        var found: GoogleDriveArchive.Item?
        repeat {
            try Task.checkCancellation()
            let page = try await google.list(pageToken: next, accessToken: token)
            for item in page.files where item.parents?.contains(folder) == true &&
                Self.matches(item.name, name, metadata) {
                guard found?.id == nil || found?.id == item.id else { throw Failure.duplicateConflict }
                found = item
            }
            next = page.nextPageToken
            if let next, !visited.insert(next).inserted { throw GoogleDriveArchive.ArchiveError.invalidResponse }
        } while next != nil

        if let found {
            try await google.verify(id: found.id, folderID: folder, name: found.name, mimeType: type,
                                    fingerprint: fingerprint, accessToken: token)
            return
        }

        // Persist the generated Drive ID before an upload whose reply may be lost.
        // Retrying the same bytes uses the same ID even if listing hasn't caught up.
        let reservationURL = try Self.reservationURL(destination: destination, metadata: metadata)
        let reservation: DriveReservation
        if FileManager.default.fileExists(atPath: reservationURL.path) {
            reservation = try JSONDecoder().decode(DriveReservation.self, from: Data(contentsOf: reservationURL))
            guard reservation.folderID == folder, reservation.fingerprint == fingerprint else {
                throw Failure.duplicateConflict
            }
        } else {
            let id = try await google.reserveFileID(accessToken: token)
            reservation = DriveReservation(id: id, folderID: folder, fingerprint: fingerprint)
            try JSONEncoder().encode(reservation).write(to: reservationURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        try Task.checkCancellation()
        try checkPermission()
        _ = try await google.upload(file: file, id: reservation.id, folderID: folder, name: name,
                                     mimeType: type, fingerprint: fingerprint, accessToken: token)
    }

    private func copyToOneDrive(_ file: URL, name: String, metadata: CloudArchiveFilename,
                                fingerprint: CloudFileFingerprint, token: String,
                                checkPermission: () throws -> Void) async throws {
        var next: String?
        var visited = Set<String>()
        var found: OneDriveArchive.Item?
        repeat {
            try Task.checkCancellation()
            let page = try await microsoft.list(accessToken: token, nextPage: next)
            for item in page.items where Self.matches(item.name, name, metadata) {
                guard found?.id == nil || found?.id == item.id else { throw Failure.duplicateConflict }
                found = item
            }
            next = page.nextPage
            if let next, !visited.insert(next).inserted { throw OneDriveArchive.Failure.invalidResponse }
        } while next != nil

        if let found {
            try await microsoft.verify(id: found.id, name: found.name, fingerprint: fingerprint, accessToken: token)
        } else {
            try Task.checkCancellation()
            // OneDrive's uploader uses conflictBehavior=fail and reconciles by path.
            try checkPermission()
            _ = try await microsoft.upload(file, name: name, fingerprint: fingerprint, accessToken: token)
        }
    }

    private static func reservationURL(destination: CloudDeliveryPlan.Destination,
                                       metadata: CloudArchiveFilename) throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { throw CocoaError(.fileWriteUnknown) }
        var directory = support.appendingPathComponent("PhotomarkMigrationReceipts-v1", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let variant = metadata.isOriginal ? "original" : "stamped"
        return directory.appendingPathComponent("\(destination.accountHash)-\(metadata.captureID.uuidString)-\(variant).json")
    }
}
