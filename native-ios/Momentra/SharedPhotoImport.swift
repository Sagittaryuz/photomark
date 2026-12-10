import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Moves a shared photo into the existing capture journals. The shared input
/// remains available until its protected copy, profile and destination queues
/// have all been prepared successfully.
enum SharedPhotoImport {
    struct Staged {
        let request: SharedPhotoIntake.Request
        let original: URL
        let root: URL
        let intakeRoot: URL
        let profile: StampProfile
        let date: Date
        let personalQueued: Bool
        let businessQueued: Bool
    }

    static func stage(id: UUID, intakeRoot: URL, appRoot: URL, profile: StampProfile, date: Date,
                      plan: CloudDeliveryPlan?, target: BusinessCaptureTarget?) throws -> Staged {
        let (originalRequest, source) = try SharedPhotoIntake.read(id, root: intakeRoot)
        guard originalRequest.profileID == profile.id else { throw SharedPhotoIntake.Failure.invalidRequest }
        if let owner = originalRequest.ownerUserID {
            guard let target, target.userID == owner, target.organizationID == profile.id else {
                throw SharedPhotoIntake.Failure.invalidRequest
            }
            if let plan, !plan.deliveries.isEmpty {
                guard plan.organizationDedup?.organizationID == target.organizationID,
                      plan.organizationDedup?.userID == owner, plan.keepLocal else { throw SharedPhotoIntake.Failure.invalidRequest }
            }
        } else if target != nil || plan?.organizationDedup != nil { throw SharedPhotoIntake.Failure.invalidRequest }
        let request = try SharedPhotoIntake.freezeCaptureDate(date, id: id, root: intakeRoot)
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
              let type = CGImageSourceGetType(image), let ext = UTType(type as String)?.preferredFilenameExtension?.lowercased(),
              ["jpg", "jpeg", "png", "heic", "heif"].contains(ext) else { throw SharedPhotoIntake.Failure.invalidFile }
        let expected = CloudFileFingerprint(byteCount: request.byteCount, sha256: request.sha256)
        guard try CloudFileFingerprint.read(source) == expected else { throw SharedPhotoIntake.Failure.integrity }
        let index = PhotoProfileIndex.load(root: appRoot)
        if let existing = index.captures[id],
           existing.id != profile.id || existing.organizationID != target?.organizationID {
            throw SharedPhotoIntake.Failure.invalidRequest
        }
        if let existing = index.dates[id], existing != date { throw SharedPhotoIntake.Failure.invalidRequest }
        let folder = appRoot.appendingPathComponent("Originals", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let original = folder.appendingPathComponent(id.uuidString + "." + ext)
        if !FileManager.default.fileExists(atPath: original.path) {
            let temporary = folder.appendingPathComponent("." + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try FileManager.default.copyItem(at: source, to: temporary)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: temporary.path)
            guard try CloudFileFingerprint.read(temporary) == expected else { throw SharedPhotoIntake.Failure.integrity }
            try FileManager.default.moveItem(at: temporary, to: original)
        }
        guard try CloudFileFingerprint.read(original) == expected else { throw SharedPhotoIntake.Failure.integrity }
        let tag = CaptureProfileTag(id: profile.id, name: profile.name, organizationID: target?.organizationID,
                                    scope: target == nil ? "local" : "organization")
        let location = GalleryFileInformation(url: original).location
        try PhotoProfileIndex.register(captureID: id, profile: tag, captureDate: date, root: appRoot, location: location)
        var personalQueued = false, businessQueued = false
        if let plan, !plan.deliveries.isEmpty {
            try CloudArchiveJournal(root: appRoot).enqueue(id: id, date: date, originalExtension: ext, plan: plan, profile: tag)
            personalQueued = true
        }
        if let target {
            try BusinessArchiveJournal(root: appRoot).enqueue(id: id, date: date, originalExtension: ext,
                source: original, target: target, profile: tag)
            businessQueued = true
        }
        return Staged(request: request, original: original, root: appRoot, intakeRoot: intakeRoot, profile: profile, date: date,
                      personalQueued: personalQueued, businessQueued: businessQueued)
    }

    static func finish(_ staged: Staged) async throws -> URL {
        let id = staged.request.id
        let expected = CloudFileFingerprint(byteCount: staged.request.byteCount, sha256: staged.request.sha256)
        guard try CloudFileFingerprint.read(staged.original) == expected else { throw SharedPhotoIntake.Failure.integrity }
        let output = staged.root.appendingPathComponent("Processed", isDirectory: true).appendingPathComponent(id.uuidString + ".jpg")
        if !FileManager.default.fileExists(atPath: output.path) {
            _ = try await GalleryPhotoActions.copyWithStamp(url: staged.original, date: staged.date, profile: staged.profile,
                                                            captureID: id, root: staged.root)
        }
        guard let source = CGImageSourceCreateWithURL(output as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .jpeg) == true,
              try CloudFileFingerprint.read(output).byteCount > 0,
              try CloudFileFingerprint.read(staged.original) == expected else { throw SharedPhotoIntake.Failure.integrity }
        if staged.personalQueued { try CloudArchiveJournal(root: staged.root).markReady(id: id) }
        if staged.businessQueued { try BusinessArchiveJournal(root: staged.root).markReady(id: id, stampedSource: output) }
        try CloudArchiveJournal(root: staged.root).serializeCleanup {
            guard try CloudFileFingerprint.read(staged.original) == expected,
                  try CloudFileFingerprint.read(output).byteCount > 0 else { throw SharedPhotoIntake.Failure.integrity }
            if !SharedPhotoIntake.isCompleted(id, root: staged.intakeRoot) {
                try SharedPhotoIntake.markCompleted(id, root: staged.intakeRoot)
                try? SharedPhotoIntake.discardCompletedPayload(id, root: staged.intakeRoot)
            }
        }
        if staged.personalQueued || staged.businessQueued {
            CloudBackgroundScheduler.scheduleIfNeeded()
            NotificationCenter.default.post(name: .momentraCloudCaptureStaged, object: nil)
        }
        return output
    }
}
