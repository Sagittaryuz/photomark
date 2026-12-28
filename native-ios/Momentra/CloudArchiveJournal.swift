import Foundation

/// Separate from CloudPending, which belongs exclusively to Google Photos.
struct CloudArchiveJournal {
    private static let fileLock = NSLock()
    struct Capture: Codable, Identifiable {
        let id: UUID
        let createdAt: Date
        let originalExtension: String
        var plan: CloudDeliveryPlan
        var original: CloudFileFingerprint?
        var stamped: CloudFileFingerprint?
        var reservations: [Reservation] = []
        var cleanupStarted = false
        var finished = false
        var remoteOriginalName: String?
        var remoteStampedName: String?
        /// Frozen at enqueue time so retries and time-zone changes never change a destination path.
        var providerNames: [String: ProviderNames]?

        struct ProviderNames: Codable {
            let original: String
            let stamped: String
        }

        struct Reservation: Codable {
            let destination: CloudDeliveryPlan.Destination
            let folder: String
            let original: String?
            let stamped: String
        }

        func remoteName(stamped: Bool) -> String {
            if stamped { return remoteStampedName ?? id.uuidString + "-stamped.jpg" }
            return remoteOriginalName ?? id.uuidString + "-original." + originalExtension
        }

        func remoteName(stamped: Bool, destination: CloudDeliveryPlan.Destination) -> String {
            guard let names = providerNames?[destination.provider.rawValue] else { return remoteName(stamped: stamped) }
            return stamped ? names.stamped : names.original
        }
    }

    struct PendingSnapshot {
        let ids: [UUID]
        let pending: Set<UUID>
        let readable: [Capture]
    }

    let root: URL
    private var directory: URL { root.appendingPathComponent("CloudArchivePending", isDirectory: true) }

