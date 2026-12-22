import Foundation

/// Resumes a private team queue without changing personal storage accounts.
actor BusinessArchiveDelivery {
    static let shared = BusinessArchiveDelivery()
    enum Issue: Hashable, Sendable {
        case network, access, configuration, conflict, localFile, localSpace, videoTooLarge, other

        var message: String {
            switch self {
            case .network: return "A última tentativa empresarial perdeu a conexão de rede."
            case .access: return "O acesso à conta ou à organização não foi confirmado na última tentativa."
            case .configuration: return "A conexão empresarial não está configurada neste aplicativo."
            case .conflict: return "A última tentativa encontrou um conflito no destino empresarial."
            case .localFile: return "Um arquivo ou registro da fila empresarial não pôde ser verificado."
            case .localSpace: return "Não houve espaço no iPhone para preparar o envio empresarial."
            case .videoTooLarge: return "Um vídeo supera o limite de envio de 5 GB e permanece no aparelho."
            case .other: return "Não foi possível concluir um envio empresarial na última tentativa."
            }
        }
    }
    struct Summary: Sendable {
        var pending = 0
        var needsAttention = false
        var visiblePending = 0
        var visibleNeedsAttention = false
        var issues = Set<Issue>()
        var cleanupCandidates: [UUID] = []
    }

    nonisolated static func issue(for error: Error) -> Issue {
        if let video = error as? BusinessVideoProcessor.Failure, case .tooLarge = video { return .videoTooLarge }
        if let url = error as? URLError, [.notConnectedToInternet, .networkConnectionLost].contains(url.code) { return .network }
        if let identity = error as? BusinessIdentity.IdentityError {
            switch identity {
            case .signedOut, .unverifiedEmail: return .access
            case .notConfigured: return .configuration
            }
        }
        if let failure = error as? BusinessAPIClient.Failure {
            switch failure {
            case .unauthorized: return .access
            case .notConfigured: return .configuration
            case .storageAccountChangeRequiresMigration: return .conflict
            default: return .other
            }
        }
        let cocoa = error as NSError
        if cocoa.domain == NSCocoaErrorDomain {
            if cocoa.code == NSFileWriteOutOfSpaceError { return .localSpace }
            if cocoa.code == NSFileReadNoSuchFileError || cocoa.code == NSFileReadCorruptFileError { return .localFile }
        }
        return .other
    }

    nonisolated static func visibleToOwner(_ owner: String, currentUser: String?, verified: Bool) -> Bool {
        verified && !owner.isEmpty && owner == currentUser
    }
    private var running = false
    // 1,280 KiB is divisible by both OneDrive's 320 KiB and Google Drive's
    // 256 KiB upload alignment, including after an interrupted upload.
    static let chunkSize = 1280 * 1024
    private let requireUser: (String) async throws -> Void

    init() {
        self.requireUser = { userID in
            try await BusinessIdentity.shared.requireCurrentUser(userID)
        }
    }

    init(requireUser: @escaping (String) async throws -> Void) {
        self.requireUser = requireUser
    }

    func drain() async -> Summary? {
        guard !running else { return nil }
        running = true
        defer { running = false }
        var summary = Summary()
        let visibleUser = await MainActor.run {
            BusinessIdentity.shared.emailVerified ? BusinessIdentity.shared.userID : nil
        }
        do {
            let journal = try BusinessArchiveJournal.documents()
            var captures: [BusinessArchiveJournal.Capture] = []
            for id in try journal.ids() {
                do {
                    let capture = try journal.read(id)
                    if capture.keepDeviceCopy == false, capture.deviceCleanupCompleted != true,
                       Self.visibleToOwner(capture.userID, currentUser: visibleUser, verified: visibleUser != nil) {
                        summary.cleanupCandidates.append(capture.id)
                    }
                    if !capture.finished { captures.append(capture) }
                } catch {
                    summary.pending += 1; summary.needsAttention = true
                }
            }
            captures.sort { $0.createdAt < $1.createdAt }
            let capturesToDisplay = captures.filter {
                Self.visibleToOwner($0.userID, currentUser: visibleUser, verified: visibleUser != nil)
            }
            let idsToDisplay = Set(capturesToDisplay.map(\.id))
            summary.visiblePending = capturesToDisplay.count
            await MainActor.run {
                let sameUser = visibleUser != nil && BusinessIdentity.shared.emailVerified && BusinessIdentity.shared.userID == visibleUser
                CloudUploadProgress.shared.prepareBusinessPending(sameUser ? idsToDisplay : [])
                CloudUploadProgress.shared.prepareBusinessDestinations(sameUser ? capturesToDisplay : [])
            }
            for (index, queuedItem) in captures.enumerated() {
                var item = queuedItem
                if Task.isCancelled {
                    summary.pending += captures.count - index
                    break
                }
                if item.isVideo && !item.ready && item.userID == visibleUser {
                    do {
                        try await requireUser(item.userID)
                        if try await BusinessVideoProcessor.shared.prepare(id: item.id, root: journal.root) {
                            item = try journal.read(item.id)
                        }
                    } catch {
                        summary.pending += 1
                        summary.visibleNeedsAttention = true; summary.needsAttention = true
                        summary.issues.insert(Self.issue(for: error))
                        continue
                    }
                }
                guard item.ready else {
                    summary.pending += 1; continue
                }
                guard let api = BusinessAPIClient.configured() else {
                    summary.pending += 1; summary.needsAttention = true
                    if item.userID == visibleUser {
                        summary.visibleNeedsAttention = true; summary.issues.insert(.configuration)
                    }
                    continue
                }
                do {
                    try Task.checkCancellation()
                    let token = try await BusinessIdentity.shared.verifiedToken(expectedUserID: item.userID)
                    await MainActor.run { CloudUploadProgress.shared.start(item.id, queue: .business) }
                    try await deliver(item, journal: journal, api: api, token: token)
                    await MainActor.run {
                        CloudUploadProgress.shared.setBusinessDestination(item, fraction: 1, verified: true)
                        CloudUploadProgress.shared.finish(item.id, queue: .business)
                    }
                    if item.userID == visibleUser { summary.visiblePending -= 1 }
                } catch {
                    await MainActor.run { CloudUploadProgress.shared.stop(item.id, queue: .business) }
                    if Task.isCancelled {
                        summary.pending += captures.count - index
                        break
                    }
                    summary.pending += 1
                    if item.userID == visibleUser {
                        summary.issues.insert(Self.issue(for: error))
                        if (error as? URLError)?.code != .notConnectedToInternet { summary.visibleNeedsAttention = true }
                    }
                    if (error as? URLError)?.code != .notConnectedToInternet { summary.needsAttention = true }
                }
            }
        } catch { summary.needsAttention = true }
        await MainActor.run { NotificationCenter.default.post(name: .cloudSyncStatusChanged, object: nil) }
        return summary
    }

    private func deliver(_ item: BusinessArchiveJournal.Capture, journal: BusinessArchiveJournal,
                         api: BusinessAPIClient, token: String) async throws {
        guard let stamped = item.stamped else { throw CocoaError(.fileReadCorruptFile) }
        let originalSize = item.keepsOriginal ? (item.original?.byteCount ?? 0) : 0
        let total = max(1, originalSize + stamped.byteCount)
        if item.keepsOriginal, !item.originalVerified {
            guard let original = item.original else { throw CocoaError(.fileReadCorruptFile) }
            try await send(item, variant: "original", filename: item.originalName, file: journal.originalURL(item),
                           fingerprint: original, base: 0, total: total, api: api, token: token)
            try journal.markVerified(item.id, variant: "original")
        }
        if !item.stampedVerified {
            try await send(item, variant: "stamped", filename: item.stampedName, file: journal.stampedURL(item),
                           fingerprint: stamped, base: originalSize, total: total, api: api, token: token)
            try journal.markVerified(item.id, variant: "stamped")
        }
    }

    func send(_ item: BusinessArchiveJournal.Capture, variant: String, filename: String, file: URL,
                      fingerprint: CloudFileFingerprint, base: Int64, total: Int64,
                      api: BusinessAPIClient, token: String) async throws {
        let limit = item.isVideo ? CloudFileFingerprint.videoLimit : 200 * 1024 * 1024
        guard try CloudFileFingerprint.read(file, maximumBytes: limit) == fingerprint else { throw CocoaError(.fileReadCorruptFile) }
        let org = item.organizationID.uuidString.lowercased()
        try await requireUser(item.userID)
        let reservation = try await api.reserveCapture(organizationID: org, captureID: item.id, filename: filename,
                                                       fingerprint: fingerprint, token: token, provider: item.effectiveProvider,
                                                       storageIdentity: item.storageIdentity)
        guard reservation.captureId.lowercased() == item.id.uuidString.lowercased(), reservation.variant == variant else { throw BusinessAPIClient.Failure.invalidResponse }
        if reservation.state == "verified" { return }
        var status: BusinessAPIClient.UploadStart
        switch reservation.state {
        case "reserved", "uploading":
            try await requireUser(item.userID)
            status = try await api.startCaptureUpload(organizationID: org, captureID: item.id, variant: variant, token: token, provider: item.effectiveProvider)
        case "verifying": status = .init(state: "verifying", nextOffset: fingerprint.byteCount)
        default: throw BusinessAPIClient.Failure.unavailable
        }
        if status.state == "uncertain" {
            try await requireUser(item.userID)
            status = try await api.reconcileCapture(organizationID: org, captureID: item.id, variant: variant, token: token, provider: item.effectiveProvider)
            if status.state == "reserved" {
                try await requireUser(item.userID)
                status = try await api.startCaptureUpload(organizationID: org, captureID: item.id, variant: variant, token: token, provider: item.effectiveProvider)
            }
        }
        let fileHandle = try FileHandle(forReadingFrom: file)
        defer { try? fileHandle.close() }
        while status.state == "uploading" {
            try Task.checkCancellation()
            let offset = status.nextOffset
            guard offset >= 0, offset < fingerprint.byteCount else { throw BusinessAPIClient.Failure.invalidResponse }
            try fileHandle.seek(toOffset: UInt64(offset))
            let amount = Int(min(Int64(Self.chunkSize), fingerprint.byteCount - offset))
            var data = Data()
            while data.count < amount {
                let part = try fileHandle.read(upToCount: amount - data.count) ?? Data()
                guard !part.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                data.append(part)
            }
            try await requireUser(item.userID)
            status = try await api.sendCaptureChunk(organizationID: org, captureID: item.id, variant: variant,
                                                     offset: offset, bytes: data, token: token, provider: item.effectiveProvider)
            guard status.nextOffset > offset, status.nextOffset <= fingerprint.byteCount else { throw BusinessAPIClient.Failure.invalidResponse }
            let fraction = Double(base + status.nextOffset) / Double(total)
            await MainActor.run {
                CloudUploadProgress.shared.set(item.id, fraction: fraction, queue: .business)
                CloudUploadProgress.shared.setBusinessDestination(item, fraction: fraction)
            }
        }
        if status.state == "verifying" {
            try await requireUser(item.userID)
            status = try await api.verifyCapture(organizationID: org, captureID: item.id, variant: variant, token: token, provider: item.effectiveProvider)
        }
        guard status.state == "verified", try CloudFileFingerprint.read(file, maximumBytes: limit) == fingerprint else { throw BusinessAPIClient.Failure.unavailable }
    }
}
