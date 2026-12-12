import Foundation
import UniformTypeIdentifiers

/// Explicit copies between the user's connected archive accounts. No source
/// mutation, no re-encoding, and no use of the capture's auto-delivery queue.
@MainActor
final class GalleryCloudMigration {
    static let shared = GalleryCloudMigration()

    enum Outcome { case copied, alreadyPresent }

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

    func copy(_ photo: GalleryCloudItem, to destination: CloudDeliveryPlan.Destination, profileID: UUID) async throws -> Outcome {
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
        let result: Outcome
        switch destination.provider {
        case .googleDrive:
            result = try await copyToGoogle(file, name: name, type: type, metadata: metadata,
                                   fingerprint: fingerprint, destination: destination, token: destinationToken,
                                   checkPermission: checkPermission)
        case .oneDrive:
            result = try await copyToOneDrive(file, name: name, metadata: metadata,
                                     fingerprint: fingerprint, token: destinationToken, checkPermission: checkPermission)
        }
        await CloudGalleryCatalog.shared.invalidate(destination)
        NotificationCenter.default.post(name: CloudGalleryCatalog.deliveryChanged, object: nil)
        return result
    }

    func storeOriginal(_ data: Data, name source: String, destination: CloudDeliveryPlan.Destination,
                       check: @escaping () throws -> Void) async throws {
        guard !copying else { throw Failure.busy }
        let name = Self.targetName(source, provider: destination.provider, knownCaptureDate: nil)
        guard let metadata = CloudArchiveFilename(name),
              let type = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType,
              ["image/jpeg","image/heic","image/heif","image/png"].contains(type) else { throw Failure.invalidSource }
        copying = true
        defer { copying = false }
        try check()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let fingerprint = try await Task.detached(priority: .utility) {
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            return try CloudFileFingerprint.read(file)
        }.value
        try Task.checkCancellation()
        let token = try await CloudArchiveAccounts.shared.accessToken(for: destination)
        try check()
        switch destination.provider {
        case .googleDrive:
            try await google.checkBatchFolder(accessToken: token)
            _ = try await copyToGoogle(file, name: name, type: type, metadata: metadata, fingerprint: fingerprint,
                destination: destination, token: token, strict: true, checkPermission: check)
            try await google.checkBatchFolder(accessToken: token)
        case .oneDrive:
            try await microsoft.checkBatchFolder(accessToken: token)
            _ = try await copyToOneDrive(file, name: name, metadata: metadata, fingerprint: fingerprint,
                token: token, strict: true, checkPermission: check)
            try await microsoft.checkBatchFolder(accessToken: token)
        }
        try check()
        await CloudGalleryCatalog.shared.invalidate(destination)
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

    enum CandidateContent: Equatable { case same, different, needsDownload }

    nonisolated static func classify(byteCount: Int64?, sha256: String?,
                                    expected: CloudFileFingerprint) -> CandidateContent {
        if let byteCount, byteCount != expected.byteCount { return .different }
        guard let sha256, sha256.utf8.count == 64,
              sha256.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return .needsDownload }
        if sha256.lowercased() != expected.sha256 { return .different }
        return byteCount == nil ? .needsDownload : .same
    }

    private nonisolated static func fingerprintAndRemove(_ url: URL) async throws -> CloudFileFingerprint {
        defer { try? FileManager.default.removeItem(at: url) }
        return try await Task.detached(priority: .utility) {
            try CloudFileFingerprint.read(url)
        }.value
    }

    private func copyToGoogle(_ file: URL, name: String, type: String, metadata: CloudArchiveFilename,
                              fingerprint: CloudFileFingerprint, destination: CloudDeliveryPlan.Destination,
                              token: String, strict: Bool = false, checkPermission: @escaping () throws -> Void) async throws -> Outcome {
        var seen = Set<String>()
        var conflict = false
        let alreadyPresent: (GoogleDriveArchive.Page) async throws -> Bool = { page in
            for item in page.files where seen.insert(item.id).inserted {
                try Task.checkCancellation()
                // Native Drive documents and shortcuts don't contain transferable photo bytes.
                if item.mimeType.hasPrefix("application/vnd.google-apps.") { continue }
                guard item.trashed == false else { throw GoogleDriveArchive.ArchiveError.invalidResponse }
                let identical: Bool
                switch Self.classify(byteCount: item.size.flatMap { Int64($0) }, sha256: item.sha256Checksum,
                                     expected: fingerprint) {
                case .same: identical = true
                case .different: identical = false
                case .needsDownload:
                    try checkPermission()
                    let candidate = try await self.google.downloadFile(id: item.id, accessToken: token)
                    identical = try await Self.fingerprintAndRemove(candidate) == fingerprint
                }
                if identical {
                    if strict {
                        guard Self.matches(item.name, name, metadata), let folder = item.parents?.first,
                              item.parents?.count == 1 else { throw Failure.duplicateConflict }
                        try await self.google.checkBatchFolder(accessToken: token, required: folder)
                        _ = try await self.google.galleryVersion(id: item.id, name: item.name, trashed: false, accessToken: token)
                        try await self.google.verify(id: item.id, folderID: folder, name: item.name, mimeType: type,
                                                     fingerprint: fingerprint, accessToken: token)
                    }
                    try checkPermission()
                    return true
                }
                if Self.matches(item.name, name, metadata) { conflict = true }
            }
            return false
        }

        // The existing marked catalog covers archive objects even after a rename or
        // move. Then include unmarked objects only inside known app archive folders.
        var next: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            let page = try await google.list(pageToken: next, accessToken: token)
            if try await alreadyPresent(page) { return .alreadyPresent }
            next = page.nextPageToken
            if let next, !visited.insert(next).inserted { throw GoogleDriveArchive.ArchiveError.invalidResponse }
        } while next != nil

