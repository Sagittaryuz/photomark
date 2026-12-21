import CoreLocation
import Foundation

/// A confirmed review uses the same renderer and business journal as ordinary
/// captures. It never assigns an unreviewed photo or starts an RDO.
@MainActor
enum LockedCaptureReviewCoordinator {
    typealias Validator = (LockedCaptureReviewStore.Decision) async throws -> Void

    static func permitsOrganization(_ choice: LockedCaptureReviewStore.Decision, currentUser: String?,
                                    verified: Bool, profileUser: String?, profileIDs: [UUID],
                                    organizations: [BusinessAPIClient.OrganizationSummary]) -> Bool {
        guard choice.valid, choice.scope == "organization", let target = choice.target,
              verified, currentUser == target.userID, profileUser == target.userID,
              profileIDs.filter({ $0 == target.organizationID }).count == 1 else { return false }
        let matches = organizations.filter { UUID(uuidString: $0.id) == target.organizationID }
        guard matches.count == 1, let organization = matches.first,
              ["owner", "administrator", "member"].contains(organization.role),
              organization.profileReady == true, organization.captureReady == true,
              (organization.storageProvider ?? .oneDrive) == target.provider,
              organization.storageIdentity == target.storageIdentity else { return false }
        return true
    }

    static func validate(_ choice: LockedCaptureReviewStore.Decision, profiles: StampProfilesStore,
                         identity suppliedIdentity: BusinessIdentity? = nil) async throws {
        let identity = suppliedIdentity ?? .shared
        guard choice.valid else { throw CocoaError(.fileWriteInvalidFileName) }
        if choice.scope == "local" {
            guard choice.target == nil, profiles.profiles.contains(where: { $0.id == choice.profile.id }),
                  choice.profile.id != profiles.personalID || !choice.stamp else {
                throw CocoaError(.fileWriteNoPermission)
            }
            return
        }
        guard let target = choice.target, identity.emailVerified, identity.userID == target.userID,
              profiles.organizationIdentityUserID == target.userID,
              profiles.organizationProfiles.contains(where: { $0.id == target.organizationID }),
              let api = BusinessAPIClient.configured() else { throw BusinessAPIClient.Failure.unauthorized }
        let token = try await identity.verifiedToken(expectedUserID: target.userID)
        let organizations = try await api.myOrganizations(token: token).organizations
        guard !Task.isCancelled, permitsOrganization(choice, currentUser: identity.userID,
                verified: identity.emailVerified, profileUser: profiles.organizationIdentityUserID,
                profileIDs: profiles.organizationProfiles.map(\.id), organizations: organizations) else {
            throw BusinessAPIClient.Failure.unauthorized
        }
    }

    static func resolve(_ id: UUID, choice: LockedCaptureReviewStore.Decision, personalID: UUID,
                        root: URL, validate: Validator) async throws {
        try Task.checkCancellation()
        try await validate(choice)
        try Task.checkCancellation()
        var record = try LockedCaptureReviewStore.begin(id, decision: choice, personalID: personalID, root: root)
        if record.completed == true { return }
        let capturedLocation = record.location.map {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude),
                       altitude: 0, horizontalAccuracy: $0.accuracy, verticalAccuracy: -1, timestamp: $0.timestamp)
        }
        if record.result == nil {
            let bytes: Data
            if choice.stamp {
                let profileData = try JSONEncoder().encode(choice.profile)
                let locationData = try JSONEncoder().encode(record.location)
                let original = LockedCaptureReviewStore.originalURL(id, root: root)
                let date = record.capturedAt
                let aspectValue = record.aspect
                let render = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let profile = try JSONDecoder().decode(StampProfile.self, from: profileData)
                    let location = try JSONDecoder().decode(LockedCaptureMetadata.Location?.self, from: locationData).map {
                        CLLocation(coordinate: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude),
                                   altitude: 0, horizontalAccuracy: $0.accuracy, verticalAccuracy: -1, timestamp: $0.timestamp)
                    }
                    guard let aspect = PhotoAspect(rawValue: aspectValue) else { throw CocoaError(.fileReadCorruptFile) }
                    let result = try await GalleryPhotoActions.renderWithStamp(url: original, date: date, profile: profile,
                                                                               capturedLocation: location, aspect: aspect)
                    try Task.checkCancellation()
                    return result.data
                }
                bytes = try await withTaskCancellationHandler {
                    try await render.value
                } onCancel: { render.cancel() }
            } else {
                let processed = LockedCaptureReviewStore.processedURL(id, root: root)
                bytes = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: processed, options: .mappedIfSafe)
                }.value
            }
            try Task.checkCancellation()
            try await validate(choice)
            try Task.checkCancellation()
            record = try LockedCaptureReviewStore.stage(id, bytes: bytes, root: root)
        }
        try await validate(choice)
        try Task.checkCancellation()
        try LockedCaptureReviewStore.checkPreparedDelivery(id, root: root)
        let tag = CaptureProfileTag(id: choice.profile.id, name: String(choice.profile.name.prefix(60)),
            organizationID: choice.target?.organizationID, scope: choice.scope)
        try PhotoProfileIndex.registerReviewed(captureID: id, profile: tag, captureDate: record.capturedAt,
                                               root: root, location: capturedLocation)
        record = try LockedCaptureReviewStore.applyStaged(id, root: root)
        if let target = choice.target {
            let journal = BusinessArchiveJournal(root: root)
            try journal.enqueue(id: id, date: record.capturedAt, originalExtension: "jpg",
                source: LockedCaptureReviewStore.originalURL(id, root: root), target: target, profile: tag)
            try journal.markReady(id: id, stampedSource: LockedCaptureReviewStore.processedURL(id, root: root))
        }
        try LockedCaptureReviewStore.complete(id, root: root)
        NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
        if choice.target != nil {
            CloudBackgroundScheduler.scheduleIfNeeded()
            NotificationCenter.default.post(name: .momentraCloudCaptureStaged, object: nil)
        }
    }
}
