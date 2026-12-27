import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct DeferredPhotoAvailable { let file: URL; let sessionID: UUID? }
extension Notification.Name {
    static let momentraDeferredPhotoAvailable = Notification.Name("MomentraDeferredPhotoAvailable")
}

/// Converts the final Photos result into the existing profile, local-gallery,
/// and cloud-delivery paths. All context is the one frozen at the shutter.
struct DeferredPhotoMaterializer: DeferredPhotoSink, @unchecked Sendable {
    let root: URL
    private let enrichmentQueue = DispatchQueue(label: "br.com.momentra.deferred-photo.enrichment", qos: .utility)

    func preparePreview(captureID: UUID, recipe bytes: Data, proxyURL: URL) async throws {
        let journal = DeferredPhotoJournal(root: root)
        let entry = try journal.read(captureID)
        let recipe = try DeferredPhotoRecipe.decodeValidated(bytes)
        guard entry.phase != .awaitingProxy, entry.phase != .ready, entry.phase != .delivered,
              entry.recipe == bytes, entry.id == recipe.id, entry.capturedAt == recipe.capturedAt,
              proxyURL.standardizedFileURL == journal.proxyURL(captureID).standardizedFileURL else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try await requireOwner(recipe.businessTarget)
        let snapshot = try stampSnapshot(recipe, root: root)
        let proxy = try Data(contentsOf: proxyURL, options: .mappedIfSafe)
        guard let image = UIImage(data: proxy), let aspect = PhotoAspect(rawValue: recipe.aspect),
              let crop = aspect.crop(in: CGSize(width: image.size.width * image.scale,
                                               height: image.size.height * image.scale)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let preview: Data
        if FileManager.default.fileExists(atPath: journal.previewURL(captureID).path) {
            preview = try Data(contentsOf: journal.previewURL(captureID), options: .mappedIfSafe)
        } else {
            preview = try await makeRendered(proxy, recipe: recipe, snapshot: snapshot)
            try validateRendered(preview, crop: crop)
            try journal.storePreview(captureID, bytes: preview)
        }
        try validateRendered(preview, crop: crop)
        try await requireOwner(recipe.businessTarget)
        try PhotoProfileIndex.registerReviewed(captureID: captureID, profile: recipe.profile,
            captureDate: recipe.capturedAt, root: root, location: snapshot?.location)
        let file = try CloudArchiveJournal(root: root).serializeCleanup {
            try DeferredPhotoLocalStore(root: root).publishPreview(id: captureID, rendered: preview)
        }
        await announce(file: file, sessionID: recipe.sessionID)
    }

    func deliver(captureID: UUID, recipe bytes: Data, finalURL: URL, assetID: String) async throws {
        let journal = DeferredPhotoJournal(root: root)
        let entry = try journal.read(captureID)
        let recipe = try DeferredPhotoRecipe.decodeValidated(bytes)
        guard entry.phase == .ready, entry.recipe == bytes, entry.id == recipe.id,
              entry.capturedAt == recipe.capturedAt, entry.assetIdentifier == assetID,
              finalURL.standardizedFileURL == journal.finalURL(captureID).standardizedFileURL else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try await requireOwner(recipe.businessTarget)
        let snapshot = try stampSnapshot(recipe, root: root)
        let final = try Data(contentsOf: finalURL, options: .mappedIfSafe)
        guard SHA256.hash(data: final).map({ String(format: "%02x", $0) }).joined() == entry.finalSHA256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let source = CGImageSourceCreateWithData(final as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let typeID = CGImageSourceGetType(source) as String?,
              let type = UTType(typeID), type.conforms(to: .image),
              let originalExtension = type.preferredFilenameExtension?.lowercased(),
              let originalImage = UIImage(data: final),
              let aspect = PhotoAspect(rawValue: recipe.aspect),
              let style = MomentraPhotoStyle(rawValue: recipe.style) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let size = CGSize(width: originalImage.size.width * originalImage.scale,
                          height: originalImage.size.height * originalImage.scale)
        guard let crop = aspect.crop(in: size) else { throw CocoaError(.fileReadCorruptFile) }
        let adjustments = PhotoStyleAdjustments(tone: recipe.tone, color: recipe.color, palette: recipe.palette)
        let rendered: Data
        if FileManager.default.fileExists(atPath: journal.renderedURL(captureID).path) {
            rendered = try Data(contentsOf: journal.renderedURL(captureID), options: .mappedIfSafe)
        } else {
            let result = try await makeRendered(final, recipe: recipe, snapshot: snapshot)
            try validateRendered(result, crop: crop)
            try journal.storeRendered(captureID, bytes: result)
            rendered = result
        }
        try validateRendered(rendered, crop: crop)
        try await requireOwner(recipe.businessTarget)
        try PhotoProfileIndex.registerReviewed(captureID: captureID, profile: recipe.profile,
            captureDate: recipe.capturedAt, root: root, location: snapshot?.location)
        let cloud = CloudArchiveJournal(root: root)
        let preview = try? Data(contentsOf: journal.previewURL(captureID), options: .mappedIfSafe)
        let published = try cloud.serializeCleanup {
            try DeferredPhotoLocalStore(root: root).publish(id: captureID, final: final,
                originalExtension: originalExtension, rendered: rendered, replacingPreview: preview)
        }
        try journal.markFinalPublished(captureID)
        await announce(file: published.processed, sessionID: recipe.sessionID)
        if let plan = recipe.archivePlan, !plan.deliveries.isEmpty {
            try cloud.enqueue(id: captureID, date: recipe.capturedAt, originalExtension: originalExtension,
                              plan: plan, profile: recipe.profile)
            let existing = try cloud.read(captureID)
            guard existing.plan.organizationDedup == plan.organizationDedup else { throw CocoaError(.fileWriteFileExists) }
            try cloud.markReady(id: captureID)
        }
        if let target = recipe.businessTarget {
            try await requireOwner(target)
            let business = BusinessArchiveJournal(root: root)
            try business.enqueue(id: captureID, date: recipe.capturedAt, originalExtension: originalExtension,
                                 source: published.original, target: target, profile: recipe.profile)
            try business.markReady(id: captureID, stampedSource: published.processed)
        }
        await MainActor.run {
            NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
            CloudBackgroundScheduler.scheduleIfNeeded()
            NotificationCenter.default.post(name: .momentraCloudCaptureStaged, object: nil)
        }
        if recipe.saveToPhotos {
            let needsEdit = snapshot != nil || style.requiresRendering(adjustments: adjustments)
            if needsEdit {
                try await PhotoKitDeferredEditor(journal: journal).apply(captureID: captureID, assetID: assetID, rendered: rendered)
            }
            try await requireOwner(recipe.businessTarget)
            try PhotoProfileIndex.bindLocalReviewed(captureID: captureID, assetID: assetID,
                profile: recipe.profile, captureDate: recipe.capturedAt, root: root)
        }
    }

    func finalize(captureID: UUID, recipe bytes: Data, journal: DeferredPhotoJournal) async throws {
        let recipe = try DeferredPhotoRecipe.decodeValidated(bytes)
        guard recipe.id == captureID, journal.root.standardizedFileURL == root.standardizedFileURL else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try await requireOwner(recipe.businessTarget)
        let originals = root.appendingPathComponent("Originals", isDirectory: true)
        let processed = root.appendingPathComponent("Processed", isDirectory: true)
            .appendingPathComponent(captureID.uuidString + ".jpg")
        let candidates = (try? FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil))?
            .filter { $0.lastPathComponent.hasPrefix(captureID.uuidString + ".") } ?? []
        var pruned = false
        try CloudArchiveJournal(root: root).serializeCleanup {
            try journal.markDelivered(captureID)
            if candidates.count == 1 {
                do {
                    try journal.pruneDeliveredDuplicates(captureID, original: candidates[0], processed: processed)
                    pruned = true
                } catch { /* Keep journal copies when either published file differs. */ }
            }
        }
        if pruned, let expected = recipe.stampSnapshotHash {
            let snapshot = BusinessVideoRecipe.url(root: root, id: captureID)
            if (try? CloudFileFingerprint.read(snapshot, maximumBytes: 52_000_000).sha256) == expected {
                try? FileManager.default.removeItem(at: snapshot)
            }
        }
    }

    private func announce(file: URL, sessionID: UUID?) async {
        await MainActor.run {
            NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
            NotificationCenter.default.post(name: .momentraDeferredPhotoAvailable,
                object: DeferredPhotoAvailable(file: file, sessionID: sessionID))
        }
    }

    private func makeRendered(_ bytes: Data, recipe: DeferredPhotoRecipe, snapshot: StampSnapshot?) async throws -> Data {
        guard let aspect = PhotoAspect(rawValue: recipe.aspect),
              let style = MomentraPhotoStyle(rawValue: recipe.style) else { throw CocoaError(.fileReadCorruptFile) }
        let map: UIImage?
        let address: String?
        if let snapshot {
            map = await withCheckedContinuation { continuation in
                StampMap.load(snapshot: snapshot, queue: enrichmentQueue) { continuation.resume(returning: $0) }
            }
            address = await withCheckedContinuation { continuation in
                StampAddress.load(snapshot: snapshot, queue: enrichmentQueue) { continuation.resume(returning: $0) }
            }
        } else { map = nil; address = nil }
        try Task.checkCancellation()
        try await requireOwner(recipe.businessTarget)
        let adjustments = PhotoStyleAdjustments(tone: recipe.tone, color: recipe.color, palette: recipe.palette)
        guard let result = autoreleasepool(invoking: {
            StampRenderer.render(bytes, aspect: aspect, snapshot: snapshot, map: map, address: address,
                                 style: style, adjustments: adjustments)
        }) else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    private func requireOwner(_ target: BusinessCaptureTarget?) async throws {
        guard let target else { return }
        let matches = await MainActor.run {
            BusinessIdentity.shared.emailVerified && BusinessIdentity.shared.userID == target.userID
        }
        guard matches else { throw BusinessAPIClient.Failure.unauthorized }
    }

    private func stampSnapshot(_ recipe: DeferredPhotoRecipe, root: URL) throws -> StampSnapshot? {
        guard let expected = recipe.stampSnapshotHash else { return nil }
        let url = BusinessVideoRecipe.url(root: root, id: recipe.id)
        guard try CloudFileFingerprint.read(url, maximumBytes: 52_000_000).sha256 == expected else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let snapshot = try BusinessVideoRecipe.read(root: root, id: recipe.id).snapshot()
        guard snapshot.capturedAt == recipe.capturedAt else { throw CocoaError(.fileReadCorruptFile) }
        return snapshot
    }

    private func validateRendered(_ bytes: Data, crop: CGRect) throws {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let type = CGImageSourceGetType(source) as String?, UTType(type)?.conforms(to: .jpeg) == true,
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = metadata[kCGImagePropertyPixelWidth as String] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight as String] as? Int,
              width == Int(crop.width), height == Int(crop.height),
              ((metadata[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1) == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}
