import Foundation
import CryptoKit

/// Disposable full bytes, never an upload source. Callers must establish
/// authorization and revision before consulting this store on every open.
actor GalleryOriginalStore {
    static let shared = GalleryOriginalStore(directory: FileManager.default.urls(for: .cachesDirectory,
        in: .userDomainMask).first?.appendingPathComponent("PhotomarkFull-v1", isDirectory: true))

    private let directory: URL?
    private let byteLimit: Int
    private let countLimit: Int

    init(directory: URL?, byteLimit: Int = 256 * 1024 * 1024, countLimit: Int = 64) {
        self.directory = directory
        self.byteLimit = byteLimit
        self.countLimit = countLimit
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

    func save(_ data: Data, fields: [String]) {
        guard let directory, let url = file(fields), !Task.isCancelled, !data.isEmpty,
              data.count + 64 <= byteLimit, countLimit > 0 else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if os(iOS)
            let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            guard let available, available > data.count + 512 * 1024 * 1024 else { return }
            #endif
            var contents = Data(hash(data).utf8)
            contents.append(data)
            try Task.checkCancellation()
            #if os(iOS)
            try contents.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try contents.write(to: url, options: .atomic)
            #endif
            _ = trim(clear: false)
        } catch { /* A cache failure must never break viewing. */ }
    }

    func trim(clear: Bool) -> Int {
        let fm = FileManager.default
        guard let directory, let files = try? fm.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        else { return 0 }
        var entries: [(url: URL, date: Date, size: Int)] = []
        for url in files where url.pathExtension == "full" {
            guard let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey,
                    .isRegularFileKey, .isSymbolicLinkKey]), attrs.isRegularFile == true, attrs.isSymbolicLink != true else { continue }
            entries.append((url, attrs.contentModificationDate ?? .distantPast, attrs.fileSize ?? 0))
        }
        var bytes = entries.reduce(0) { $0 + $1.size }
        var count = entries.count
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            if !clear && bytes <= byteLimit && count <= countLimit { break }
            do { try fm.removeItem(at: entry.url); count -= 1; bytes -= entry.size } catch { continue }
        }
        return bytes
    }
}
