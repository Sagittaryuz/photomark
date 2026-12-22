import AVFoundation
import Foundation

/// Prevent a background retry from inspecting a file still being recorded.
enum BusinessVideoRecordingRegistry {
    private static let lock = NSLock()
    private static var active = Set<UUID>()
    static func begin(_ id: UUID) { lock.lock(); defer { lock.unlock() }; active.insert(id) }
    static func end(_ id: UUID) { lock.lock(); defer { lock.unlock() }; active.remove(id) }
    static func contains(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return active.contains(id) }
}

actor BusinessVideoProcessor {
    enum Failure: Error { case tooLarge }
    static let shared = BusinessVideoProcessor()
    private var running = Set<UUID>()
    private let enrichmentQueue = DispatchQueue(label: "br.com.momentra.business-video.enrichment", qos: .utility)

    /// Returns false while a live recording or another export still owns it.
    func prepare(id: UUID, root: URL, allowActiveRecording: Bool = false) async throws -> Bool {
        let journal = BusinessArchiveJournal(root: root)
        let item = try journal.read(id)
        guard item.isVideo else { throw CocoaError(.fileReadCorruptFile) }
        if item.ready { return true }
        guard (allowActiveRecording || !BusinessVideoRecordingRegistry.contains(id)), !running.contains(id) else { return false }
        running.insert(id); defer { running.remove(id) }
        let source = journal.originalURL(item), destination = journal.stampedURL(item)
        try await BusinessMovieValidation.validate(source: source)
        if item.videoNeedsStamp == true {
            if !FileManager.default.fileExists(atPath: destination.path) {
                let snapshot = try BusinessVideoRecipe.read(root: root, id: id).snapshot()
                guard snapshot.capturedAt == item.createdAt else { throw CocoaError(.fileReadCorruptFile) }
                let map = await withCheckedContinuation { continuation in
                    StampMap.load(snapshot: snapshot, queue: enrichmentQueue) { continuation.resume(returning: $0) }
                }
                let address = await withCheckedContinuation { continuation in
                    StampAddress.load(snapshot: snapshot, queue: enrichmentQueue) { continuation.resume(returning: $0) }
                }
                try await VideoStampRenderer.export(source: source, destination: destination, snapshot: snapshot, map: map, address: address)
            }
            try Self.checkSize(destination)
            try await BusinessMovieValidation.validate(source: source, output: destination)
        }
        if item.keepsOriginal { try Self.checkSize(source) }
        try Self.checkSize(destination)
        try Task.checkCancellation()
        try journal.markVideoReady(id: id)
        NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
        return true
    }

    private static func checkSize(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let bytes = values.fileSize, bytes > 0 else { throw CocoaError(.fileReadCorruptFile) }
        guard Int64(bytes) <= CloudFileFingerprint.videoLimit else { throw Failure.tooLarge }
    }
}
