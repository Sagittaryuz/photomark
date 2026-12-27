import Foundation

enum DeferredPhotoLibraryFailure: Error {
    /// The library explicitly reported that no asset was created.
    case confirmedNoAsset
    /// The operation was interrupted and may have committed.
    case uncertain
}

struct DeferredPhotoRepresentation: Sendable {
    let bytes: Data
    let width: Int
    let height: Int
    let isDegraded: Bool
    let sha256: String
}

protocol DeferredPhotoLibrary: Sendable {
    /// Reserve the exact asset identifier before the library transaction commits.
    func createAsset(proxy: Data, capturedAt: Date, reserve: @escaping @Sendable (String) throws -> Void) async throws -> String
    func containsAsset(_ identifier: String) async throws -> Bool
    func finalPhoto(_ identifier: String) async throws -> DeferredPhotoRepresentation?
}

protocol DeferredPhotoSink: Sendable {
    /// The proxy is a temporary, correctly stamped view of this capture.
    func preparePreview(captureID: UUID, recipe: Data, proxyURL: URL) async throws
    /// Delivery must be idempotent for the same capture identity and recipe.
    func deliver(captureID: UUID, recipe: Data, finalURL: URL, assetID: String) async throws
    func finalize(captureID: UUID, recipe: Data, journal: DeferredPhotoJournal) async throws
}

extension DeferredPhotoSink {
    func finalize(captureID: UUID, recipe: Data, journal: DeferredPhotoJournal) async throws {
        try journal.markDelivered(captureID)
    }
}

actor DeferredPhotoCoordinator {
    enum Outcome: Equatable { case pending, delivered, running }

    private let journal: DeferredPhotoJournal
    private let library: any DeferredPhotoLibrary
    private let sink: any DeferredPhotoSink
    private var running = Set<UUID>()

    init(journal: DeferredPhotoJournal, library: any DeferredPhotoLibrary, sink: any DeferredPhotoSink) {
        self.journal = journal
        self.library = library
        self.sink = sink
    }

    /// Register the proxy promptly, independent of the slower final render.
    func registerOnly(_ id: UUID) async throws -> Outcome {
        guard running.insert(id).inserted else { return .running }
        defer { running.remove(id) }
        let entry = try await registerAssetIfNeeded(id)
        return entry.phase == .delivered ? .delivered : .pending
    }

    private func registerAssetIfNeeded(_ id: UUID) async throws -> DeferredPhotoJournal.Entry {
        var entry = try journal.read(id)

        if entry.phase == .proxyReady {
            guard try journal.beginAssetRegistration(id) else { return try journal.read(id) }
            let proxy = try Data(contentsOf: journal.proxyURL(id), options: .mappedIfSafe)
            do {
                let identifier = try await library.createAsset(proxy: proxy, capturedAt: entry.capturedAt) { [journal] identifier in
                    try journal.reserveAsset(id, identifier: identifier)
                }
                try journal.confirmAsset(id, identifier: identifier)
            } catch DeferredPhotoLibraryFailure.confirmedNoAsset {
                let reserved = try journal.read(id).assetIdentifier
                try journal.recordRegistrationFailure(id, identifier: reserved)
                throw DeferredPhotoLibraryFailure.confirmedNoAsset
            }
            entry = try journal.read(id)
        }

        if entry.phase == .registeringAsset {
            guard let identifier = entry.assetIdentifier,
                  try await library.containsAsset(identifier) else { return entry }
            try journal.confirmAsset(id, identifier: identifier)
            entry = try journal.read(id)
        }
        return entry
    }

    func resume(_ id: UUID) async throws -> Outcome {
        guard running.insert(id).inserted else { return .running }
        defer { running.remove(id) }
        let existing = try journal.read(id)
        if existing.phase == .delivered {
            try await sink.finalize(captureID: id, recipe: existing.recipe, journal: journal)
            return .delivered
        }
        var entry: DeferredPhotoJournal.Entry
        do { entry = try await registerAssetIfNeeded(id) }
        catch {
            if let saved = try? journal.read(id), saved.phase != .awaitingProxy,
               saved.phase != .ready, saved.phase != .delivered {
                try? await sink.preparePreview(captureID: id, recipe: saved.recipe, proxyURL: journal.proxyURL(id))
            }
            throw error
        }

        if entry.phase == .proxyReady || entry.phase == .registeringAsset || entry.phase == .awaitingFinal {
            // The local view remains available even if Photos takes longer.
            // A preview failure must not prevent recovery of the final photo.
            try? await sink.preparePreview(captureID: id, recipe: entry.recipe, proxyURL: journal.proxyURL(id))
        }

        if entry.phase == .awaitingFinal {
            guard let identifier = entry.assetIdentifier,
                  let expectedWidth = entry.expectedWidth, let expectedHeight = entry.expectedHeight,
                  let photo = try await library.finalPhoto(identifier), !photo.isDegraded,
                  min(photo.width, photo.height) == min(expectedWidth, expectedHeight),
                  max(photo.width, photo.height) == max(expectedWidth, expectedHeight) else { return .pending }
            try journal.recordFinal(id, identifier: identifier, bytes: photo.bytes,
                                    width: photo.width, height: photo.height, isDegraded: photo.isDegraded,
                                    sha256: photo.sha256)
            entry = try journal.read(id)
        }

        if entry.phase == .ready {
            guard let identifier = entry.assetIdentifier else { return .pending }
            try await sink.deliver(captureID: id, recipe: entry.recipe,
                                   finalURL: journal.finalURL(id), assetID: identifier)
            try await sink.finalize(captureID: id, recipe: entry.recipe, journal: journal)
            return .delivered
        }
        return entry.phase == .delivered ? .delivered : .pending
    }
}