    static func documents() throws -> Self {
        Self(root: try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true))
    }

    func enqueue(id: UUID, date: Date, originalExtension: String, plan: CloudDeliveryPlan,
                 profile: CaptureProfileTag? = nil) throws {
        guard plan.isValidNewPlan, !plan.deliveries.isEmpty, Self.validExtension(originalExtension),
              (0...253_402_300_799).contains(date.timeIntervalSince1970) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        Self.fileLock.lock()
        defer { Self.fileLock.unlock() }
        if FileManager.default.fileExists(atPath: path(id).path) {
            let existing = try read(id)
            guard existing.originalExtension == originalExtension, existing.createdAt == date,
                  existing.plan.keepLocal == plan.keepLocal,
                  existing.plan.keepsOriginal == plan.keepsOriginal,
                  existing.plan.deliveries.map(\.destination) == plan.deliveries.map(\.destination) else {
                throw CocoaError(.fileWriteFileExists)
            }
            return
        }
        var capture = Capture(id: id, createdAt: date, originalExtension: originalExtension, plan: plan)
        capture.remoteOriginalName = CloudArchiveFilename.make(captureID: id, capturedAt: date, profile: profile,
                                                               originalExtension: originalExtension)
        capture.remoteStampedName = CloudArchiveFilename.make(captureID: id, capturedAt: date, profile: profile,
                                                              originalExtension: nil)
        var names: [String: Capture.ProviderNames] = [:]
        for destination in plan.deliveries.map(\.destination) {
            guard let original = CloudArchiveFilename.renamed(capture.remoteName(stamped: false), provider: destination.provider, timeZone: .current),
                  let stamped = CloudArchiveFilename.renamed(capture.remoteName(stamped: true), provider: destination.provider, timeZone: .current) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            names[destination.provider.rawValue] = .init(original: original, stamped: stamped)
        }
        capture.providerNames = names
        try write(capture)
    }

    func publishImportedFileIfAllowed(id: UUID, publish: () -> Void) {
        Self.fileLock.lock()
        defer { Self.fileLock.unlock() }
        if FileManager.default.fileExists(atPath: path(id).path) {
            guard let item = try? read(id), !item.cleanupStarted else { return }
        }
        publish()
    }

    func serializeCleanup<T>(_ action: () throws -> T) rethrows -> T {
        Self.fileLock.lock()
        defer { Self.fileLock.unlock() }
        return try action()
    }

    /// A foreground caller may defer cleanup rather than block the interface
    /// while another capture is using the journal's file transaction.
    func trySerializeCleanup(_ action: () throws -> Void) throws -> Bool {
        guard Self.fileLock.try() else { return false }
        defer { Self.fileLock.unlock() }
        try action()
        return true
    }

    func hasPendingDelivery(id: UUID) -> Bool {
        guard FileManager.default.fileExists(atPath: path(id).path) else { return false }
        return (try? read(id).finished) != true
    }

    func markReady(id: UUID) throws {
        Self.fileLock.lock()
        defer { Self.fileLock.unlock() }
        var item = try read(id)
        guard item.original == nil, item.stamped == nil else { return }
        item.original = try CloudFileFingerprint.read(file(item, stamped: false))
        item.stamped = try CloudFileFingerprint.read(file(item, stamped: true))
        try write(item)
    }

    func ids() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// Inspect each journal once per snapshot. An unreadable entry remains
    /// pending so it is never mistaken for a verified upload.
    func pendingSnapshot() throws -> PendingSnapshot {
        let ids = try ids()
        var pending = Set<UUID>()
        var readable: [Capture] = []
        for id in ids {
            do {
                let item = try read(id)
                if !item.finished { pending.insert(id); readable.append(item) }
            } catch { pending.insert(id) }
        }
        return PendingSnapshot(ids: ids, pending: pending, readable: readable)
    }

    /// Only verified destination receipts establish that a remote file is a
    /// copy of this capture. A name or capture UUID alone cannot do that.
    func verifiedCopyIndex() throws -> [String: UUID] {
        var copies: [String: UUID] = [:]
        var ambiguous = Set<String>()
        for id in try ids() {
            guard let item = try? read(id), item.original != nil, item.stamped != nil else { continue }
            for delivery in item.plan.deliveries where delivery.phase == .verified {
                for file in [delivery.originalID, delivery.stampedID].compactMap({ $0 }) where !file.isEmpty {
                    let key = "\(delivery.destination.provider.rawValue)/\(delivery.destination.accountHash)/\(file)"
                    guard !ambiguous.contains(key) else { continue }
                    if let previous = copies[key], previous != id {
                        copies.removeValue(forKey: key)
                        ambiguous.insert(key)
                    } else { copies[key] = id }
                }
            }
        }
        return copies
    }

    func read(_ id: UUID) throws -> Capture {
        let item = try JSONDecoder().decode(Capture.self, from: Data(contentsOf: path(id)))
        let destinations = item.plan.deliveries.map(\.destination)
        guard id == item.id, Self.validExtension(item.originalExtension), !destinations.isEmpty,
              item.plan.organizationDedup == nil || (item.plan.keepLocal && item.plan.organizationDedup?.isValid == true),
              let originalName = CloudArchiveFilename(item.remoteName(stamped: false)),
              originalName.captureID == id, originalName.isOriginal,
              item.remoteName(stamped: false).hasSuffix("." + item.originalExtension),
              let stampedName = CloudArchiveFilename(item.remoteName(stamped: true)),
              stampedName.captureID == id, !stampedName.isOriginal,
              originalName.capturedAt == stampedName.capturedAt,
              Set(destinations).count == destinations.count,
              destinations.allSatisfy({
                  CloudDeliveryPlan.Destination(provider: $0.provider, accountHash: $0.accountHash) != nil
              }), (item.providerNames == nil || destinations.allSatisfy({ destination in
                  guard let names = item.providerNames?[destination.provider.rawValue],
                        let original = CloudArchiveFilename(names.original), let stamped = CloudArchiveFilename(names.stamped) else { return false }
                  return original.captureID == id && original.isOriginal && stamped.captureID == id && !stamped.isOriginal &&
                      original.capturedAt == stamped.capturedAt && names.original.hasSuffix("." + item.originalExtension)
              })), (item.original == nil) == (item.stamped == nil),
              !item.cleanupStarted || (!item.plan.keepLocal && item.plan.destinationsVerified),
              !item.finished || item.plan.destinationsVerified else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return item
    }

    func write(_ item: Capture) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try JSONEncoder().encode(item).write(to: path(item.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func file(_ item: Capture, stamped: Bool) -> URL {
        root.appendingPathComponent(stamped ? "Processed" : "Originals", isDirectory: true)
            .appendingPathComponent(item.id.uuidString + "." + (stamped ? "jpg" : item.originalExtension))
    }

    private func path(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    private static func validExtension(_ value: String) -> Bool {
        (1...12).contains(value.utf8.count) &&
            value.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
    }
}
