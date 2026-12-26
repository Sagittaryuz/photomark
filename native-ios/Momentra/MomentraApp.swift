import SwiftUI
import GoogleSignIn
import LockedCameraCapture

@MainActor final class LockedCameraGalleryRouter: ObservableObject {
    static let shared = LockedCameraGalleryRouter()
    @Published var pending = false
    @Published var cameraPending = false
    @Published var videoPending = false
    @Published var settingsPending = false
}

@main
struct MomentraApp: App {
    @UIApplicationDelegateAdaptor(MomentraAppDelegate.self) private var appDelegate
    @StateObject private var invitations = BusinessInvitationRouter.shared
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--test-profile-cycle") {
                CameraProfileCycleFixture()
            } else if ProcessInfo.processInfo.arguments.contains("--test-locked-review") {
                LockedCaptureReviewFixture()
            } else if ProcessInfo.processInfo.arguments.contains("--test-map-today-history") {
                GalleryMapOverlapFixture(usesToday: true)
            } else if ProcessInfo.processInfo.arguments.contains("--test-map-overlap") {
                GalleryMapOverlapFixture()
            } else if ProcessInfo.processInfo.arguments.contains("--test-style-preview") {
                CameraStylePreviewFixture()
            } else if ProcessInfo.processInfo.arguments.contains("--test-stamp-editor-layout") {
                StampEditorLayoutFixture()
            } else if ProcessInfo.processInfo.arguments.contains("--test-photo-info-ptbr") {
                PhotoInformationLocalizationFixture()
            } else {
                applicationContent
            }
            #else
            applicationContent
            #endif
        }
    }

    private var applicationContent: some View {
            AppWelcomeGate().task {
                BusinessIdentity.shared.start()
                if #available(iOS 18.0, *) { await LockedCaptureImporter.watch() }
            }.modifier(LockedCameraReturnHandler())
            .sheet(item: $invitations.pending) { BusinessInvitationView(invitation: $0) }
            .onOpenURL { url in
                if BusinessGoogleOAuth.shared.handle(url) {
                    return
                } else if invitations.handle(url) {
                    return
                } else if url.scheme == "momentra" {
                    Task { await DirectUpdateAccess.shared.activate(url) }
                } else if NativeGoogleAuth.configured { _ = GIDSignIn.sharedInstance.handle(url) }
            }
            .environment(\.locale, PhotomarkLocalization.locale)
    }
}

private struct LockedCameraReturnHandler: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onContinueUserActivity(NSUserActivityTypeLockedCameraCapture) { activity in
                if LockedCameraLaunchRoute.opensGallery(activity.userInfo) {
                    LockedCameraGalleryRouter.shared.pending = true
                } else if LockedCameraLaunchRoute.opensVideo(activity.userInfo) {
                    LockedCameraGalleryRouter.shared.videoPending = true
                } else if LockedCameraLaunchRoute.opensSettings(activity.userInfo) {
                    LockedCameraGalleryRouter.shared.settingsPending = true
                } else {
                    LockedCameraGalleryRouter.shared.cameraPending = true
                }
            }
        } else { content }
    }
}
