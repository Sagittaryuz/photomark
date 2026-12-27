import Foundation
import Photos
import UIKit

/// Updates only the exact asset created for this capture. Photos remains in
/// charge of its native confirmation and keeps the unadjusted original.
struct PhotoKitDeferredEditor {
    enum Failure: Error { case unavailable, conflictingEdit, uncertain, rejected }

    let journal: DeferredPhotoJournal

    func apply(captureID: UUID, assetID: String, rendered: Data) async throws {
        guard !rendered.isEmpty, let asset = asset(assetID), asset.canPerform(.content) else { throw Failure.unavailable }
        let input = try await editingInput(asset, captureID: captureID)
        let adjustment = input.adjustmentData
        let decision = DeferredPhotoEditPolicy.decision(hasAdjustments: asset.hasAdjustments,
            identifier: adjustment?.formatIdentifier, version: adjustment?.formatVersion,
            data: adjustment?.data, captureID: captureID)
        switch decision {
        case .alreadyApplied:
            let phase = try journal.read(captureID).libraryEdit
            if phase == nil { _ = try journal.beginLibraryEdit(captureID) }
            try journal.confirmLibraryEdit(captureID)
            return
        case .conflict: throw Failure.conflictingEdit
        case .apply: break
        }
        guard await MainActor.run(body: { UIApplication.shared.applicationState == .active }),
              let current = self.asset(assetID), current.modificationDate == asset.modificationDate,
              !current.hasAdjustments else { throw Failure.unavailable }
        // Never launch another Photos transaction if its previous result is
        // uncertain. A later pass can recognize our adjustment above.
        guard try journal.beginLibraryEdit(captureID) else {
            if try journal.read(captureID).libraryEdit == .rejected { throw Failure.rejected }
            throw Failure.uncertain
        }
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PHAdjustmentData(formatIdentifier: DeferredPhotoEditPolicy.identifier,
                                                 formatVersion: "1", data: Data(captureID.uuidString.utf8))
        do { try rendered.write(to: output.renderedContentURL, options: .atomic) }
        catch {
            try journal.recordLibraryEditFailure(captureID)
            throw error
        }
        do {
            try await commit(output, asset: current)
            try journal.confirmLibraryEdit(captureID)
        } catch Failure.rejected {
            try journal.recordLibraryEditRejection(captureID)
            throw Failure.rejected
        } catch {
            // An interrupted change may still commit. Keep its reservation.
            throw error
        }
    }

    private func asset(_ id: String) -> PHAsset? {
        guard !id.isEmpty, id.utf8.count <= 1024 else { return nil }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private func editingInput(_ asset: PHAsset, captureID: UUID) async throws -> PHContentEditingInput {
        try await withCheckedThrowingContinuation { continuation in
            let once = DeferredPhotoOnce()
            let options = PHContentEditingInputRequestOptions()
            options.isNetworkAccessAllowed = true
            options.canHandleAdjustmentData = { adjustment in
                adjustment.formatIdentifier == DeferredPhotoEditPolicy.identifier && adjustment.formatVersion == "1" &&
                    adjustment.data == Data(captureID.uuidString.utf8)
            }
            let request = asset.requestContentEditingInput(with: options) { input, _ in
                once.run {
                    if let input { continuation.resume(returning: input) }
                    else { continuation.resume(throwing: Failure.unavailable) }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120) {
                if once.run({ continuation.resume(throwing: Failure.uncertain) }) {
                    asset.cancelContentEditingInputRequest(request)
                }
            }
        }
    }

    private func commit(_ output: PHContentEditingOutput, asset: PHAsset) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = DeferredPhotoOnce()
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest(for: asset).contentEditingOutput = output
            }) { success, _ in
                once.run {
                    if success { continuation.resume(returning: ()) }
                    else { continuation.resume(throwing: Failure.rejected) }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120) {
                once.run { continuation.resume(throwing: Failure.uncertain) }
            }
        }
    }
}
