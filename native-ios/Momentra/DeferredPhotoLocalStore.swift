import Foundation

/// Publish verified capture artifacts exactly once, without replacing a file
/// that could have been changed by the owner or another capture.
struct DeferredPhotoLocalStore {
    struct Published { let original: URL; let processed: URL }
    private static let lock = NSLock()
    let root: URL

    func publish(id: UUID, final: Data, originalExtension: String, rendered: Data,
                 replacingPreview: Data? = nil) throws -> Published {
        guard !final.isEmpty, !rendered.isEmpty,
              final.count <= 200_000_000, rendered.count <= 200_000_000,
              originalExtension.range(of: #"^[a-z0-9]{1,12}$"#, options: .regularExpression) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let manager = FileManager.default
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        let processed = root.appendingPathComponent("Processed", isDirectory: true)
        let temporary = root.appendingPathComponent("DeferredPhotoPending", isDirectory: true)
        try makeDirectories([originals, processed, temporary])
        let original = originals.appendingPathComponent(id.uuidString + "." + originalExtension)
        let stamped = processed.appendingPathComponent(id.uuidString + ".jpg")
        let prefix = id.uuidString + "."
        let otherOriginal = try manager.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)
            .contains { $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent != original.lastPathComponent }
        guard !otherOriginal else { throw CocoaError(.fileWriteFileExists) }
        try checkExisting(original, matches: final)
        let alreadyFinal = try matchesExisting(stamped, bytes: rendered)
        let isPreview = try replacingPreview.map { try matchesExisting(stamped, bytes: $0) } ?? false
        if manager.fileExists(atPath: stamped.path), !alreadyFinal && !isPreview { throw CocoaError(.fileWriteFileExists) }
        try install(final, at: original, temporary: temporary)
        if isPreview && !alreadyFinal, let replacingPreview {
            try checkExisting(stamped, matches: replacingPreview)
#if os(iOS)
            try rendered.write(to: stamped, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
#else
            try rendered.write(to: stamped, options: .atomic)
#endif
            try checkExisting(stamped, matches: rendered)
        } else {
            try install(rendered, at: stamped, temporary: temporary)
        }
        return Published(original: original, processed: stamped)
    }

    func publishPreview(id: UUID, rendered: Data) throws -> URL {
        guard !rendered.isEmpty, rendered.count <= 200_000_000 else { throw CocoaError(.fileWriteInvalidFileName) }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let processed = root.appendingPathComponent("Processed", isDirectory: true)
        let temporary = root.appendingPathComponent("DeferredPhotoPending", isDirectory: true)
        try makeDirectories([processed, temporary])
        let file = processed.appendingPathComponent(id.uuidString + ".jpg")
        try install(rendered, at: file, temporary: temporary)
        return file
    }

    private func makeDirectories(_ paths: [URL]) throws {
        for directory in paths {
#if os(iOS)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
#else
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
#endif
        }
    }

    private func matchesExisting(_ url: URL, bytes: Data) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do { try checkExisting(url, matches: bytes); return true }
        catch { return false }
    }

    private func checkExisting(_ url: URL, matches bytes: Data) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // URL resource values may be cached across an atomic replacement.
        // Read fresh file attributes and reject symlinks on every retry.
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeRegular,
              (values[.size] as? NSNumber)?.intValue == bytes.count,
              try Data(contentsOf: url, options: .mappedIfSafe) == bytes else { throw CocoaError(.fileWriteFileExists) }
    }

    private func install(_ bytes: Data, at destination: URL, temporary: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path) { try checkExisting(destination, matches: bytes); return }
        let staging = temporary.appendingPathComponent("." + UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: staging) }
#if os(iOS)
        try bytes.write(to: staging, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
#else
        try bytes.write(to: staging, options: .atomic)
#endif
        do { try FileManager.default.moveItem(at: staging, to: destination) }
        catch {
            // Another writer may have published the exact same bytes. It must
            // never be overwritten merely because this retry arrived later.
            try checkExisting(destination, matches: bytes)
            guard FileManager.default.fileExists(atPath: destination.path) else { throw error }
        }
        try checkExisting(destination, matches: bytes)
    }
}
