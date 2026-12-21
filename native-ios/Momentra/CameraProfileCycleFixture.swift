#if DEBUG
import SwiftUI

/// A private, synthetic profile store for exercising the real camera control.
@MainActor
struct CameraProfileCycleFixture: View {
    private let profiles: StampProfilesStore

    init() {
        let suite = "photomark.ui.profile-cycle." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let store = StampProfilesStore(defaults: defaults)
        _ = store.create(named: "Teste A")
        _ = store.create(named: "Teste B")
        store.select(.init(id: store.personalID, scope: .local))
        profiles = store
        if ProcessInfo.processInfo.arguments.contains("--test-locked-video-route") {
            LockedCameraGalleryRouter.shared.videoPending = true
        }
        if ProcessInfo.processInfo.arguments.contains("--test-locked-settings-route") {
            LockedCameraGalleryRouter.shared.settingsPending = true
        }
    }

    var body: some View {
        CameraScreen(testProfiles: profiles)
    }
}
#endif
