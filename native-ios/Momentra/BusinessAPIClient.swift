import CryptoKit
import Foundation

/// The Firebase ID token is supplied by the sign-in session, never by a cloud archive account.
struct BusinessAPIClient {
    // Historical imports can rename existing cloud files. Keep them off unless a
    // specifically validated release opts in; missing configuration fails closed.
    static func legacyMigrationEnabled(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> Bool {
        info["PhotomarkLegacyMigrationEnabled"] as? Bool == true
    }
    static func configured(bundle: Bundle = .main) -> BusinessAPIClient? {
        guard let raw = bundle.object(forInfoDictionaryKey: "PhotomarkBusinessAPI") as? String,
              !raw.contains("$"), let url = URL(string: raw) else { return nil }
        return try? BusinessAPIClient(endpoint: url)
    }
    enum Failure: Error { case notConfigured, invalidRequest, unauthorized, unavailable, invalidResponse, storageAccountChangeRequiresMigration, googleFolderRestricted, mailboxMismatch, mailNotConfigured, microsoftToken, microsoftDrive, microsoftPermission, microsoftIdentity, microsoftConfiguration, businessDatabase, businessConfiguration }
    private struct SafeServerError: Decodable { let error: String }
    struct OrganizationReceipt: Decodable { let organizationId: String }
    struct InvitationReceipt: Decodable { let id: String; let expiresAt: Int64 }
    struct ProfileReceipt: Decodable { let organizationId: String; let versionId: String; let layoutJSON: String }
    struct VersionReceipt: Decodable { let versionId: String }
    struct AssetReceipt: Decodable { let assetId: String }
    struct Asset: Decodable { let mimeType: String; let base64: String }
    struct OrganizationSettings: Decodable { let id: String; let name: String; let photoAssetId: String; let contactEmail: String? }
    struct Member: Decodable, Identifiable { let userId: String; let role: String; let email: String?; let displayName: String?; let revocationPending: Bool?; var id: String { userId } }
    struct MemberList: Decodable { let members: [Member] }
    struct MemberRemoval: Decodable { let complete: Bool }
    struct CaptureReservation: Decodable { let captureId: String; let variant: String; let state: String }
    struct UploadStart: Decodable { let state: String; let nextOffset: Int64 }
    struct TeamPhoto: Decodable, Identifiable {
        let captureId: String
        let authorId: String
        let filename: String
        let createdAt: Int64
        let byteCount: Int64
        var sha256: String? = nil
        var storageProvider: CloudDeliveryPlan.Provider? = nil
        var storageIdentity: String? = nil
        var id: String { captureId }
        var date: Date { Date(timeIntervalSince1970: Double(createdAt) / 1000) }
    }
    struct TeamPhotoPage: Decodable { let photos: [TeamPhoto]; let nextCursor: String }
    struct OrganizationSummary: Decodable, Identifiable { let id: String; let name: String; let role: String; let photoAssetId: String; let captureReady: Bool?; let ownerArchiveReady: Bool?; let profileReady: Bool?; let storageIdentity: String?; let storageProvider: CloudDeliveryPlan.Provider? }
    struct OrganizationList: Decodable { let organizations: [OrganizationSummary] }
    struct StorageConnection: Decodable { let connected: Bool }
    struct GoogleOwnerStatus: Decodable {
        enum State: String, Decodable { case disconnected, linked, available, active }
        let state: State
    }
    struct StorageSelection: Decodable { let storageProvider: CloudDeliveryPlan.Provider }
    struct FolderProvisioning: Decodable { let ready: Bool }
    struct MemberProviderBinding: Decodable { let linked: Bool }
    private let endpoint: URL
    private let transport: (URLRequest) async throws -> (Data, URLResponse)

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    init(endpoint: URL) throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        try self.init(endpoint: endpoint, transport: { try await session.data(for: $0) })
    }

    init(endpoint: URL, transport: @escaping (URLRequest) async throws -> (Data, URLResponse)) throws {
        guard let components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              components.scheme == "https", let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/" else { throw Failure.notConfigured }
        self.endpoint = endpoint
        self.transport = transport
    }