        var folders: [String] = []
        visited.removeAll()
        repeat {
            try Task.checkCancellation()
            let page = try await google.migrationFolders(pageToken: next, accessToken: token)
            folders.append(contentsOf: page.files.map(\.id))
            next = page.nextPageToken
            if let next, !visited.insert(next).inserted { throw GoogleDriveArchive.ArchiveError.invalidResponse }
        } while next != nil

        for folderID in Set(folders) {
            visited.removeAll()
            repeat {
                try Task.checkCancellation()
                let page = try await google.migrationFiles(folderID: folderID, pageToken: next, accessToken: token)
                if try await alreadyPresent(page) { return .alreadyPresent }
                next = page.nextPageToken
                if let next, !visited.insert(next).inserted { throw GoogleDriveArchive.ArchiveError.invalidResponse }
            } while next != nil
        }

        guard !conflict else { throw Failure.duplicateConflict }
        try checkPermission()
        let folder = try await google.folder(accessToken: token)
        if strict { try await google.checkBatchFolder(accessToken: token, required: folder) }
        // A concurrently provisioned folder isn't covered by the inventory above.
        if !folders.isEmpty, !folders.contains(folder) { throw GoogleDriveArchive.ArchiveError.invalidResponse }
        if folders.isEmpty {
            visited.removeAll()
            repeat {
                try Task.checkCancellation()
                let page = try await google.migrationFiles(folderID: folder, pageToken: next, accessToken: token)
                if try await alreadyPresent(page) { return .alreadyPresent }
                next = page.nextPageToken
                if let next, !visited.insert(next).inserted { throw GoogleDriveArchive.ArchiveError.invalidResponse }
            } while next != nil
            guard !conflict else { throw Failure.duplicateConflict }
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
        if strict {
            _ = try await google.galleryVersion(id: reservation.id, name: name, trashed: false, accessToken: token)
        }
        return .copied
    }

    private func copyToOneDrive(_ file: URL, name: String, metadata: CloudArchiveFilename,
                                fingerprint: CloudFileFingerprint, token: String, strict: Bool = false,
                                checkPermission: () throws -> Void) async throws -> Outcome {
        var next: String?
        var visited = Set<String>()
        var seen = Set<String>()
        var conflict = false
        repeat {
            try Task.checkCancellation()
            let page = try await microsoft.list(accessToken: token, nextPage: next, forMigration: true)
            for item in page.items where seen.insert(item.id).inserted {
                try Task.checkCancellation()
                // Graph doesn't provide SHA-256. Download size-compatible app items by
                // ID to verify exact bytes, even when the display name was changed.
                if Self.classify(byteCount: item.byteCount, sha256: nil, expected: fingerprint) == .needsDownload {
                    try checkPermission()
                    let candidate = try await microsoft.download(id: item.id, accessToken: token)
                    let actual = try await Self.fingerprintAndRemove(candidate)
                    if actual == fingerprint {
                        if strict {
                            guard Self.matches(item.name, name, metadata),
                                  let version = item.revision,
                                  try await microsoft.galleryVersion(id: item.id, name: item.name, accessToken: token) == version
                            else { throw Failure.duplicateConflict }
                        }
                        try checkPermission()
                        return .alreadyPresent
                    }
                }
                if Self.matches(item.name, name, metadata) { conflict = true }
            }
            next = page.nextPage
            if let next, !visited.insert(next).inserted { throw OneDriveArchive.Failure.invalidResponse }
        } while next != nil

        guard !conflict else { throw Failure.duplicateConflict }
        try Task.checkCancellation()
        // OneDrive's uploader uses conflictBehavior=fail and reconciles by path.
        try checkPermission()
        _ = try await microsoft.upload(file, name: name, fingerprint: fingerprint, accessToken: token)
        return .copied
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
