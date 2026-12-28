import Foundation

/// Only the verified business session can request private rows. A personal
/// Drive account, PhotoKit permission or a matching label cannot grant access.
struct GalleryArchiveRequest: Equatable {
    let owner: String
    let organizations: Set<UUID>
    let refresh: Int
    let activation: Int
    let provider: CloudDeliveryPlan.Provider?

    init?(user: String?, verified: Bool, profileUser: String?, profiles: Set<UUID>,
          selected: UUID?, corporate: Bool, eligible: Bool, refresh: Int, activation: Int,
          provider: CloudDeliveryPlan.Provider? = nil) {
        guard eligible, verified, let user, !user.isEmpty, user == profileUser,
              !profiles.isEmpty, selected == nil || corporate else { return nil }
        if let selected {
            guard profiles.contains(selected) else { return nil }
            organizations = [selected]
        } else { organizations = profiles }
        owner = user
        self.refresh = refresh
        self.activation = activation
        self.provider = provider
    }

    // Manual refresh changes only the request generation. Activation, owner
    // and tenant membership must still match to retain an authorized projection.
    func canRetain(_ previous: Self?) -> Bool {
        sharesScope(with: previous) && activation == previous?.activation
    }

    func sharesScope(with previous: Self?) -> Bool {
        guard let previous else { return false }
        return owner == previous.owner && organizations == previous.organizations && provider == previous.provider
    }

    func accepts(_ response: Self, currentLoad: UUID, responseLoad: UUID) -> Bool {
        self == response && currentLoad == responseLoad
    }

    func permits(_ organization: BusinessAPIClient.OrganizationSummary) -> Bool {
        guard let id = UUID(uuidString: organization.id), organizations.contains(id),
              organization.profileReady == true, provider == nil || provider == .googleDrive else { return false }
        return BusinessGalleryScope(organization: organization, viewerID: owner)
            .allowsPrivate(currentUser: owner, author: owner)
    }

    func permitsBusiness(_ organization: BusinessAPIClient.OrganizationSummary) -> Bool {
        guard let id = UUID(uuidString: organization.id), organizations.contains(id),
              organization.profileReady == true,
              ["owner", "administrator", "member"].contains(organization.role) else { return false }
        return true
    }
}

struct GalleryOwnerPhoto: Identifiable {
    let organization: String
    let owner: String
    let photo: BusinessAPIClient.ArchivePhoto
    var business: BusinessCloudOnlyReference? = nil

    static func fromBusiness(_ reference: BusinessCloudOnlyReference) -> Self? {
        guard reference.valid, reference.stamped.byteCount <= Int64(Int.max) else { return nil }
        let photo = BusinessAPIClient.ArchivePhoto(id: reference.id.uuidString.lowercased(),
            fileID: "team-\(reference.organizationID.uuidString.lowercased())-\(reference.id.uuidString.lowercased())",
            bytes: Int(reference.stamped.byteCount), sha256: reference.stamped.sha256,
            createdAt: Int64(reference.createdAt.timeIntervalSince1970 * 1000), location: reference.location)
        return Self(organization: reference.organizationID.uuidString.lowercased(), owner: reference.userID,
                    photo: photo, business: reference)
    }

    var id: String { "\(business == nil ? "private" : "business")/\(owner.utf8.count)/\(owner)/\(organization.lowercased())/\(photo.id.lowercased())" }

    /// A favorite belongs only to this owner, organization and exact file.
    var favoriteKey: String {
        GalleryOwnerFavoriteKey.make(owner: owner, organization: organization, capture: photo.id,
            file: photo.fileID, digest: photo.sha256, bytes: photo.bytes, business: business != nil)
    }

    func allowed(by request: GalleryArchiveRequest?) -> Bool {
        guard let request, request.owner == owner, let uuid = UUID(uuidString: organization) else { return false }
        guard request.organizations.contains(uuid) else { return false }
        if let business {
            return business.valid && business.userID == owner && business.organizationID == uuid &&
                business.id.uuidString.lowercased() == photo.id.lowercased() &&
                (request.provider == nil || request.provider == business.provider)
        }
        return request.provider == nil || request.provider == .googleDrive
    }

    /// Use an independently available stamped copy, not the private Drive
    /// file or one of its grouped storage references. Scope must match by ID.
    func localStampedCopy(in items: [GalleryItem], request: GalleryArchiveRequest?,
                          fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> GalleryItem? {
        guard allowed(by: request), let capture = UUID(uuidString: photo.id),
              let organizationID = UUID(uuidString: organization) else { return nil }
        return items.first { item in
            guard item.captureIDForUpload == capture,
                  item.profile?.scope == "organization",
                  item.profile?.organizationID == organizationID,
                  case .capture(let file) = item.source,
                  file.isProcessed, !file.isVideo, file.trashedAt == nil else { return false }
            return fileExists(file.url)
        }.map { copy in
            GalleryItem(source: copy.source, date: copy.date, profile: copy.profile)
        }
    }

    /// Same capture in different profiles is never evidence of the same file.
    /// Reject conflicting identities instead of picking one response by order.
    static func unique(_ input: [Self]) throws -> [Self] {
        var captures: [String: Self] = [:], files: [String: String] = [:]
        for row in input {
            guard UUID(uuidString: row.photo.id) != nil, !row.photo.fileID.isEmpty else {
                throw BusinessAPIClient.Failure.invalidResponse
            }
            if let prior = captures[row.id] {
                guard prior.photo.fileID == row.photo.fileID, prior.photo.sha256 == row.photo.sha256,
                      prior.photo.bytes == row.photo.bytes, prior.photo.createdAt == row.photo.createdAt
                else { throw BusinessAPIClient.Failure.invalidResponse }
                continue
            }
            guard files.updateValue(row.id, forKey: row.photo.fileID) == nil else {
                throw BusinessAPIClient.Failure.invalidResponse
            }
            captures[row.id] = row
        }
        return Array(captures.values)
    }
}

/// Read-only rows are never GalleryItems. They cannot reach editing, drag and
/// drop, indexing, trash, synchronization or shared export via a storage copy.
enum GalleryCaptureRow: Identifiable {
    case ordinary(GalleryItem)
    case privatePhoto(GalleryOwnerPhoto)

    var ordinaryItem: GalleryItem? {
        if case .ordinary(let item) = self { return item }
        return nil
    }
    var id: String {
        switch self {
        case .ordinary(let item): item.id
        case .privatePhoto(let row): row.id
        }
    }
    var date: Date? {
        switch self {
        case .ordinary(let item): item.date
        case .privatePhoto(let row): row.photo.date
        }
    }

    static func excludingVerifiedFiles(_ ordinary: [GalleryItem], archive: [GalleryOwnerPhoto]) -> [GalleryItem] {
        guard !archive.isEmpty else { return ordinary }
        let files = Set(archive.map(\.photo.fileID))
        // Compare the exact Drive file before grouping by capture UUID so it
        // cannot become a writable alternate copy of a different capture.
        return ordinary.filter { item in
            guard case .cloud(let cloud) = item.source, cloud.provider == .googleDrive else { return true }
            return !files.contains(cloud.catalogEntry.id)
        }
    }

    static func visible(_ rows: [Self], limit: Int) -> [Self] {
        Array(rows.suffix(max(0, limit)))
    }

    static func merge(_ ordinary: [GalleryItem], archive: [GalleryOwnerPhoto]) -> [Self] {
        return (ordinary.map(Self.ordinary) + archive.map(Self.privatePhoto)).sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
        }
    }
}
