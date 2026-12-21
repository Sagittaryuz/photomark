import Foundation

extension Notification.Name {
    static let momentraBusinessCloudOnlyChanged = Notification.Name("PhotomarkBusinessCloudOnlyChanged")
}

/// Verifies the author's actual cloud bytes before allowing the short local
/// cleanup transaction. An error or interruption always leaves the remainder.
actor BusinessCloudOnlyRelease {
    static let shared = BusinessCloudOnlyRelease()
    struct Summary: Sendable { var completed = 0; var pending = 0 }
    private var running = false

    func drain(_ candidates: [UUID]) async -> Summary? {
        guard !running else { return nil }
        running = true
        defer { running = false }
        var summary = Summary()
        guard let journal = try? BusinessArchiveJournal.documents() else {
            summary.pending = candidates.count
            return summary
        }
        for (position, id) in candidates.enumerated() {
            if Task.isCancelled { summary.pending += candidates.count - position; break }
            do {
                let item = try journal.read(id)
                guard item.keepDeviceCopy == false, item.deviceCleanupCompleted != true else { continue }
                try await release(item, root: journal.root)
                summary.completed += 1
            } catch {
                summary.pending += 1
            }
        }
        return summary
    }

    private func release(_ item: BusinessArchiveJournal.Capture, root: URL) async throws {
        guard item.keepDeviceCopy == false, item.expectsPersonalQueue != nil, item.expectsPhotoLibraryCopy != nil, item.keepsOriginal,
              item.finished, let original = item.original, let stamped = item.stamped,
              let storageIdentity = item.storageIdentity, let api = BusinessAPIClient.configured() else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let record = try BusinessCloudOnlyCleaner.validatedDependencies(item, root: root)
        let location: BusinessAPIClient.ArchiveLocation?
        if let latitude = record.latitude, let longitude = record.longitude {
            location = .init(latitude: latitude, longitude: longitude)
        } else {
            guard record.latitude == nil, record.longitude == nil else { throw CocoaError(.fileReadCorruptFile) }
            location = nil
        }
        let reference = BusinessCloudOnlyReference(id: item.id, organizationID: item.organizationID, userID: item.userID,
            provider: item.effectiveProvider, storageIdentity: storageIdentity, createdAt: item.createdAt,
            profile: record.profile, original: original, stamped: stamped, location: location)
        guard reference.valid else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        let signedIn = await MainActor.run { BusinessIdentity.shared.emailVerified && BusinessIdentity.shared.userID == item.userID }
        guard signedIn else { throw BusinessAPIClient.Failure.unauthorized }
        try await BusinessIdentity.shared.requireCurrentUser(item.userID)
        // Check local bytes before using network data. The final transaction
        // rechecks filesystem identity after the remote reads complete.
        let inspection = Task.detached(priority: .utility) {
            try BusinessCloudOnlyCleaner.inspect(item, root: root)
        }
        let proofs = try await withTaskCancellationHandler {
            try await inspection.value
        } onCancel: {
            inspection.cancel()
        }
        try Task.checkCancellation()
        let token = try await BusinessIdentity.shared.verifiedToken(expectedUserID: item.userID)
        try await BusinessIdentity.shared.requireCurrentUser(item.userID)
        // The endpoint itself restricts raw originals to their author and both
        // calls check the stored size and SHA-256 before returning bytes.
        _ = try await api.ownCaptureOriginal(organizationID: item.organizationID.uuidString.lowercased(),
                                              captureID: item.id, expected: original, token: token)
        try await BusinessIdentity.shared.requireCurrentUser(item.userID)
        _ = try await api.ownStampedCapture(reference, thumbnail: false, token: token)
        try await BusinessIdentity.shared.requireCurrentUser(item.userID)
        guard try await api.confirmsOwnCapture(reference, token: token) else { throw CocoaError(.fileReadCorruptFile) }
        try await BusinessIdentity.shared.requireCurrentUser(item.userID)
        try Task.checkCancellation()
        try await MainActor.run {
            try BusinessCloudOnlyCleaner.finish(item, reference: reference, proofs: proofs, root: root) {
                let identity = BusinessIdentity.shared
                try identity.requireCurrentUser(item.userID)
                guard identity.emailVerified, identity.userID == item.userID else { throw BusinessAPIClient.Failure.unauthorized }
            }
            NotificationCenter.default.post(name: .momentraBusinessCloudOnlyChanged, object: reference)
            NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
            NotificationCenter.default.post(name: .cloudSyncStatusChanged, object: nil)
        }
    }
}
