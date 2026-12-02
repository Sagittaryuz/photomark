import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The action extension and the app may exchange files only in an explicitly
/// provisioned Photomark-owned App Group. Never fall back to a different group.
enum SharedPhotoIntake {
    static let groupIdentifier = "group.br.com.momentra.camera"
    static let maximumBytes: Int64 = 100 * 1024 * 1024

    struct Request: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let profileID: UUID
        let ownerUserID: String?
        let createdAt: Date
        let byteCount: Int64
        let sha256: String
        var captureDate: Date? = nil
    }

    enum Failure: Error { case groupUnavailable, invalidFile, invalidRequest, sizeLimit, integrity }

    static func groupRoot() throws -> URL {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
            throw Failure.groupUnavailable
        }
        return container.appendingPathComponent("PhotoActionIntake-v1", isDirectory: true)
    }

    /// Publishes the manifest last, so the app never sees an incomplete copy.
    /// The original Photos asset and the source supplied by iOS are untouched.
    static func enqueue(source: URL, profileID: UUID, ownerUserID: String?, root: URL) throws -> Request {
        guard ownerUserID.map({ !$0.isEmpty && $0.utf8.count <= 128 && !$0.unicodeScalars.contains(where: { $0.value < 32 }) }) ?? true else {
            throw Failure.invalidRequest
        }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size > 0 else { throw Failure.invalidFile }
        guard Int64(size) <= maximumBytes else { throw Failure.sizeLimit }
        let id = UUID(), directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        guard !manager.fileExists(atPath: directory.path) else { throw Failure.invalidRequest }
        try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var published = false
        defer { if !published { try? manager.removeItem(at: directory) } }
        let payload = directory.appendingPathComponent("source")
        try manager.copyItem(at: source, to: payload)
        try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: payload.path)
        guard let image = CGImageSourceCreateWithURL(payload as CFURL, nil), CGImageSourceGetCount(image) > 0,
              let imageType = CGImageSourceGetType(image), UTType(imageType as String)?.conforms(to: .image) == true else {
            throw Failure.invalidFile
        }
        let fingerprint = try fingerprint(payload)
        guard fingerprint.size == Int64(size) else { throw Failure.integrity }
        let request = Request(id: id, profileID: profileID, ownerUserID: ownerUserID, createdAt: Date(),
                              byteCount: fingerprint.size, sha256: fingerprint.hash)
        try JSONEncoder().encode(request).write(to: directory.appendingPathComponent("request.json"),
                                               options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        published = true
        return request
    }

    static func read(_ id: UUID, root: URL) throws -> (Request, URL) {
        let directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let directoryValues = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard directoryValues.isDirectory == true, directoryValues.isSymbolicLink != true else { throw Failure.invalidRequest }
        let metadata = directory.appendingPathComponent("request.json")
        let attributes = try metadata.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, (1...16_384).contains(size) else { throw Failure.invalidRequest }
        let request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: metadata))
        guard request.id == id, request.byteCount > 0, request.byteCount <= maximumBytes,
              request.sha256.count == 64, request.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              request.ownerUserID.map({ !$0.isEmpty && $0.utf8.count <= 128 && !$0.unicodeScalars.contains(where: { $0.value < 32 }) }) ?? true else {
            throw Failure.invalidRequest
        }
        let file = directory.appendingPathComponent("source")
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              values.fileSize.map({ Int64($0) }) == request.byteCount else { throw Failure.integrity }
        let actual = try fingerprint(file)
        guard actual.size == request.byteCount, actual.hash == request.sha256 else { throw Failure.integrity }
        return (request, file)
    }

    /// The date selected for a request is frozen before any destination is
    /// queued, so a retry cannot silently change filenames or timestamps.
    static func freezeCaptureDate(_ date: Date, id: UUID, root: URL) throws -> Request {
        guard (0...253_402_300_799).contains(date.timeIntervalSince1970) else { throw Failure.invalidRequest }
        var (request, _) = try read(id, root: root)
        if let previous = request.captureDate, previous != date { throw Failure.invalidRequest }
        if request.captureDate == nil {
            request.captureDate = date
            let metadata = root.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("request.json")
            try JSONEncoder().encode(request).write(to: metadata, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return request
    }

    static func pending(root: URL) throws -> [Request] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var result: [Request] = []
        for entry in entries {
            guard let id = UUID(uuidString: entry.lastPathComponent),
                  !isCompleted(id, root: root) else { continue }
            // A damaged request remains untouched and is not treated as completed.
            if let (request, _) = try? read(id, root: root) { result.append(request) }
        }
        return result.sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
    }

    static func markCompleted(_ id: UUID, root: URL) throws {
        let (request, _) = try read(id, root: root)
        guard request.captureDate != nil else { throw Failure.invalidRequest }
        let marker = root.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("completed.json")
        try JSONEncoder().encode(request.id).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func isCompleted(_ id: UUID, root: URL) -> Bool {
        let marker = root.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("completed.json")
        guard let values = try? marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, (1...128).contains(size),
              let data = try? Data(contentsOf: marker), let saved = try? JSONDecoder().decode(UUID.self, from: data) else { return false }
        return saved == id
    }

    /// Called only after the app-owned original and stamped copy are durable.
    /// The Photos asset is never touched; failure leaves the shared copy intact.
    static func discardCompletedPayload(_ id: UUID, root: URL) throws {
        guard isCompleted(id, root: root) else { throw Failure.invalidRequest }
        let (_, payload) = try read(id, root: root)
        try FileManager.default.removeItem(at: payload)
    }

    private static func fingerprint(_ url: URL) throws -> (size: Int64, hash: String) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256(), total: Int64 = 0
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            total += Int64(bytes.count)
            guard total <= maximumBytes else { throw Failure.sizeLimit }
            digest.update(data: bytes)
        }
        return (total, digest.finalize().map { String(format: "%02x", $0) }.joined())
    }
}
