import BackgroundTasks
import Combine
import Foundation
import UIKit

enum CloudBackgroundPolicy {
    enum SchedulingStatus: String, Equatable {
        case unknown, scheduled, unavailable, notPermitted, capacity, failed
    }

    static func schedulingStatus(error: NSError?) -> SchedulingStatus {
        guard let error else { return .scheduled }
        guard error.domain == BGTaskScheduler.Error.errorDomain else { return .failed }
        switch error.code {
        case BGTaskScheduler.Error.Code.unavailable.rawValue: return .unavailable
        case BGTaskScheduler.Error.Code.notPermitted.rawValue: return .notPermitted
        case BGTaskScheduler.Error.Code.tooManyPendingTaskRequests.rawValue: return .capacity
        default: return .failed
        }
    }
    static func shouldSchedule(_ phases: [CloudCapturePhase]) -> Bool {
        phases.contains { $0 == .awaitingPhoto || $0 == .ready || $0 == .verified || $0 == .cleaning }
    }

    // An unreadable journal must never be mistaken for an empty queue.
    static func mayCancel(personalPending: Bool?, businessPending: Bool?, deferredPending: Bool? = false) -> Bool {
        personalPending == false && businessPending == false && deferredPending == false
    }
}

@MainActor
final class CloudBackgroundStatus: ObservableObject {
    static let shared = CloudBackgroundStatus()
    private let defaults: UserDefaults
    private static let key = "native.cloud.backgroundSchedulingStatus.v1"
    @Published private(set) var scheduling: CloudBackgroundPolicy.SchedulingStatus

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        scheduling = defaults.string(forKey: Self.key).flatMap(CloudBackgroundPolicy.SchedulingStatus.init(rawValue:)) ?? .unknown
    }

    func update(_ value: CloudBackgroundPolicy.SchedulingStatus) {
        scheduling = value
        // Only a small public status code is persisted, never an error object,
        // account, token, photo identifier or destination.
        defaults.set(value.rawValue, forKey: Self.key)
    }
}

/// iOS decides when this task runs and can interrupt it. The durable journal
/// and local originals remain the source of truth when a pass is interrupted.
enum CloudBackgroundScheduler {
    static let identifier = LockedCaptureMetadata.cloudTaskIdentifier

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let processing = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleIfNeeded()
            let completion = CloudTaskCompletion(processing)
            let work = Task { @MainActor in
                if #available(iOS 18.0, *) { await LockedCaptureImporter.importExisting() }
                guard !Task.isCancelled else { completion.finish(false); return }
                let deferredComplete = await DeferredPhotoRecovery.shared.backgroundPass()
                guard !Task.isCancelled else { completion.finish(false); return }
                await BusinessLegacyImportCoordinator.shared.stageIfReady()
                let business = await BusinessArchiveDelivery.shared.drain()
                // Verify the organization copy before resolving a personal
                // destination that may refer to the same storage account.
                let summary = await CloudArchiveDelivery.shared.drain()
                var cleanupSucceeded = true
                if !Task.isCancelled, let business, !business.cleanupCandidates.isEmpty {
                    cleanupSucceeded = (await BusinessCloudOnlyRelease.shared.drain(business.cleanupCandidates))?.pending == 0
                }
                completion.finish(!Task.isCancelled && deferredComplete && cleanupSucceeded && summary?.needsAttention == false && business?.needsAttention == false)
            }
            processing.expirationHandler = {
                work.cancel()
                completion.finish(false)
            }
        }
    }

    static func scheduleIfNeeded() {
        let personal = try? CloudArchiveJournal.documents()
        let business = try? BusinessArchiveJournal.documents()
        let personalPending = personal.map { journal in
            (try? journal.ids().contains(where: { (try? journal.read($0).finished) != true })) ?? true
        } ?? true
        let businessPending = business.map { journal in
            (try? journal.ids().contains(where: { id in
                guard let item = try? journal.read(id) else { return true }
                return !item.finished || (item.keepDeviceCopy == false && item.deviceCleanupCompleted != true)
            })) ?? true
        } ?? true
        let deferredPending = (try? DeferredPhotoJournal.documents()).map { journal in
            (try? journal.ids().contains(where: { id in
                guard let entry = try? journal.read(id) else { return true }
                return entry.phase != .delivered && entry.phase != .awaitingProxy
            })) ?? true
        } ?? true
        guard personalPending || businessPending || deferredPending else { return }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        let status: CloudBackgroundPolicy.SchedulingStatus
        do {
            try BGTaskScheduler.shared.submit(request)
            status = .scheduled
        } catch {
            status = CloudBackgroundPolicy.schedulingStatus(error: error as NSError)
        }
        Task { @MainActor in CloudBackgroundStatus.shared.update(status) }
    }

    static func cancelPending() {
        let personalPending: Bool? = (try? CloudArchiveJournal.documents()).flatMap { journal in
            try? journal.ids().contains(where: { (try? journal.read($0).finished) != true })
        }
        let businessPending: Bool? = (try? BusinessArchiveJournal.documents()).flatMap { journal in
            try? journal.ids().contains(where: { id in
                guard let item = try? journal.read(id) else { return true }
                return !item.finished || (item.keepDeviceCopy == false && item.deviceCleanupCompleted != true)
            })
        }
        let deferredPending: Bool? = (try? DeferredPhotoJournal.documents()).flatMap { journal in
            try? journal.ids().contains(where: { id in
                guard let entry = try? journal.read(id) else { return true }
                return entry.phase != .delivered && entry.phase != .awaitingProxy
            })
        }
        guard CloudBackgroundPolicy.mayCancel(personalPending: personalPending, businessPending: businessPending,
                                              deferredPending: deferredPending) else { return }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
}

private final class CloudTaskCompletion {
    private let lock = NSLock()
    private var completed = false
    private let task: BGTask

    init(_ task: BGTask) { self.task = task }

    func finish(_ success: Bool) {
        lock.lock()
        let shouldFinish = !completed
        completed = true
        lock.unlock()
        if shouldFinish { task.setTaskCompleted(success: success) }
    }
}

final class MomentraAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CloudBackgroundScheduler.register()
        return true
    }
}
