import Foundation
import CryptoKit

/// Disposable full bytes, never an upload source. Callers must establish
/// authorization and revision before consulting this store on every open.
actor GalleryOriginalStore {
    struct Usage: Sendable {
        let bytes: Int
        let count: Int
        let byteLimit: Int
        let countLimit: Int
    }
    static let shared = GalleryOriginalStore(directory: FileManager.default.urls(for: .cachesDirectory,
        in: .userDomainMask).first?.appendingPathComponent("PhotomarkFull-v1", isDirectory: true))

    static let ownerOriginals = ownerStore("Originals", byteLimit: 4_000_000_000)
    static let ownerThumbnails = ownerStore("Thumbnails", byteLimit: 256 * 1024 * 1024)
    static let ownerCoordinates = ownerStore("Coordinates", byteLimit: 4 * 1024 * 1024)

    private static func ownerStore(_ name: String, byteLimit: Int) -> GalleryOriginalStore {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PhotomarkPrivateArchive-v1", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        return GalleryOriginalStore(directory: folder, byteLimit: byteLimit, countLimit: 2_048, keepsExisting: true)
    }

    private let directory: URL?
    private let byteLimit: Int
    private let countLimit: Int
    private let keepsExisting: Bool

    init(directory: URL?, byteLimit: Int = 256 * 1024 * 1024, countLimit: Int = 64, keepsExisting: Bool = false) {
        self.directory = directory
        self.byteLimit = byteLimit
        self.countLimit = countLimit
        self.keepsExisting = keepsExisting
    }

    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ fields: [String]) -> URL? {
        guard !fields.isEmpty, fields.allSatisfy({ !$0.isEmpty }),
              let data = try? JSONEncoder().encode(fields) else { return nil }
        return directory?.appendingPathComponent(hash(data)).appendingPathExtension("full")
    }

    func read(_ fields: [String], expectedSHA: String? = nil, bytes: Int? = nil) -> Data? {
        guard let url = file(fields), !Task.isCancelled,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let count = info.fileSize, count > 64, count <= byteLimit, bytes == nil || bytes == count - 64,
              let contents = try? Data(contentsOf: url, options: .mappedIfSafe), contents.count == count else { return nil }
        let data = contents.subdata(in: 64..<count)
        let digest = hash(data)
        guard contents.prefix(64).elementsEqual(digest.utf8), expectedSHA == nil || digest == expectedSHA else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    @discardableResult
    func save(_ data: Data, fields: [String]) -> Bool {
        guard let directory, let url = file(fields), !Task.isCancelled, !data.isEmpty,
              data.count + 64 <= byteLimit, countLimit > 0 else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if keepsExisting {
                let existing = entries().filter { $0.url != url }
                guard existing.count < countLimit, existing.reduce(0, { $0 + $1.size }) + data.count + 64 <= byteLimit else { return false }
                #if os(iOS)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var cacheDirectory = directory
                try cacheDirectory.setResourceValues(values)
                #endif
            }
            #if os(iOS)
            let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            guard let available, available > data.count + 512 * 1024 * 1024 else { return false }
            #endif
            var contents = Data(hash(data).utf8)
            contents.append(data)
            try Task.checkCancellation()
            #if os(iOS)
            try contents.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try contents.write(to: url, options: .atomic)
            #endif
            if !keepsExisting { _ = trim(clear: false) }
            return FileManager.default.fileExists(atPath: url.path)
        } catch { return false /* A cache failure must never break viewing. */ }
    }

    private func entries() -> [(url: URL, date: Date, size: Int)] {
        let fm = FileManager.default
        guard let directory, let files = try? fm.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        else { return [] }
        var entries: [(url: URL, date: Date, size: Int)] = []
        for url in files where url.pathExtension == "full" {
            guard let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey,
                    .isRegularFileKey, .isSymbolicLinkKey]), attrs.isRegularFile == true, attrs.isSymbolicLink != true else { continue }
            entries.append((url, attrs.contentModificationDate ?? .distantPast, attrs.fileSize ?? 0))
        }
        return entries
    }

    func usage() -> Usage {
        let stored = entries()
        return Usage(bytes: stored.reduce(0) { $0 + $1.size }, count: stored.count,
                     byteLimit: byteLimit, countLimit: countLimit)
    }

    func trim(clear: Bool) -> Int {
        let fm = FileManager.default
        let entries = entries()
        var bytes = entries.reduce(0) { $0 + $1.size }
        guard clear || !keepsExisting else { return bytes }
        var count = entries.count
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            if !clear && bytes <= byteLimit && count <= countLimit { break }
            do { try fm.removeItem(at: entry.url); count -= 1; bytes -= entry.size } catch { continue }
        }
        return bytes
    }
}
