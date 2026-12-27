import Foundation

/// A capture keeps its original profile and delivery recipe across restarts.
/// This journal never inspects or mutates the user's Photos library.
struct DeferredPhotoJournal: @unchecked Sendable {
    enum Phase: String, Codable {
        case awaitingProxy, proxyReady, registeringAsset, awaitingFinal, ready, delivered
    }
    enum LibraryEditPhase: String, Codable { case uncertain, confirmed, rejected }

    struct Entry: Codable {
        let id: UUID
        let recipe: Data
        let capturedAt: Date
        var phase: Phase
        var expectedWidth: Int?
        var expectedHeight: Int?
        var assetIdentifier: String?
        var libraryEdit: LibraryEditPhase? = nil
        var finalSHA256: String? = nil
        var finalPublished: Bool? = nil
    }

    private static let lock = NSRecursiveLock()
    let root: URL

    static func documents() throws -> Self {
        Self(root: try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true))
    }

    private var directory: URL { root.appendingPathComponent("DeferredPhotoPending", isDirectory: true) }
    private func metadataURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }
    func proxyURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".proxy") }
    func finalURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".final") }
    func previewURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".preview") }
    func renderedURL(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".rendered") }

    /// Enumerate capture records, leaving unrecognized or damaged files intact.
    func ids() throws -> [UUID] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.uuidString < $1.uuidString }
    }

    /// A direct photo or failed shutter may discard only a prepared record
    /// which never received a proxy. A partially written proxy always wins.
    func discardUncaptured(_ id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let entry = try read(id)
        guard entry.phase == .awaitingProxy,
              !FileManager.default.fileExists(atPath: proxyURL(id).path),
              !FileManager.default.fileExists(atPath: finalURL(id).path),
              !FileManager.default.fileExists(atPath: previewURL(id).path),
              !FileManager.default.fileExists(atPath: renderedURL(id).path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        try FileManager.default.removeItem(at: metadataURL(id))
    }

    /// An unreadable record still protects the only copies from cleanup.
    func protectsFromCleanup(_ id: UUID) -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard FileManager.default.fileExists(atPath: metadataURL(id).path) else { return false }
        return (try? read(id).phase) != .delivered
    }

    /// Gallery previews may be shown while Photos finishes processing, but
    /// sharing must wait until the full-resolution rendered file is published.
    func isFinalPending(_ id: UUID) -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard FileManager.default.fileExists(atPath: metadataURL(id).path) else { return false }
        return (try? read(id).finalPublished) != true
    }

    func prepare(id: UUID, recipe: Data, capturedAt: Date) throws {
        guard !recipe.isEmpty, recipe.count <= 55_000_000,
              (0...253_402_300_799).contains(capturedAt.timeIntervalSince1970) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        Self.lock.lock(); defer { Self.lock.unlock() }
        if FileManager.default.fileExists(atPath: metadataURL(id).path) {
            let existing = try read(id)
            guard existing.recipe == recipe, existing.capturedAt == capturedAt else { throw CocoaError(.fileWriteFileExists) }
            return
        }
#if os(iOS)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
#else
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
#endif
        try write(Entry(id: id, recipe: recipe, capturedAt: capturedAt, phase: .awaitingProxy,
                        expectedWidth: nil, expectedHeight: nil, assetIdentifier: nil))
    }

    func storeProxy(id: UUID, bytes: Data, expectedWidth: Int, expectedHeight: Int) throws {
        guard !bytes.isEmpty, bytes.count <= 200_000_000,
              (1...100_000).contains(expectedWidth), (1...100_000).contains(expectedHeight) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        if entry.phase != .awaitingProxy {
            guard entry.expectedWidth == expectedWidth, entry.expectedHeight == expectedHeight,
                  try matches(bytes, at: proxyURL(id)) else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        try writeNewOrMatching(bytes, to: proxyURL(id))
        entry.expectedWidth = expectedWidth
        entry.expectedHeight = expectedHeight
        entry.phase = .proxyReady
        try write(entry)
    }

    /// Once registration starts, a restart cannot start it again until an
    /// explicit failure is known. An uncertain transaction may have succeeded.
    func beginAssetRegistration(_ id: UUID) throws -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase != .awaitingProxy else { throw CocoaError(.fileReadCorruptFile) }
        guard entry.phase == .proxyReady else { return false }
        entry.phase = .registeringAsset
        try write(entry)
        return true
    }

    func reserveAsset(_ id: UUID, identifier: String) throws {
        guard !identifier.isEmpty, identifier.utf8.count <= 1024 else { throw CocoaError(.fileWriteInvalidFileName) }
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .registeringAsset else { throw CocoaError(.fileReadCorruptFile) }
        if let existing = entry.assetIdentifier {
            guard existing == identifier else { throw CocoaError(.fileWriteFileExists) }
            return
        }
        entry.assetIdentifier = identifier
        try write(entry)
    }

    func confirmAsset(_ id: UUID, identifier: String) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.assetIdentifier == identifier else { throw CocoaError(.fileReadCorruptFile) }
        if entry.phase == .awaitingFinal || entry.phase == .ready || entry.phase == .delivered { return }
        guard entry.phase == .registeringAsset else { throw CocoaError(.fileReadCorruptFile) }
        entry.phase = .awaitingFinal
        try write(entry)
    }

    /// Only call after Photos reports a transaction failure. An interrupted or
    /// otherwise uncertain transaction must stay reserved to avoid duplicates.
    func recordRegistrationFailure(_ id: UUID, identifier: String?) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .registeringAsset, entry.assetIdentifier == identifier else {
            throw CocoaError(.fileReadCorruptFile)
        }
        entry.assetIdentifier = nil
        entry.phase = .proxyReady
        try write(entry)
    }

    /// Dimensions must come from the received file, never from the proxy's
    /// advertised final dimensions. Orientation may swap width and height.
    func recordFinal(_ id: UUID, identifier: String, bytes: Data,
                     width: Int, height: Int, isDegraded: Bool, sha256: String) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard (entry.phase == .awaitingFinal || entry.phase == .ready),
              entry.assetIdentifier == identifier, !isDegraded, !bytes.isEmpty,
              bytes.count <= 200_000_000,
              sha256.utf8.count == 64,
              sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              entry.finalSHA256 == nil || entry.finalSHA256 == sha256,
              let expectedWidth = entry.expectedWidth, let expectedHeight = entry.expectedHeight,
              min(width, height) == min(expectedWidth, expectedHeight),
              max(width, height) == max(expectedWidth, expectedHeight) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try writeNewOrMatching(bytes, to: finalURL(id))
        if entry.phase != .ready { entry.finalSHA256 = sha256; entry.phase = .ready; try write(entry) }
    }

    func markDelivered(_ id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        if entry.phase == .delivered { return }
        guard entry.phase == .ready, entry.finalPublished == true else { throw CocoaError(.fileReadCorruptFile) }
        entry.phase = .delivered
        try write(entry)
    }

    /// Call while holding the cloud cleanup lock. Only journal-owned copies
    /// are removed, and only after both published files match byte for byte.
    func pruneDeliveredDuplicates(_ id: UUID, original: URL, processed: URL) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let entry = try read(id)
        let originalDirectory = root.appendingPathComponent("Originals", isDirectory: true).resolvingSymlinksInPath().path
        let processedFile = root.appendingPathComponent("Processed", isDirectory: true)
            .appendingPathComponent(id.uuidString + ".jpg").standardizedFileURL.path
        guard entry.phase == .delivered, entry.finalPublished == true,
              original.deletingLastPathComponent().resolvingSymlinksInPath().path == originalDirectory,
              original.lastPathComponent.hasPrefix(id.uuidString + "."),
              processed.standardizedFileURL.path == processedFile else { throw CocoaError(.fileReadCorruptFile) }

        func bytes(_ url: URL) throws -> Data {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let length = (attributes[.size] as? NSNumber)?.intValue,
                  (1...200_000_000).contains(length) else { throw CocoaError(.fileReadCorruptFile) }
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }
        guard try bytes(finalURL(id)) == bytes(original),
              try bytes(renderedURL(id)) == bytes(processed) else { throw CocoaError(.fileReadCorruptFile) }
        let duplicates = [proxyURL(id), finalURL(id), previewURL(id), renderedURL(id)]
        for file in duplicates where FileManager.default.fileExists(atPath: file.path) {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadCorruptFile) }
        }
        // Remove the journal first. If interrupted, unreferenced temporary
        // copies may remain, but a published photo cannot be lost.
        try FileManager.default.removeItem(at: metadataURL(id))
        for file in duplicates where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// A finished render is reused after interruption so that retries do not
    /// silently change the map, address, stamp, or other captured content.
    func storeRendered(_ id: UUID, bytes: Data) throws {
        guard !bytes.isEmpty, bytes.count <= 200_000_000 else { throw CocoaError(.fileWriteInvalidFileName) }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let entry = try read(id)
        guard entry.phase == .ready || entry.phase == .delivered else { throw CocoaError(.fileReadCorruptFile) }
        try writeNewOrMatching(bytes, to: renderedURL(id))
    }

    func storePreview(_ id: UUID, bytes: Data) throws {
        guard !bytes.isEmpty, bytes.count <= 200_000_000 else { throw CocoaError(.fileWriteInvalidFileName) }
        Self.lock.lock(); defer { Self.lock.unlock() }
        let entry = try read(id)
        guard entry.phase != .awaitingProxy else { throw CocoaError(.fileReadCorruptFile) }
        try writeNewOrMatching(bytes, to: previewURL(id))
    }

    func markFinalPublished(_ id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .ready || entry.phase == .delivered,
              FileManager.default.fileExists(atPath: renderedURL(id).path) else { throw CocoaError(.fileReadCorruptFile) }
        if entry.finalPublished != true { entry.finalPublished = true; try write(entry) }
    }

    /// A Photos edit may have committed even if its callback is lost. Reserve
    /// it first, then confirm only a successful callback or our exact edit.
    func beginLibraryEdit(_ id: UUID) throws -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .ready else { throw CocoaError(.fileReadCorruptFile) }
        guard entry.libraryEdit == nil else { return false }
        entry.libraryEdit = .uncertain
        try write(entry)
        return true
    }

    func confirmLibraryEdit(_ id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .ready || entry.phase == .delivered else { throw CocoaError(.fileReadCorruptFile) }
        guard entry.libraryEdit == .uncertain || entry.libraryEdit == .confirmed else { throw CocoaError(.fileReadCorruptFile) }
        if entry.libraryEdit != .confirmed { entry.libraryEdit = .confirmed; try write(entry) }
    }

    func recordLibraryEditFailure(_ id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .ready, entry.libraryEdit == .uncertain else { throw CocoaError(.fileReadCorruptFile) }
        entry.libraryEdit = nil
        try write(entry)
    }

    /// A failed Photos transaction may represent a refusal. Keep that result
    /// across launches instead of repeatedly asking the user for permission.
    func recordLibraryEditRejection(_ id: UUID) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var entry = try read(id)
        guard entry.phase == .ready, entry.libraryEdit == .uncertain else { throw CocoaError(.fileReadCorruptFile) }
        entry.libraryEdit = .rejected
        try write(entry)
    }

    func read(_ id: UUID) throws -> Entry {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let file = metadataURL(id)
        let properties = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink != true,
              let size = properties.fileSize, (1...80_000_000).contains(size) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file))
        guard entry.id == id, !entry.recipe.isEmpty, entry.recipe.count <= 55_000_000,
              (0...253_402_300_799).contains(entry.capturedAt.timeIntervalSince1970) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        switch entry.phase {
        case .awaitingProxy:
            guard entry.expectedWidth == nil, entry.expectedHeight == nil, entry.assetIdentifier == nil,
                  entry.libraryEdit == nil, entry.finalSHA256 == nil, entry.finalPublished != true else {
                throw CocoaError(.fileReadCorruptFile)
            }
        case .proxyReady, .registeringAsset, .awaitingFinal, .ready, .delivered:
            guard let width = entry.expectedWidth, let height = entry.expectedHeight,
                  (1...100_000).contains(width), (1...100_000).contains(height),
                  entry.libraryEdit == nil || entry.phase == .ready || entry.phase == .delivered,
                  entry.finalPublished != true || entry.phase == .ready || entry.phase == .delivered,
                  FileManager.default.fileExists(atPath: proxyURL(id).path),
                  entry.phase != .proxyReady || entry.assetIdentifier == nil,
                  (entry.phase != .awaitingFinal && entry.phase != .ready && entry.phase != .delivered) || entry.assetIdentifier?.isEmpty == false,
                  (entry.phase != .ready && entry.phase != .delivered) ||
                    (FileManager.default.fileExists(atPath: finalURL(id).path) && entry.finalSHA256?.utf8.count == 64),
                  (entry.phase == .ready || entry.phase == .delivered) || entry.finalSHA256 == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return entry
    }

    private func matches(_ bytes: Data, at url: URL) throws -> Bool {
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink != true,
              properties.fileSize == bytes.count else { return false }
        return try Data(contentsOf: url, options: .mappedIfSafe) == bytes
    }

    private func writeNewOrMatching(_ bytes: Data, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            guard try matches(bytes, at: url) else { throw CocoaError(.fileWriteFileExists) }
            return
        }
#if os(iOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
#else
        try bytes.write(to: url, options: .atomic)
#endif
    }

    private func write(_ entry: Entry) throws {
        let bytes = try JSONEncoder().encode(entry)
#if os(iOS)
        try bytes.write(to: metadataURL(entry.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
#else
        try bytes.write(to: metadataURL(entry.id), options: .atomic)
#endif
    }
}