    func createOrganization(name: String, contactEmail: String, token: String) async throws -> OrganizationReceipt {
        try await post(path: ["v1", "organizations"], values: ["name": name, "contactEmail": contactEmail], token: token)
    }

    private struct RDOEventReceipt: Decodable { let accepted: Bool }

    // Only opaque IDs are sent. The server checks the authenticated owner and
    // the configured RDO folder before forwarding a hint to the private bridge.
    func notifyRDOPhoto(photoID: UUID, driveFileID: String, folderID: String, token: String) async throws {
        let receipt: RDOEventReceipt = try await post(path: ["v1", "rdo", "photo-event"],
            values: ["photoID": photoID.uuidString, "driveFileID": try Self.id(driveFileID),
                     "folderID": try Self.id(folderID)], token: token, maxBodySize: 4096)
        guard receipt.accepted else { throw Failure.invalidRequest }
    }

    func myOrganizations(token: String) async throws -> OrganizationList {
        try await post(path: ["v1", "organizations", "mine"], values: [:], token: token)
    }

    func ensureOwnerOrganization(token: String) async throws -> OrganizationReceipt {
        try await post(path: ["v1", "organizations", "bootstrap-owner"], values: [:], token: token)
    }

    func connectOneDrive(organizationID: String, refreshToken: String, token: String) async throws -> StorageConnection {
        guard !refreshToken.isEmpty, refreshToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "onedrive", "connect"],
                              values: ["refreshToken": refreshToken], token: token, maxBodySize: 20000)
    }

    /// This only stores an owner-authorized credential; folder provisioning and
    /// sharing must be verified before Google Drive is offered as usable storage.
    func connectGoogleDrive(organizationID: String, refreshToken: String, token: String) async throws -> StorageConnection {
        guard !refreshToken.isEmpty, refreshToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "google-drive", "connect"],
                              values: ["refreshToken": refreshToken], token: token, maxBodySize: 20000)
    }

    func provisionOwnerFolder(organizationID: String, token: String) async throws -> FolderProvisioning {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "onedrive", "provision-owner"], values: [:], token: token)
    }

    func provisionGoogleOwnerHierarchy(organizationID: String, token: String) async throws -> FolderProvisioning {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "google-drive", "provision-owner"], values: [:], token: token)
    }

    func googleOwnerStatus(organizationID: String, token: String) async throws -> GoogleOwnerStatus {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "google-drive", "status"], values: [:], token: token)
    }

    func selectOrganizationStorage(organizationID: String, provider: CloudDeliveryPlan.Provider, token: String) async throws -> StorageSelection {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "select"],
                       values: ["storageProvider": provider.rawValue], token: token)
    }

    func provisionGoogleMemberStorage(organizationID: String, accessToken: String, token: String) async throws -> FolderProvisioning {
        guard !accessToken.isEmpty, accessToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "google-drive", "provision-member"],
                              values: ["accessToken": accessToken], token: token, maxBodySize: 20000)
    }

    func bindMemberOneDrive(organizationID: String, accessToken: String, token: String) async throws -> MemberProviderBinding {
        guard !accessToken.isEmpty, accessToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "onedrive", "bind-member"],
                              values: ["accessToken": accessToken], token: token, maxBodySize: 20000)
    }

    /// Bind the member's separately authorized Google identity; this does not
    /// provision a folder or grant access by itself.
    func bindMemberGoogleDrive(organizationID: String, accessToken: String, token: String) async throws -> MemberProviderBinding {
        guard !accessToken.isEmpty, accessToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "google-drive", "bind-member"],
                              values: ["accessToken": accessToken], token: token, maxBodySize: 20000)
    }

    func provisionMemberOneDrive(organizationID: String, accessToken: String, token: String) async throws -> FolderProvisioning {
        guard !accessToken.isEmpty, accessToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "storage", "onedrive", "provision-member"],
                              values: ["accessToken": accessToken], token: token, maxBodySize: 20000)
    }

    func connectGoogleMail(organizationID: String, refreshToken: String, token: String) async throws -> StorageConnection {
        guard !refreshToken.isEmpty, refreshToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "mail", "gmail", "connect"],
                              values: ["refreshToken": refreshToken], token: token, maxBodySize: 20000)
    }

    func connectMicrosoftMail(organizationID: String, refreshToken: String, token: String) async throws -> StorageConnection {
        guard !refreshToken.isEmpty, refreshToken.utf8.count <= 16384 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "mail", "microsoft", "connect"],
                              values: ["refreshToken": refreshToken], token: token, maxBodySize: 20000)
    }

    func invite(organizationID: String, email: String, token: String) async throws -> InvitationReceipt {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "invitations"], values: ["email": email], token: token)
    }

    func listMembers(organizationID: String, token: String) async throws -> MemberList {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "members", "list"], values: [:], token: token)
    }

    func removeMember(organizationID: String, userID: String, token: String) async throws -> MemberRemoval {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "members", try Self.id(userID), "remove"], values: [:], token: token)
    }

    func reserveCapture(organizationID: String, captureID: UUID, filename: String,
                        fingerprint: CloudFileFingerprint, token: String, provider: CloudDeliveryPlan.Provider = .oneDrive,
                        storageIdentity: String? = nil) async throws -> CaptureReservation {
        struct Payload: Encodable { let captureId: String; let filename: String; let byteCount: Int64; let sha256: String; let storageIdentity: String? }
        let body = try JSONEncoder().encode(Payload(captureId: captureID.uuidString, filename: filename,
                                                   byteCount: fingerprint.byteCount, sha256: fingerprint.sha256, storageIdentity: storageIdentity))
        return try await postBody(path: ["v1", "organizations", try Self.id(organizationID), Self.capturePath(provider), "reserve"], body: body, token: token)
    }

    func startCaptureUpload(organizationID: String, captureID: UUID, variant: String, token: String, provider: CloudDeliveryPlan.Provider = .oneDrive) async throws -> UploadStart {
        guard ["original", "stamped"].contains(variant) else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), Self.capturePath(provider), captureID.uuidString, variant, "start"], values: [:], token: token)
    }

    func sendCaptureChunk(organizationID: String, captureID: UUID, variant: String, offset: Int64,
                          bytes: Data, token: String, provider: CloudDeliveryPlan.Provider = .oneDrive) async throws -> UploadStart {
        guard ["original", "stamped"].contains(variant), offset >= 0, !bytes.isEmpty, bytes.count <= 320 * 1024 * 10 else { throw Failure.invalidRequest }
        return try await postBody(path: ["v1", "organizations", try Self.id(organizationID), Self.capturePath(provider), captureID.uuidString, variant, "chunk"],
                                  body: bytes, token: token, maxBodySize: 320 * 1024 * 10,
                                  contentType: "application/octet-stream", uploadOffset: offset)
    }

    func verifyCapture(organizationID: String, captureID: UUID, variant: String, token: String, provider: CloudDeliveryPlan.Provider = .oneDrive) async throws -> UploadStart {
        guard ["original", "stamped"].contains(variant) else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), Self.capturePath(provider), captureID.uuidString, variant, "verify"], values: [:], token: token)
    }

    func reconcileCapture(organizationID: String, captureID: UUID, variant: String, token: String, provider: CloudDeliveryPlan.Provider = .oneDrive) async throws -> UploadStart {
        guard ["original", "stamped"].contains(variant) else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), Self.capturePath(provider), captureID.uuidString, variant, "reconcile"], values: [:], token: token)
    }

    private static func capturePath(_ provider: CloudDeliveryPlan.Provider) -> String {
        provider == .googleDrive ? "google-captures" : "captures"
    }

    struct ArchiveLocation: Codable, Equatable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    struct ArchivePhoto: Identifiable, Decodable {
        let id: String
        let fileID: String
        let bytes: Int
        let sha256: String
        let createdAt: Int64
        var location: ArchiveLocation? = nil
        var date: Date { Date(timeIntervalSince1970: Double(createdAt) / 1000) }
    }

    private struct ArchivePage: Decodable { let photos: [ArchivePhoto] }

    struct PrivateCapability: Decodable { let audience: String; let writable: Bool }
    struct PrivateReceipt: Decodable { let verified: Bool; let sha256: String?; let bytes: Int? }

    func privateCapability(_ org: String, token: String) async throws -> Bool {
        let result: PrivateCapability = try await post(path: ["v1","organizations",try Self.id(org),"private-copy","capability"],
                                                       values: [:], token: token)
        return result.writable && result.audience == "owner"
    }

    func privateReceipt(_ org: String, token: String, digest: String, confirmedBytes: Data? = nil) async throws -> PrivateReceipt {
        guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else { throw Failure.invalidRequest }
        let path = ["v1","organizations",try Self.id(org),"private-copy",confirmedBytes == nil ? "verify" : "confirmed-owner-copy"]
        let (data, _) = try await send(path: path, body: confirmedBytes ?? Data("{}".utf8), token: token,
            maxBodySize: 20_000_000, contentType: confirmedBytes == nil ? "application/json" : "application/octet-stream",
            digest: digest)
        return try JSONDecoder().decode(PrivateReceipt.self, from: data)
    }

    func ownerPhotos(organizationID: String, token: String) async throws -> [ArchivePhoto] {
        let page: ArchivePage = try await post(path: ["v1", "organizations", try Self.id(organizationID), "owner-archive", "list"],
                                               values: [:], token: token)
        guard Set(page.photos.map(\.id)).count == page.photos.count,
              Set(page.photos.map(\.fileID)).count == page.photos.count,
              page.photos.allSatisfy({ UUID(uuidString: $0.id) != nil && (1...80_000_000).contains($0.bytes) &&
                  $0.sha256.utf8.count == 64 }) else { throw Failure.invalidResponse }
        return page.photos
    }

    func ownerImage(organizationID: String, photo: ArchivePhoto, thumbnail: Bool, token: String) async throws -> Data {
        let body = try JSONEncoder().encode(["id": photo.id, "fileID": photo.fileID, "sha256": photo.sha256])
        let (data, response) = try await send(path: ["v1", "organizations", try Self.id(organizationID),
            "owner-archive", thumbnail ? "thumbnail" : "image"], body: body, token: token)
        guard response.mimeType == "image/jpeg", !data.isEmpty else { throw Failure.invalidResponse }
        if thumbnail {
            guard data.count <= 2_000_000 else { throw Failure.invalidResponse }
        } else {
            guard data.count == photo.bytes,
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == photo.sha256
            else { throw Failure.invalidResponse }
        }
        return data
    }

    func listTeamPhotos(organizationID: String, cursor: String = "", token: String) async throws -> TeamPhotoPage {
        if !cursor.isEmpty { _ = try Self.id(cursor) }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "captures", "list"], values: ["cursor": cursor], token: token)
    }

    /// Match a device reference against the authenticated organization's
    /// current membership, storage binding and complete paginated catalog.
    func confirmsOwnCapture(_ reference: BusinessCloudOnlyReference, token: String) async throws -> Bool {
        guard reference.valid else { return false }
        let organizationID = reference.organizationID.uuidString.lowercased()
        let organizations = try await myOrganizations(token: token).organizations
        guard let organization = organizations.first(where: { UUID(uuidString: $0.id) == reference.organizationID }),
                organization.profileReady == true,
                ["owner", "administrator", "member"].contains(organization.role) else { throw Failure.unauthorized }
        var cursor = "", seen = Set<String>(), matches = 0
        repeat {
            try Task.checkCancellation()
            let page = try await listTeamPhotos(organizationID: organizationID, cursor: cursor, token: token)
            guard page.photos.count <= 200 else { throw Failure.invalidResponse }
            for photo in page.photos where UUID(uuidString: photo.captureId) == reference.id {
                  guard photo.authorId == reference.userID, photo.byteCount == reference.stamped.byteCount,
                        photo.sha256 == reference.stamped.sha256, photo.storageProvider == reference.provider,
                        CloudStorageIdentity.compare(photo.storageIdentity, reference.storageIdentity) == .same else { return false }
                matches += 1
            }
            cursor = page.nextCursor
            guard cursor.isEmpty || seen.insert(cursor).inserted else { throw Failure.invalidResponse }
        } while !cursor.isEmpty
        return matches == 1
    }

    func teamPhotoData(organizationID: String, captureID: String, thumbnail: Bool, token: String) async throws -> Data {
        guard UUID(uuidString: captureID) != nil else { throw Failure.invalidRequest }
        let (data, response) = try await send(path: ["v1", "organizations", try Self.id(organizationID), "captures", captureID,
                                                    thumbnail ? "thumbnail" : "image"], body: Data("{}".utf8), token: token)
        guard response.mimeType?.lowercased() == "image/jpeg", !data.isEmpty,
              data.count <= (thumbnail ? 2_000_000 : 80_000_000) else { throw Failure.invalidResponse }
        return data
    }

    /// Only the server-authorized author may read this variant. Callers must
    /// compare it against the frozen capture before considering local cleanup.
    func ownCaptureOriginal(organizationID: String, captureID: UUID, expected: CloudFileFingerprint,
                            token: String) async throws -> Data {
        guard (1...80_000_000).contains(expected.byteCount), expected.sha256.utf8.count == 64,
              expected.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.invalidRequest }
        let (data, response) = try await send(path: ["v1", "organizations", try Self.id(organizationID), "captures",
                                                    captureID.uuidString.lowercased(), "original"],
                                              body: Data("{}".utf8), token: token)
        guard response.mimeType?.lowercased() == "application/octet-stream", Int64(data.count) == expected.byteCount,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected.sha256
        else { throw Failure.invalidResponse }
        return data
    }

    func ownStampedCapture(_ reference: BusinessCloudOnlyReference, thumbnail: Bool, token: String) async throws -> Data {
        guard reference.valid else { throw Failure.invalidRequest }
        let body = try JSONEncoder().encode(["sha256": reference.stamped.sha256])
        let (data, response) = try await send(path: ["v1", "organizations", reference.organizationID.uuidString.lowercased(),
            "captures", reference.id.uuidString.lowercased(), thumbnail ? "own-thumbnail" : "own-image"], body: body, token: token)
        guard response.mimeType?.lowercased() == "image/jpeg", !data.isEmpty else { throw Failure.invalidResponse }
        if thumbnail {
            guard data.count <= 2_000_000 else { throw Failure.invalidResponse }
        } else {
            guard Int64(data.count) == reference.stamped.byteCount,
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == reference.stamped.sha256
            else { throw Failure.invalidResponse }
        }
        return data
    }

    func accept(organizationID: String, invitationID: String, token: String) async throws -> OrganizationReceipt {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "invitations", try Self.id(invitationID), "accept"], values: [:], token: token)
    }

    func readProfile(organizationID: String, token: String) async throws -> ProfileReceipt {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "profile", "read"], values: [:], token: token)
    }

    func migrateHybridMapDefault(organizationID: String, token: String) async throws -> VersionReceipt {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "profile", "hybrid-default"], values: [:], token: token)
    }

    func publishProfile(organizationID: String, layoutJSON: String, token: String, onlyIfAbsent: Bool = false) async throws -> VersionReceipt {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "profile", onlyIfAbsent ? "initialize" : "publish"], values: ["layoutJSON": layoutJSON], token: token)
    }

    func uploadAsset(organizationID: String, mimeType: String, imageData: Data, token: String) async throws -> AssetReceipt {
        guard ["image/jpeg", "image/png"].contains(mimeType), !imageData.isEmpty, imageData.count <= 262144 else { throw Failure.invalidRequest }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "assets", "upload"],
                              values: ["mimeType": mimeType, "base64": imageData.base64EncodedString()], token: token, maxBodySize: 360448)
    }

    func readAsset(organizationID: String, assetID: String, token: String) async throws -> Asset {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "assets", try Self.id(assetID), "read"], values: [:], token: token)
    }

    func readOrganization(organizationID: String, token: String) async throws -> OrganizationSettings {
        try await post(path: ["v1", "organizations", try Self.id(organizationID), "settings", "read"], values: [:], token: token)
    }

    func updateOrganization(organizationID: String, name: String, contactEmail: String,
                            photoAssetID: String, token: String) async throws -> OrganizationSettings {
        if !photoAssetID.isEmpty { _ = try Self.id(photoAssetID) }
        return try await post(path: ["v1", "organizations", try Self.id(organizationID), "settings", "update"],
                              values: ["name": name, "contactEmail": contactEmail, "photoAssetId": photoAssetID], token: token)
    }

    private func post<T: Decodable>(path: [String], values: [String: String], token: String, maxBodySize: Int = 98304) async throws -> T {
        let body = try JSONEncoder().encode(values)
        return try await postBody(path: path, body: body, token: token, maxBodySize: maxBodySize)
    }

    private func postBody<T: Decodable>(path: [String], body: Data, token: String, maxBodySize: Int = 98304,
                                         contentType: String = "application/json", uploadOffset: Int64? = nil) async throws -> T {
        let (data, _) = try await send(path: path, body: body, token: token, maxBodySize: maxBodySize,
                                       contentType: contentType, uploadOffset: uploadOffset)
        guard data.count <= 400000 else { throw Failure.unavailable }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.invalidResponse }
    }

    private func send(path: [String], body: Data, token: String, maxBodySize: Int = 98304,
                      contentType: String = "application/json", uploadOffset: Int64? = nil, digest: String? = nil) async throws -> (Data, HTTPURLResponse) {
        guard !token.isEmpty, token.utf8.count <= 16384,
              token.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 }) else { throw Failure.invalidRequest }
        guard body.count <= maxBodySize else { throw Failure.invalidRequest }
        var url = endpoint
        for component in path { url.appendPathComponent(component) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if let digest { request.setValue(digest, forHTTPHeaderField: "X-Photomark-Content-SHA256") }
        if let uploadOffset { request.setValue(String(uploadOffset), forHTTPHeaderField: "X-Upload-Offset") }
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if path.contains("owner-archive") || path.last == "mine" {
            if http.statusCode == 429 { throw GalleryPreviewQueue.Throttled() }
            if http.statusCode == 503 { throw URLError(.resourceUnavailable) }
        }
        if http.statusCode == 409 { throw Failure.storageAccountChangeRequiresMigration }
        if http.statusCode == 412 { throw Failure.mailNotConfigured }
        if http.statusCode == 422 { throw Failure.mailboxMismatch }
        if http.statusCode == 403, path.suffix(3).elementsEqual(["storage", "google-drive", "status"]), data.count <= 1024,
           (try? JSONDecoder().decode(SafeServerError.self, from: data).error) == "google-folder-restricted" {
            throw Failure.googleFolderRestricted
        }
        if http.statusCode == 401 || http.statusCode == 403 { throw Failure.unauthorized }
        if http.statusCode == 503, path.suffix(3).elementsEqual(["storage", "onedrive", "connect"]), data.count <= 1024,
           let code = try? JSONDecoder().decode(SafeServerError.self, from: data).error {
            switch code {
            case "provider-token-unavailable": throw Failure.microsoftToken
            case "provider-graph-unavailable": throw Failure.microsoftDrive
            case "provider-permission-missing": throw Failure.microsoftPermission
            case "provider-identity-mismatch": throw Failure.microsoftIdentity
            case "invalid-microsoft-client": throw Failure.microsoftConfiguration
            case "business-database-unavailable": throw Failure.businessDatabase
            case "business-configuration-unavailable": throw Failure.businessConfiguration
            default: break
            }
        }
        guard (200...299).contains(http.statusCode) else { throw Failure.unavailable }
        return (data, http)
    }

    private static func id(_ value: String) throws -> String {
        guard value.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil else { throw Failure.invalidRequest }
        return value
    }
}
