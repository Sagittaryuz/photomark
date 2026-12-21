#if DEBUG
import SwiftUI
import UIKit

/// An isolated synthetic capture; never inspects the device photo library.
@MainActor
struct LockedCaptureReviewFixture: View {
    private let profiles: StampProfilesStore
    private let root: URL

    init() {
        let suite = "photomark.ui.locked-review." + UUID().uuidString
        profiles = StampProfilesStore(defaults: UserDefaults(suiteName: suite)!)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            for name in ["Originals", "Processed"] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let picture = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 160), format: format).image { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
            }
            guard let data = picture.jpegData(compressionQuality: 0.9) else { return }
            let id = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
            let original = LockedCaptureReviewStore.originalURL(id, root: root)
            let processed = LockedCaptureReviewStore.processedURL(id, root: root)
            try data.write(to: original)
            try data.write(to: processed)
            let metadata = LockedCaptureMetadata(captureID: id, capturedAt: date, profileID: nil, profileName: nil,
                cloudOwnerHash: nil, profileReviewRequired: true, captureAspect: "4:3")
            try LockedCaptureReviewStore.record(metadata, original: CloudFileFingerprint.read(original),
                                                processed: CloudFileFingerprint.read(processed), root: root)
        } catch { /* The fixture shows a clear empty or error state on failure. */ }
    }

    var body: some View {
        NavigationStack { LockedCaptureReviewList(profiles: profiles, keepsOriginal: true, rootOverride: root) }
            .preferredColorScheme(.dark)
    }
}
#endif
