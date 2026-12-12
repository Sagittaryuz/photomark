import Foundation
import CryptoKit

struct GalleryStorageKey: Hashable {
    let owner: String
    let profile: String
    let source: String
    let version: String
    var filename: String {
        GalleryOfflineStore.digest(Data([owner, profile, source, version].map { "\($0.utf8.count):\($0)" }.joined().utf8))
    }
}

struct GalleryStorageProgress {
    var total: Int
    var completed = 0
    var ignored = 0
    var failures = 0
    var noSpace = false
    var cancelled = false
    var processed: Int { completed + ignored + failures }
    var complete: Bool { completed == total && total > 0 }
}

actor GalleryOfflineStore {
    enum Failure: Error { case noSpace, conflict, unauthorized, unsupported }
    static let shared = GalleryOfflineStore(root: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask).first?.appendingPathComponent("PhotomarkOffline-v1", isDirectory: true))
    private let root: URL?
    init(root: URL?) { self.root = root }

    nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ key: GalleryStorageKey) throws -> URL {
        guard let root, !key.owner.isEmpty, !key.profile.isEmpty, !key.version.isEmpty,
              !key.source.isEmpty else { throw Failure.unauthorized }
        return root.appendingPathComponent(key.filename).appendingPathExtension("pin")
    }

    func read(_ key: GalleryStorageKey) throws -> Data? {
        let url = try file(key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let count = values.fileSize,
              count > 64, count <= 200 * 1024 * 1024 + 64 else { throw Failure.conflict }
        let stored = try Data(contentsOf: url, options: .mappedIfSafe)
        guard stored.count == count else { throw Failure.conflict }
        let data = stored.subdata(in: 64..<count)
        guard stored.prefix(64).elementsEqual(Self.digest(data).utf8) else { throw Failure.conflict }
        return data
    }

    func pin(_ data: Data, key: GalleryStorageKey, capacity: Int64? = nil) throws {
        try Task.checkCancellation()
        let url = try file(key)
        if let prior = try read(key) {
            guard prior == data else { throw Failure.conflict }
            return
        }
        guard !data.isEmpty, data.count <= 200 * 1024 * 1024 else { throw Failure.unsupported }
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var free = capacity
        #if os(iOS)
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try directory.setResourceValues(policy)
        if free == nil { free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage }
        #endif
        if let free, free < Int64(data.count) + 16 * 1024 * 1024 { throw Failure.noSpace }
        var payload = Data(Self.digest(data).utf8)
        payload.append(data)
        try Task.checkCancellation()
        try payload.write(to: url, options: [.atomic, .completeFileProtection])
        guard try read(key) == data else { throw Failure.conflict }
    }

    // Only an explicit pin in this directory is removable. Compare the exact
    // bytes again after the provider and authorization checks have completed.
    func release(_ key: GalleryStorageKey, verified: String, bytes: Int, confirmed: Bool) throws {
        guard confirmed, let pin = try read(key) else { return }
        guard pin.count == bytes, Self.digest(pin) == verified else { throw Failure.conflict }
        try Task.checkCancellation()
        try FileManager.default.removeItem(at: file(key))
    }
}
