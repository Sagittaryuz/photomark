import Foundation
import Photos
import UIKit

/// Responds to Photos processing and app resumes without polling the entire
/// photo library. Only capture IDs in the protected journal are considered.
final class DeferredPhotoRecovery: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = DeferredPhotoRecovery()
    private let worker = DeferredPhotoRecoveryWorker()

    override private init() {
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) { resumePending() }
    func captured(_ id: UUID) {
        Task { @MainActor in
            let lease = DeferredPhotoRegistrationLease()
            lease.begin()
            defer { lease.end() }
            await worker.registerImmediately(id)
        }
    }
    func resumePending() { Task { await worker.resumePending() } }
    func backgroundPass() async -> Bool { await worker.backgroundPass() }

    /// A visible preview must not be exported as if it were the final image.
    static func waitForFinal(captureID: UUID, root: URL) async throws {
        let journal = DeferredPhotoJournal(root: root)
        guard journal.isFinalPending(captureID) else { return }
        shared.captured(captureID)
        for _ in 0..<480 {
            try Task.checkCancellation()
            if !journal.isFinalPending(captureID) { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw CocoaError(.fileReadUnknown)
    }
}

/// The system may suspend the app immediately after capture. Request only the
/// short, system-controlled time needed to register the proxy with Photos.
@MainActor private final class DeferredPhotoRegistrationLease {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        guard identifier == .invalid else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Preparar foto") { [weak self] in
            Task { @MainActor in self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

private actor DeferredPhotoRecoveryWorker {
    private var coordinator: DeferredPhotoCoordinator?
    private var queued: [UUID] = []
    private var running = Set<UUID>()
    private var retryScheduled = Set<UUID>()

    private func resources() throws -> (DeferredPhotoJournal, DeferredPhotoCoordinator) {
        let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let journal = DeferredPhotoJournal(root: root)
        if let coordinator { return (journal, coordinator) }
        let created = DeferredPhotoCoordinator(journal: journal, library: PhotoKitDeferredLibrary(),
                                                sink: DeferredPhotoMaterializer(root: root))
        coordinator = created
        return (journal, created)
    }

    /// The registration step takes priority over retrieving large final files.
    func registerImmediately(_ id: UUID) async {
        do { let (_, coordinator) = try resources(); _ = try await coordinator.registerOnly(id) }
        catch { /* The protected proxy and frozen context stay pending. */ }
        enqueue(id)
    }

    func resumePending() {
        guard let (journal, _) = try? resources(), let ids = try? journal.ids() else { return }
        for id in ids {
            guard let entry = try? journal.read(id), entry.phase != .awaitingProxy,
                  entry.phase != .delivered, entry.libraryEdit != .rejected else { continue }
            if entry.phase == .proxyReady { Task { await self.registerImmediately(id) } }
            else { enqueue(id) }
        }
    }

    func backgroundPass() async -> Bool {
        guard let (journal, coordinator) = try? resources(), let ids = try? journal.ids() else { return false }
        var complete = true
        for id in ids {
            if Task.isCancelled { return false }
            guard let entry = try? journal.read(id) else { complete = false; continue }
            guard entry.phase != .awaitingProxy && entry.phase != .delivered else { continue }
            guard entry.libraryEdit != .rejected else { complete = false; continue }
            do { if try await coordinator.resume(id) != .delivered { complete = false } }
            catch { complete = false }
        }
        return complete
    }

    private func enqueue(_ id: UUID) {
        guard !running.contains(id), !queued.contains(id) else { return }
        queued.append(id)
        pump()
    }

    private func pump() {
        while running.count < 2, !queued.isEmpty {
            let id = queued.removeFirst()
            guard running.insert(id).inserted else { continue }
            Task {
                let delivered: Bool
                do { let (_, coordinator) = try resources(); delivered = try await coordinator.resume(id) == .delivered }
                catch { delivered = false }
                finished(id, delivered: delivered)
            }
        }
    }

    private func finished(_ id: UUID, delivered: Bool) {
        running.remove(id)
        let rejected = (try? resources().0.read(id).libraryEdit) == .rejected
        if !delivered, !rejected, retryScheduled.insert(id).inserted {
            Task {
                try? await Task.sleep(for: .seconds(30))
                self.retryScheduled.remove(id)
                self.enqueue(id)
            }
        }
        pump()
    }
}
