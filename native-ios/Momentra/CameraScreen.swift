import SwiftUI
import AVFoundation
import AVKit
import MapKit
import UniformTypeIdentifiers
import PhotosUI
import ImageIO
import CoreMotion

/// Keeps the stamp upright relative to the phone, even when interface rotation is locked.
enum StampOrientation {
    static func deviceOrientation(gravityX: Double, gravityY: Double) -> UIDeviceOrientation? {
        guard gravityX.isFinite, gravityY.isFinite, hypot(gravityX, gravityY) >= 0.22 else { return nil }
        if abs(gravityX) > abs(gravityY) * 1.15 {
            return gravityX < 0 ? .landscapeLeft : .landscapeRight
        }
        if abs(gravityY) > abs(gravityX) * 1.15 {
            return gravityY < 0 ? .portrait : .portraitUpsideDown
        }
        return nil
    }
    static func angle(device: UIDeviceOrientation, interface: UIInterfaceOrientation) -> Double {
        let deviceAngle: Double
        switch device {
        case .portrait: deviceAngle = 0
        case .portraitUpsideDown: deviceAngle = 180
        case .landscapeLeft: deviceAngle = 90
        case .landscapeRight: deviceAngle = -90
        default: return 0
        }
        let interfaceAngle: Double
        switch interface {
        case .portraitUpsideDown: interfaceAngle = 180
        case .landscapeRight: interfaceAngle = 90
        case .landscapeLeft: interfaceAngle = -90
        default: interfaceAngle = 0
        }
        var result = deviceAngle - interfaceAngle
        if result > 180 { result -= 360 }
        if result < -180 { result += 360 }
        return result
    }
}

@MainActor
private final class StampMotionOrientation: ObservableObject {
    @Published private(set) var orientation: UIDeviceOrientation = .portrait
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.1
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity,
                  let next = StampOrientation.deviceOrientation(gravityX: gravity.x, gravityY: gravity.y) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.orientation != next else { return }
                self.orientation = next
            }
        }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

private struct StampOrientationContainer<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let deviceOrientation: UIDeviceOrientation
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            let angle = StampOrientation.angle(device: deviceOrientation, interface: .portrait)
            let swap = abs(angle) == 90
            content()
                .frame(width: swap ? geometry.size.height : geometry.size.width,
                       height: swap ? geometry.size.width : geometry.size.height)
                .rotationEffect(.degrees(angle))
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: angle)
        }
    }
}

struct CameraScreen: View {
    @ObservedObject private var lockedCameraGallery = LockedCameraGalleryRouter.shared
    private enum CaptureMode: String, CaseIterable { case photo = "FOTO", video = "VÍDEO" }
    @StateObject private var camera = CameraService()
    @StateObject private var stampMotion = StampMotionOrientation()
    @StateObject private var location = LocationService()
    @StateObject private var addressPreview = AddressPreviewService()
    @StateObject private var pressure = PressureService()
    @StateObject private var weather = ForecastService()
    @StateObject private var updates = UpdateService()
    @StateObject private var directUpdate = DirectUpdateAccess.shared
    @StateObject private var stampProfiles: StampProfilesStore
    @ObservedObject private var profileLocations = ProfileLocationRules.shared
    @State private var locationProfile: StampProfile?
    @State private var locationProfileScope: StampProfilesStore.Scope = .local
    @State private var showingCameraProfiles = false
    @State private var creatingProfileFromCamera = false
    @State private var pendingProfileCreation = false
    @State private var pendingLocationScopeRepair = false
    @State private var showingLocationScopeRepair = false
    @State private var profileLocationReady = false
    @State private var profileSessionStarted = false
    @ObservedObject private var businessIdentity = BusinessIdentity.shared
    @State private var sharedPhotoRequest: SharedPhotoIntake.Request?
    @State private var advanceSharedPhoto = false
    @State private var settingsOrganizations: [BusinessAPIClient.OrganizationSummary]?
    @AppStorage("native.camera.photoStyle") private var photoStyle = MomentraPhotoStyle.natural.rawValue
    @AppStorage("native.camera.styleTone") private var styleTone = 0.0
    @AppStorage("native.camera.styleColor") private var styleColor = 0.0
    @AppStorage("native.camera.stylePalette") private var stylePalette = 100.0
    @AppStorage("native.camera.mirrorFrontPhoto") private var mirrorFrontPhoto = false
    @AppStorage("native.camera.grid") private var showGrid = false
    @AppStorage("native.camera.scanQR") private var scanQR = true
    @AppStorage("native.camera.scanText") private var scanText = true
    @AppStorage("native.gps.enabled") private var gpsEnabled = false
    @AppStorage("native.stamp.enabled") private var stampEnabled = true
    @AppStorage("native.map.enabled") private var mapEnabled = false
    @AppStorage("native.address.enabled") private var addressEnabled = true
    @AppStorage("native.address.autoPreviewMigrated") private var addressPreviewMigrated = false
    @AppStorage("native.pressure.enabled") private var pressureEnabled = false
    @StateObject private var archiveAccounts = CloudArchiveAccounts.shared
    @StateObject private var cloudNetwork = CloudNetworkMonitor()
    @AppStorage("native.archive.keepLocal") private var keepArchiveLocal = true
    @AppStorage("native.archive.keepOriginal") private var keepArchiveOriginal = true
    @State private var archiveStatus = CloudArchiveDelivery.Summary()
    @State private var businessArchiveStatus = BusinessArchiveDelivery.Summary()
    @State private var archiveNotice: String?
    @State private var archivePolicyNotice: String?
    @State private var archiveConnectionError: String?
    @State private var connectingArchive = false
    @State private var pendingArchivePolicy: CloudDeliveryPlan?
    @State private var captureContextTask: Task<Bool, Never>?
    @State private var lastCloudAttempt = Date.distantPast
    @State private var cloudPass: Task<Void, Never>?
    @State private var cloudBackgroundTime: UIBackgroundTaskIdentifier = .invalid
    @AppStorage("native.stamp.size") private var stampSize = "regular"
    @AppStorage("native.stamp.position") private var stampPosition = "bottom"
    @AppStorage("native.stamp.horizontal") private var stampHorizontal = "auto"
    @AppStorage("native.stamp.dateFormat") private var dateFormat = "numeric"
    @AppStorage("native.stamp.font") private var stampFont = "system"
    @AppStorage("native.logo.corner") private var logoCorner = "auto"
    @AppStorage("native.map.scale") private var mapScale = "medium"
    @AppStorage("native.map.corner") private var mapCorner = "auto"
    @AppStorage("native.photo.aspect") private var photoAspect = PhotoAspect.standard.rawValue
    @AppStorage("native.profile") private var profile = "HAMOA"
    @AppStorage("native.profile.hamoa.title") private var hamoaTitle = "HAMOA"
    @AppStorage("native.profile.hamoa.note") private var hamoaNote = ""
    @AppStorage("native.profile.piresco.title") private var pirescoTitle = "PIRESCO ENGENHARIA"
    @AppStorage("native.profile.piresco.note") private var pirescoNote = ""
    @AppStorage("native.profile.pessoal.title") private var pessoalTitle = "PHOTOMARK"
    @AppStorage("native.profile.pessoal.note") private var pessoalNote = ""
    @AppStorage("native.profile.hamoa.logo") private var hamoaLogo = ""
    @AppStorage("native.profile.piresco.logo") private var pirescoLogo = ""
    @AppStorage("native.profile.pessoal.logo") private var pessoalLogo = ""
    @State private var showAspectPanel = false
    @State private var flashNotice: String?
    @State private var flashNoticeTask: Task<Void, Never>?
    @State private var selectedRecognizedText: RecognizedTextSelection?
    @State private var showSettings = false
    @State private var stampEditorDetent: PresentationDetent = .large
    @State private var stampEditorSection: StampLayoutEditor.Element?
    @State private var showOrganizationReadOnly = false
    @State private var businessCaptureNotice: String?
    @State private var showUpdateMessage = false
    @State private var showSupportPanel = false
    @State private var showOriginals = false
    @State private var showMap = false
    @State private var showCameraOptions = false
    @State private var openMapAfterOptions = false
    @State private var cameraOptionsDetent: PresentationDetent = .medium
    @State private var showingStyleEditor = false
    @State private var mapLocation: CLLocation?
    @State private var showSettingsImport = false
    @State private var importMessage: String?
    @State private var mode: CaptureMode = .photo
    @State private var modeTransitionBlur = false
    @State private var modeTransitionTask: Task<Void, Never>?
    @State private var lastZoomHaptic = 0.0
    @State private var timerSeconds = 0
    @State private var countdown = 0
    @State private var countdownTask: Task<Void, Never>?
    @State private var logo: UIImage?
    @State private var extraLogos: [UIImage?] = []
    @State private var loadedLogoNames: [String] = []
    @State private var galleryThumbnail: CameraService.CapturePreview?
    @State private var sessionCaptures: [CameraService.CapturePreview] = []
    @State private var sessionCaptureCount = 0
    @State private var sessionCaptureFiles: [URL] = []
    @State private var captureSessionID = UUID()
    @State private var sessionStartedCount = 0
    @State private var cameraShareTask: Task<Void, Never>?
    @State private var cameraShareProgress: GalleryShareProgress?
    @State private var cameraShare: GalleryShareReview?
    @State private var cameraShareFailed = false
    @State private var galleryThumbnailRevision = UUID()
    @State private var galleryThumbnailFrame: CGRect = .zero
    @GestureState(resetTransaction: Transaction(animation: .interactiveSpring(response: 0.30, dampingFraction: 1)))
    private var gallerySwipeProgress: CGFloat = 0
    @State private var galleryEntryProgress: CGFloat = 0
    @State private var wordmarkBottom: CGFloat = 0
    @State private var shutterTop: CGFloat = 0
    @State private var shutterCenterX: CGFloat?
    @State private var photoFlight: PhotoFlight?
    @State private var photoLanded = false
    @State private var shutterOpacity = 0.0
    @State private var stampDeviceOrientation: UIDeviceOrientation = .portrait
    @State private var shutterFeedbackTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct PhotoFlight: Identifiable {
        let id = UUID()
        let capture: CameraService.CapturePreview
    }
    @State private var pinchZoom: PreviewPinchZoom?
    @State private var showingZoomDial = false
    @State private var zoomDismissTask: Task<Void, Never>?
    @State private var zoomDrag: ContinuousCameraZoom?
    @State private var zoomMotionTask: Task<Void, Never>?
    @GestureState private var zoomTouchActive = false
    @State private var suppressZoomPresetTap = false
    @State private var quickRecording = false
    @State private var quickRecordingLocked = false
    @State private var quickZoomStart: CGFloat = 1
    @State private var quickReleasePending = false
    @State private var suppressQuickPhoto = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var launchMarkID = UUID()
    @State private var showLaunchMark = true
    @State private var launchProfile = CameraStartupProfileState.waiting
    @State private var launchMinimumElapsed = false

    init() {
        _stampProfiles = StateObject(wrappedValue: StampProfilesStore())
    }

    #if DEBUG
    init(testProfiles: StampProfilesStore) {
        _stampProfiles = StateObject(wrappedValue: testProfiles)
    }
    #endif
    private var waitingForLaunchProfile: Bool {
        launchProfile == .waiting
    }

    private var automaticCameraProfile: Bool {
        launchProfile == .resolved && profileLocationReady && profileLocations.isAutomaticallySelected(stampProfiles.selectedReference)
    }

    private var displaysLaunchMark: Bool {
        showLaunchMark && scenePhase == .active && !showOriginals
    }

    private var activeStampEnabled: Bool { stampEnabled && !stampProfiles.isPersonalSelected }

    private var photoStyleActive: Bool {
        let style = MomentraPhotoStyle(rawValue: photoStyle) ?? .natural
        return style.requiresRendering(adjustments: PhotoStyleAdjustments(tone: styleTone, color: styleColor, palette: stylePalette))
    }

    private var cameraOptionsActive: Bool {
        camera.flashMode != .off || timerSeconds > 0 || photoAspect != PhotoAspect.standard.rawValue ||
        photoStyleActive || showGrid || (mode != .video && mirrorFrontPhoto)
    }

    private func selectCameraProfile(_ reference: StampProfilesStore.Reference) {
        let collisions = Set(stampProfiles.profiles.map(\.id)).intersection(stampProfiles.organizationProfiles.map(\.id))
        profileLocations.manualSelection(preservingUnscopedIn: collisions)
        stampProfiles.select(reference)
        profileLocationReady = true
    }

    private func openCameraProfileMenu() {
        guard !camera.isRecording, !camera.isFinishingRecording, !camera.isCapturing, countdown == 0 else { return }
        FotomarcoHaptics.play(.profileMenu)
        showingCameraProfiles = true
    }

    private var cameraProfilesMenu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if waitingForLaunchProfile || automaticCameraProfile {
                    Label(waitingForLaunchProfile ? "Aguardando confirmação da localização" : "Selecionado pela localização",
                          systemImage: waitingForLaunchProfile ? "location.slash" : "location.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
                Text("Espaço pessoal").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.top, 6)
                ForEach(stampProfiles.profiles) { profile in
                    cameraProfileRow(profile, organization: false)
                }
                if !stampProfiles.organizationProfiles.isEmpty {
                    Divider()
                    Text("Organizações").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.top, 6)
                    ForEach(stampProfiles.organizationProfiles) { profile in
                        cameraProfileRow(profile, organization: true)
                    }
                }
                Divider()
                Button {
                    pendingProfileCreation = true
                    showingCameraProfiles = false
                } label: {
                    Label("Criar perfil", systemImage: "plus.circle")
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button {
                    showingCameraProfiles = false
                    FotomarcoHaptics.play(.buttons)
                    let collisions = Set(stampProfiles.profiles.map(\.id)).intersection(stampProfiles.organizationProfiles.map(\.id))
                    if !profileLocations.unresolvedScopes(in: collisions).isEmpty {
                        pendingLocationScopeRepair = true
                    } else {
                        locationProfileScope = stampProfiles.selectedScope
                        locationProfile = stampProfiles.selected
                    }
                } label: {
                    Label("Ativação por localização", systemImage: "location.circle")
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("camera.profile.location")
                if stampProfiles.hasAmbiguousID(stampProfiles.selectedID) {
                    Text("Confira as origens das regras para evitar que o perfil errado seja usado.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
                }
            }
            .padding(8)
        }
        .frame(width: 250, height: min(340, CGFloat(stampProfiles.availableProfiles.count + 2) * 48 +
                                       (stampProfiles.organizationProfiles.isEmpty ? 52 : 78)))
    }

    private func cameraProfileRow(_ profile: StampProfile, organization: Bool) -> some View {
        let reference = StampProfilesStore.Reference(id: profile.id, scope: organization ? .organization : .local)
        let isSelected = reference == stampProfiles.selectedReference
        return Button {
            selectCameraProfile(reference)
            showingCameraProfiles = false
        } label: {
            HStack {
                if organization { Image(systemName: "building.2.fill") }
                Text(profile.name.isEmpty ? "Sem nome" : profile.name)
                Spacer(minLength: 8)
                if isSelected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func cameraOptionLabel(_ title: String, symbol: String, active: Bool = false, showActiveRing: Bool = false) -> some View {
        CameraOptionLabel(title: title, symbol: symbol, active: active, showActiveRing: showActiveRing)
    }

    private var cameraOptionsTray: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    Button { showCameraOptions = false } label: {
                        Text("Fechar")
                            .font(PhotomarkControlMetrics.headerActionFont)
                            .padding(.horizontal, 14)
                            .frame(minHeight: PhotomarkControlMetrics.controlHeight)
                            .modifier(GalleryControlSurface(rounded: true))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 20) {
                    Button { FotomarcoHaptics.play(.buttons); cycleFlash() } label: {
                        cameraOptionLabel("Flash", symbol: camera.flashMode == .off ? "bolt.slash.fill" : "bolt.fill", active: camera.flashMode != .off)
                    }.disabled(mode == .video || !camera.hasFlash || camera.isCapturing || camera.isSwitching || countdown > 0)
                    Menu {
                        Button("Desligado") { FotomarcoHaptics.play(.buttons); timerSeconds = 0 }
                        Button("3 segundos") { FotomarcoHaptics.play(.buttons); timerSeconds = 3 }
                        Button("10 segundos") { FotomarcoHaptics.play(.buttons); timerSeconds = 10 }
                    } label: { cameraOptionLabel("Timer", symbol: "timer", active: timerSeconds > 0) }
                    .disabled(mode == .video || countdown > 0 || camera.isCapturing || camera.isSwitching)
                    Menu {
                        ForEach(PhotoAspect.allCases, id: \.rawValue) { aspect in
                            Button(aspect.rawValue) { FotomarcoHaptics.play(.buttons); photoAspect = aspect.rawValue }
                        }
                    } label: { cameraOptionLabel("Proporção", symbol: "aspectratio", active: photoAspect != PhotoAspect.standard.rawValue) }
                    .disabled(mode == .video || countdown > 0 || camera.isCapturing || camera.isSwitching)
                    NavigationLink {
                        CameraPhotoStylesView(selected: $photoStyle, tone: $styleTone, color: $styleColor, palette: $stylePalette)
                            .onAppear { showingStyleEditor = true; cameraOptionsDetent = PhotomarkControlMetrics.compactTray }
                            .onDisappear { showingStyleEditor = false; cameraOptionsDetent = .medium }
                    } label: { cameraOptionLabel("Estilos", symbol: "camera.filters", active: photoStyleActive, showActiveRing: true) }
                    .accessibilityIdentifier("camera.options.styles")
                    .accessibilityValue(photoStyleActive ? photoStyle : "Sem estilo ativo")
                    .disabled(mode == .video)
                    Button { FotomarcoHaptics.play(.buttons); showGrid.toggle() } label: {
                        cameraOptionLabel("Grade", symbol: "grid", active: showGrid)
                    }
                    .accessibilityIdentifier("camera.options.grid")
                    .accessibilityValue(showGrid ? "Ativada" : "Desativada")
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        mapLocation = makeSnapshot(at: Date()).location
                        openMapAfterOptions = true
                        showCameraOptions = false
                    } label: { cameraOptionLabel("Mapa", symbol: "map") }
                    .accessibilityIdentifier("camera.options.map")
                    if mode != .video {
                        Button { FotomarcoHaptics.play(.buttons); mirrorFrontPhoto.toggle() } label: {
                            cameraOptionLabel("Espelhar frontal", symbol: "arrow.left.and.right", active: mirrorFrontPhoto)
                        }
                        .accessibilityLabel("Espelhar câmera frontal")
                        .accessibilityValue(mirrorFrontPhoto ? "Ativado" : "Desativado")
                        .accessibilityIdentifier("camera.options.mirrorFront")
                        .disabled(camera.isCapturing || camera.isSwitching || countdown > 0)
                    }
                }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .background(Color.clear)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([PhotomarkControlMetrics.compactTray, .medium, .large], selection: $cameraOptionsDetent)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .presentationBackground {
            if #available(iOS 26, *) {
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 30))
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .presentationBackgroundInteraction(.enabled)
    }

    private var cameraHeader: some View {
        Group {
            if let start = camera.recordingStartedAt {
                TimelineView(.animation(minimumInterval: 0.25)) { _ in
                    let elapsed = CaptureMotion.elapsedSeconds(from: start, to: .now)
                    Text(CaptureMotion.timerLabel(seconds: elapsed))
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.red, in: Capsule())
                        .accessibilityLabel("Gravando, \(elapsed) segundos")
                }.padding(.top, 8)
            } else {
                normalCameraHeader
            }
        }
    }

    private var normalCameraHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { FotomarcoHaptics.play(.buttons); cycleFlash() } label: {
                    Image(systemName: camera.flashMode == .off ? "bolt.slash.fill" : camera.flashMode == .auto ? "bolt.badge.a" : "bolt.fill")
                        .font(.title2).foregroundStyle(camera.flashMode == .off ? Color.white : Color.yellow)
                        .frame(width: 44, height: 44)
                }
                .disabled(mode == .video || !camera.hasFlash || camera.isCapturing || camera.isSwitching || countdown > 0)
                .accessibilityLabel("Flash")
                .accessibilityValue(camera.flashMode == .off ? "Desativado" : camera.flashMode == .auto ? "Automático" : "Ativado")

                Menu {
                    Button("Desligado") { FotomarcoHaptics.play(.buttons); timerSeconds = 0 }
                    Button("3 segundos") { FotomarcoHaptics.play(.buttons); timerSeconds = 3 }
                    Button("10 segundos") { FotomarcoHaptics.play(.buttons); timerSeconds = 10 }
                } label: {
                    VStack(spacing: 0) {
                        Image(systemName: "timer").font(.title2)
                        if timerSeconds > 0 { Text("\(timerSeconds)s").font(.caption2) }
                    }.frame(width: 44, height: 44)
                }
                .disabled(mode == .video || countdown > 0 || camera.isCapturing || camera.isSwitching)
                .accessibilityLabel("Temporizador")

                Spacer(minLength: 4)
                Button {
                    FotomarcoHaptics.play(.buttons)
                    setSupportPanel(true)
                } label: {
                    PhotomarkCameraWordmark()
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.frame(in: .named("MomentraCamera")).maxY
                        } action: { wordmarkBottom = $0 }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre o painel de apoio ao aplicativo")
                Spacer(minLength: 4)

                Button {
                    FotomarcoHaptics.play(.buttons)
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { showAspectPanel.toggle() }
                } label: {
                    Text(photoAspect).font(.system(size: 17, weight: .semibold)).monospacedDigit().frame(width: 44, height: 44)
                }
                .disabled(mode == .video || countdown > 0 || camera.isCapturing || camera.isSwitching)
                .accessibilityLabel("Proporção da foto")
                .accessibilityValue(photoAspect)

                Button { FotomarcoHaptics.play(.buttons); showSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.title2)
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if updates.availableVersion != nil {
                                Circle().fill(.red).frame(width: 10, height: 10).padding(3)
                            }
                        }
                }
                .accessibilityLabel(updates.availableVersion == nil ? "Configurações" : "Configurações, atualização disponível")
                .disabled(camera.isRecording || camera.isFinishingRecording || countdown > 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)

            if let flashNotice {
                Text(flashNotice)
                    .font(.caption.weight(.medium)).foregroundStyle(.black)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(camera.flashMode == .off ? Color.white : Color.yellow, in: RoundedRectangle(cornerRadius: 6))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
            }
            if let version = updates.availableVersion {
                Button {
                    if directUpdate.ready { requestUpdate(version, fromBanner: true) }
                    else { FotomarcoHaptics.play(.buttons); showSettings = true }
                } label: {
                    Text(directUpdate.busy ? "Preparando atualização…" : "Atualização \(version) disponível")
                        .font(.caption.bold()).padding(.horizontal, 12).frame(minHeight: 44)
                        .modifier(GalleryControlSurface(rounded: true, tint: .white))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(directUpdate.busy || camera.isRecording || camera.isFinishingRecording || countdown > 0)
            }
        }
    }

    private var captureModePicker: some View {
        let available = !camera.isRecording && !camera.isFinishingRecording && !camera.isCapturing &&
            !camera.isSwitching && countdown == 0
        return SlidingCapsule(selectedRight: mode == .photo, canSelectLeft: available && camera.videoAvailable,
            canSelectRight: available, selectionChanged: { mode = $0 ? .photo : .video },
            height: 48) { proposedRight in
            HStack(spacing: 0) {
                ForEach(CaptureMode.allCases.reversed(), id: \.self) { value in
                    Button {
                        if mode == value { FotomarcoHaptics.play(.buttons) }
                        mode = value
                    } label: {
                        Text(value.rawValue).font(.subheadline.weight(.medium))
                            .foregroundStyle(proposedRight == (value == .photo) ? Color.white : Color.white.opacity(0.65))
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!available || (value == .video && !camera.videoAvailable))
                    .accessibilityAddTraits(mode == value ? .isSelected : [])
                }
            }
        }.frame(maxWidth: 220)
    }

    private var cameraContent: some View {
        GeometryReader { geometry in
            let controlsInset = max(28, geometry.size.width * 0.08)
            let profileControlWidth: CGFloat = 70
            let cameraProfileName = stampProfiles.selected.name.isEmpty ? "Sem nome" : stampProfiles.selected.name
            let previewFrame = (PhotoAspect(rawValue: photoAspect) ?? .standard)
                .previewFrame(in: geometry.size, top: wordmarkBottom, bottom: shutterTop)
            ZStack {
                Color.black.ignoresSafeArea().contentShape(Rectangle())
                    .onTapGesture { dismissZoomDial() }
                CameraPreview(session: camera.session, device: camera.activeDevice,
                              onCaptureRotation: camera.updateCaptureRotation, focus: camera.focus,
                              styledPreview: camera.styledPreview, style: MomentraPhotoStyle(rawValue: photoStyle) ?? .natural,
                              styleAdjustments: PhotoStyleAdjustments(tone: styleTone, color: styleColor, palette: stylePalette),
                              styleEnabled: mode == .photo && scenePhase == .active && !showSettings && !showOriginals && !showMap,
                              onStyledPreviewDemand: camera.setStyledPreviewEnabled,
                              onTap: dismissZoomDial, onPinch: updatePreviewPinch)
                    .frame(width: previewFrame.width, height: previewFrame.height)
                    .clipped().contentShape(Rectangle())
                    .overlay {
                        StampOrientationContainer(deviceOrientation: stampDeviceOrientation) {
                        ZStack {
                        if activeStampEnabled && profileCaptureAllowed && stampProfiles.selected.layout.template.hasFixedRenderer {
                            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                GeometryReader { geometry in
                                    let snapshot = makeSnapshot(at: timeline.date)
                                    if let image = StampRenderer.overlay(size: geometry.size, snapshot: snapshot, map: nil, address: snapshot.cachedAddress) {
                                        if snapshot.layout.template.usesMap && snapshot.mapEnabled && snapshot.location != nil {
                                            let mapBox = StampRenderer.visibleFixedMapRect(snapshot: snapshot, in: geometry.size)
                                            StampMapPreview(snapshot: snapshot, markerSize: max(5, min(mapBox.width, mapBox.height) * (snapshot.layout.template == .largeMap ? 0.09 : 0.12)), fillsFrame: snapshot.layout.template == .largeMap)
                                                .frame(width: mapBox.width, height: mapBox.height)
                                                .position(x: mapBox.midX, y: mapBox.midY)
                                        }
                                        Image(uiImage: image).resizable().frame(width: geometry.size.width, height: geometry.size.height).allowsHitTesting(false)
                                        let box = snapshot.layout.usesIndividualFixedPositions ? StampRenderer.fixedInformationRect(snapshot: snapshot, in: geometry.size) : StampRenderer.workReportRect(in: geometry.size)
                                        if !snapshot.layout.usesIndividualFixedPositions || snapshot.layout.showsInformation {
                                        Button { openStampEditor(.information) } label: { Color.clear.contentShape(Rectangle()) }
                                            .frame(width: box.width, height: box.height)
                                            .position(x: box.midX, y: box.midY)
                                            .accessibilityLabel("Personalizar carimbo")
                                        }
                                        ForEach(Array(StampRenderer.visibleFixedLogoRects(snapshot: snapshot, in: geometry.size).enumerated()), id: \.offset) { entry in
                                            let logoBox = entry.element
                                            Button { openStampEditor(.logo) } label: { Color.clear.contentShape(Rectangle()) }
                                                .frame(width: logoBox.width, height: logoBox.height)
                                                .position(x: logoBox.midX, y: logoBox.midY)
                                                .accessibilityLabel("Editar logotipo")
                                        }
                                        if snapshot.layout.template.usesMap && snapshot.layout.template != .largeMap && snapshot.mapEnabled && snapshot.location != nil {
                                            let mapBox = StampRenderer.visibleFixedMapRect(snapshot: snapshot, in: geometry.size)
                                            Button { openStampEditor(.map) } label: { Color.clear.contentShape(Rectangle()) }
                                                .frame(width: mapBox.width, height: mapBox.height)
                                                .position(x: mapBox.midX, y: mapBox.midY)
                                                .accessibilityLabel("Editar mapa")
                                        }
                                        if snapshot.layout.template == .largeMap && snapshot.mapEnabled && snapshot.location != nil {
                                            let mapBox = StampRenderer.visibleFixedMapRect(snapshot: snapshot, in: geometry.size)
                                            Button { openStampEditor(.map) } label: { Color.clear.contentShape(Rectangle()) }
                                                .frame(width: mapBox.width, height: mapBox.height * 0.64)
                                                .position(x: mapBox.midX, y: mapBox.minY + mapBox.height * 0.32)
                                                .accessibilityLabel("Editar mapa")
                                        }
                                        if snapshot.layout.showsLocationQR && snapshot.location != nil {
                                            let qrBox = StampLocationQR.rect(in: geometry.size, layout: snapshot.layout)
                                            Button { openStampEditor(.locationQR) } label: { Color.clear.contentShape(Rectangle()) }
                                                .frame(width: qrBox.width, height: qrBox.height)
                                                .position(x: qrBox.midX, y: qrBox.midY)
                                                .accessibilityLabel("Personalizar QR Code da localização")
                                        }
                                    }
                                }
                            }
                        } else if activeStampEnabled && profileCaptureAllowed && stampProfiles.selected.layout.mode == .separate {
                            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                SeparateLiveStamp(snapshot: makeSnapshot(at: timeline.date),
                                                  editMap: { openStampEditor(.map) },
                                                  editInformation: { openStampEditor(.information) },
                                                  editLogo: { openStampEditor(.logo) })
                            }
                        } else if activeStampEnabled && profileCaptureAllowed && stampProfiles.selected.layout.template == .original {
                            VStack(spacing: 0) {
                                if stampProfiles.selected.layout.position == "top" { liveStamp }
                                Spacer(minLength: 0)
                                if stampProfiles.selected.layout.position != "top" && !showingZoomDial { liveStamp }
                            }
                        }
                        if activeStampEnabled && profileCaptureAllowed && stampProfiles.selected.layout.template == .original && stampProfiles.selected.layout.showsLocationQR {
                            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                GeometryReader { proxy in
                                    let snapshot = makeSnapshot(at: timeline.date)
                                    if let coordinate = snapshot.location?.coordinate,
                                       let image = StampLocationQR.image(for: coordinate) {
                                        let box = StampLocationQR.rect(in: proxy.size, layout: snapshot.layout)
                                        Image(uiImage: image).interpolation(.none).resizable()
                                            .frame(width: box.width, height: box.height)
                                            .contentShape(Rectangle())
                                            .onTapGesture { openStampEditor(.locationQR) }
                                            .accessibilityLabel("Personalizar QR Code da localização")
                                            .position(x: box.midX, y: box.midY)
                                    }
                                }
                            }
                        }
                        }
                        }
                    }
                    .overlay {
                        Rectangle().fill(.ultraThinMaterial)
                            .environment(\.colorScheme, .dark)
                            .opacity(modeTransitionBlur ? 1 : Double(gallerySwipeProgress) * 0.45)
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .leading) {
                        Color.black.opacity(0.8)
                            .frame(width: previewFrame.width * gallerySwipeProgress)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 18)
                            .updating($gallerySwipeProgress) { gesture, state, _ in
                                guard galleryGestureEnabled, !reduceMotion else { state = 0; return }
                                state = CameraHorizontalSwipe.progress(gesture.translation,
                                    startX: gesture.startLocation.x, width: previewFrame.width)
                            }
                            .onEnded { gesture in
                                guard galleryGestureEnabled,
                                      CameraHorizontalSwipe.route(gesture.translation, startX: gesture.startLocation.x,
                                          width: previewFrame.width, predicted: gesture.predictedEndTranslation) == .openGallery
                                else { return }
                                FotomarcoHaptics.play(.gallery)
                                openGallery(entryProgress: reduceMotion ? 0 : CameraHorizontalSwipe.progress(
                                    gesture.translation, startX: gesture.startLocation.x, width: previewFrame.width))
                            }
                    )
                    .position(x: previewFrame.midX, y: previewFrame.midY)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: photoAspect)
                if showGrid {
                    CameraGrid().frame(width: previewFrame.width, height: previewFrame.height)
                        .position(x: previewFrame.midX, y: previewFrame.midY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if recognitionDemand.qr && !showingZoomDial && countdown == 0 {
                    LiveQROverlay(engine: camera.recognition, preview: previewFrame,
                                  shutterTop: shutterTop, hasZoom: !camera.zoomOptions.isEmpty)
                }
                VStack(spacing: 0) {
                    cameraHeader
                    if camera.processingPhotos > 0 && !camera.isRecording {
                        Text(camera.processingPhotos == 1 ? "Processando foto…" : "Processando \(camera.processingPhotos) fotos…")
                            .font(.caption).padding(8).background(.black.opacity(0.65), in: Capsule())
                    }
                    if camera.processingVideos > 0 && !camera.isRecording {
                        Text(camera.processingVideos == 1 ? "Aplicando carimbo ao vídeo…" : "Aplicando carimbo a \(camera.processingVideos) vídeos…")
                            .font(.caption).padding(8).background(.black.opacity(0.65), in: Capsule())
                    }
                    Spacer(minLength: 8)
                    if countdown > 0 {
                        Text("\(countdown)").font(.system(size: 56, weight: .bold, design: .rounded))
                            .shadow(radius: 6).accessibilityLabel("\(countdown) segundos")
                        Spacer(minLength: 8)
                    }
                    if recognitionDemand.qr || recognitionDemand.text {
                        LiveRecognitionBanner(engine: camera.recognition) { text in
                            selectedRecognizedText = RecognizedTextSelection(text: text)
                        }
                    }
                    VStack(spacing: 0) {
                    ZStack {
                    if showingZoomDial {
                        ZoomDialView(value: camera.zoomFactor, range: camera.zoomRange, presets: camera.zoomOptions, setZoom: camera.setZoom, editingChanged: zoomEditingChanged)
                            .frame(height: 132).transition(reduceMotion ? .opacity : .move(edge: .bottom))
                    } else if !camera.zoomOptions.isEmpty {
                        CameraZoomStrip(presets: camera.zoomOptions, zoom: camera.zoomFactor, shutterCenterX: shutterCenterX) { factor in
                            if !suppressZoomPresetTap { camera.setZoom(factor) }
                        }.padding(.bottom, 16)
                    }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .updating($zoomTouchActive) { _, active, _ in active = true }
                            .onChanged { gesture in
                                let movement = gesture.translation
                                guard zoomDrag != nil || (abs(movement.width) >= 8 && abs(movement.width) > abs(movement.height)) else { return }
                                updateZoomDrag(movement.width)
                            }
                            .onEnded { _ in finishZoomDrag() }
                    )
                    .onChange(of: zoomTouchActive) { _, active in
                        if !active { finishZoomDrag() }
                    }
                    HStack {
                        Button {
                            FotomarcoHaptics.play(.buttons)
                            showCameraOptions = true
                        } label: {
                            CameraOptionsControlLabel(active: cameraOptionsActive)
                        }
                        .disabled(camera.isRecording || camera.isFinishingRecording || camera.isCapturing || countdown > 0)
                        .accessibilityLabel("Opções da câmera")
                        .accessibilityIdentifier("camera.options.open")
                        .accessibilityValue(cameraOptionsActive ? "Ajustes ativos" : "Sem ajustes ativos")
                        .opacity(camera.isRecording ? 0 : 1)
                        // Keep both slot centers and the shutter fixed. Only the buttons trade places.
                        .frame(width: profileControlWidth)
                        Spacer(minLength: 0)
                        Button {
                            guard !suppressQuickPhoto else { return }
                            if camera.isRecording && (mode == .video || quickRecordingLocked) {
                                stopVideoWithFeedback(); quickRecording = false; quickRecordingLocked = false
                            } else if mode == .video {
                                startVideoRecording()
                            } else {
                                if countdown > 0 { cancelCountdown() } else { schedulePhoto() }
                            }
                        } label: {
                            let diameter = min(94, geometry.size.width * 0.25)
                            let controlSize = camera.isRecording ? diameter * 0.42 : diameter - 14
                            RoundedRectangle(cornerRadius: camera.isRecording ? controlSize * 0.22 : controlSize / 2)
                                .fill(mode == .video || camera.isRecording ? .red : .white)
                                .frame(width: controlSize, height: controlSize)
                                .frame(width: diameter, height: diameter)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .onGeometryChange(for: CGRect.self) { proxy in
                                    proxy.frame(in: .named("MomentraCamera"))
                                } action: { frame in
                                    shutterTop = frame.minY - 1.5
                                    shutterCenterX = frame.midX
                                }
                                .contentShape(Circle())
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: camera.isRecording)
                        }
                        .disabled((mode == .video && !camera.ready) || camera.isCapturing || camera.isSwitching || (camera.isFinishingRecording && !quickRecording))
                        .accessibilityLabel(countdown > 0 ? "Cancelar temporizador" : camera.isRecording ? "Parar gravação" : mode == .photo ? "Fotografar" : "Gravar vídeo")
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.5, maximumDistance: 40)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onChanged { phase in
                                    guard case let .second(true, drag) = phase, mode == .photo else { return }
                                    if !quickRecording {
                                        guard countdown == 0, camera.ready, camera.videoAvailable,
                                              !camera.isCapturing, !camera.isRecording, !camera.isFinishingRecording else { return }
                                        suppressQuickPhoto = true; quickRecording = true; quickReleasePending = false
                                        quickRecordingLocked = false; quickZoomStart = camera.zoomFactor
                                        dismissZoomDial()
                                        startVideoRecording()
                                    }
                                    if let drag {
                                        camera.setZoom(QuickCaptureZoom.value(start: quickZoomStart,
                                            verticalTranslation: drag.translation.height, range: camera.zoomRange))
                                        if drag.translation.width > 100 { quickRecordingLocked = true }
                                    }
                                }
                                .onEnded { _ in
                                    guard quickRecording else { return }
                                    if !quickRecordingLocked {
                                        quickReleasePending = true
                                        if camera.isRecording { camera.stopRecording(); quickRecording = false }
                                    }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { suppressQuickPhoto = false }
                                }
                        )
                        Spacer(minLength: 0)
                        Group {
                            CameraProfileControlLabel()
                                .frame(width: profileControlWidth, height: profileControlWidth)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHidden(true)
                        .overlay {
                            CameraTouchTarget(
                                value: waitingForLaunchProfile ? "Aguardando confirmação da localização" : cameraProfileName,
                                tap: {
                                    if let next = stampProfiles.nextProfileReference {
                                        selectCameraProfile(next)
                                    }
                                },
                                hold: openCameraProfileMenu,
                                label: "Trocar perfil",
                                hint: "Toque para alternar o perfil ou mantenha pressionado para abrir o menu.",
                                holdActionName: "Abrir menu de perfis",
                                holdDuration: 0.45,
                                identifier: "camera.profile.select",
                                enabled: !camera.isRecording && !camera.isFinishingRecording &&
                                    !camera.isCapturing && countdown == 0
                            )
                        }
                        .popover(isPresented: $showingCameraProfiles, arrowEdge: .bottom) {
                            cameraProfilesMenu
                                .presentationCompactAdaptation(.popover)
                        }
                        .disabled(camera.isRecording || camera.isFinishingRecording || camera.isCapturing || countdown > 0)
                        .opacity(camera.isRecording ? 0 : 1)
                        .frame(width: CameraProfileBadge.circleDiameter)
                        .overlay {
                            if camera.isRecording && quickRecording {
                                Image(systemName: quickRecordingLocked ? "lock.fill" : "lock.open.fill")
                                    .font(.title3).foregroundStyle(.white.opacity(0.7))
                                    .accessibilityLabel(quickRecordingLocked ? "Gravação bloqueada" : "Deslize à direita para bloquear")
                            }
                        }
                    }
                    .padding(.horizontal, controlsInset)
                    .padding(.bottom, 16)
                    .offset(y: 6)
                    }
                    .background {
                        if showingZoomDial {
                            ZoomDialBackdrop().allowsHitTesting(false)
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                        }
                    }
                    if camera.isRecording {
                        Color.black.frame(height: 84)
                    } else if showAspectPanel {
                        Color.clear.frame(height: 190)
                    } else {
                    HStack(spacing: 10) {
                        Group {
                            ZStack {
                                if sessionCaptureCount > 3 {
                                    ForEach(0..<min(sessionCaptureCount - 3, 3), id: \.self) { index in
                                        Circle()
                                            .fill(.black.opacity(0.55))
                                            .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 1))
                                            .rotationEffect(.degrees(Double(index - 1) * 5))
                                            .offset(y: CGFloat(-index - 2))
                                    }
                                }
                                ForEach(Array(sessionCaptures.enumerated()).reversed(), id: \.offset) { index, capture in
                                    Image(uiImage: capture.image).resizable().scaledToFill()
                                        .frame(width: 52, height: 52)
                                        .clipShape(Circle())
                                        .rotationEffect(.degrees(index == 0 ? (sessionCaptureCount == 2 ? 7 : 0) : (index == 1 ? -10 : 10)))
                                        .offset(x: index == 0 ? 0 : (index == 1 ? -4 : 4), y: index == 0 ? 0 : -3)
                                }
                                if sessionCaptures.isEmpty {
                                    Group {
                                        if let galleryThumbnail {
                                            Image(uiImage: galleryThumbnail.image).resizable().scaledToFill()
                                        } else {
                                            CameraGalleryPlaceholder()
                                        }
                                    }.frame(width: 52, height: 52).clipShape(Circle())
                                }
                            }.frame(width: 52, height: 52)
                                .overlay(alignment: .topTrailing) {
                                    if sessionCaptureCount > 0 {
                                        Text(sessionCaptureCount.formatted())
                                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                                            .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                                            .background(.yellow, in: Capsule())
                                            .offset(x: 7, y: -7).accessibilityHidden(true)
                                    }
                                }
                                .overlay { if cameraShareTask != nil { Color.black.opacity(0.45).clipShape(Circle()); ProgressView().tint(.white) } }
                                .onGeometryChange(for: CGRect.self) { proxy in
                                    proxy.frame(in: .named("MomentraCamera"))
                                } action: { galleryThumbnailFrame = $0 }
                        }
                        .accessibilityHidden(true)
                        .overlay {
                            CameraTouchTarget(
                                value: sessionCaptureCount > 0 ? "\(sessionCaptureCount) capturas nesta sessão" : "",
                                tap: { FotomarcoHaptics.play(.buttons); openGallery() },
                                hold: shareCameraThumbnail
                            )
                        }
                        Spacer(minLength: 0)
                        captureModePicker
                        Spacer(minLength: 0)
                        Button { FotomarcoHaptics.play(.cameraFlip); camera.flipCamera() } label: {
                            Image(systemName: "camera.rotate").font(.title2).frame(width: 52, height: 52)
                                .background(.white.opacity(0.10), in: Circle())
                        }
                        .disabled(!camera.ready || camera.isCapturing || camera.isSwitching || camera.isRecording || camera.isFinishingRecording || countdown > 0)
                        .accessibilityLabel("Trocar câmera")
                    }
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
                    .background(Color.black)
                    }
                }.foregroundStyle(.white)
                    .allowsHitTesting(!showCameraOptions && !showMap)
                if showCameraOptions || showMap {
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        if showCameraOptions { showCameraOptions = false }
                        if showMap { showMap = false }
                    } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar painel")
                    .accessibilityIdentifier("camera.panel.dismiss.outside")
                }
                if showingStyleEditor && mode == .photo {
                    let diameter = min(94, geometry.size.width * 0.25)
                    Button {
                        if countdown > 0 { cancelCountdown() } else { schedulePhoto() }
                    } label: {
                        Circle().fill(.white).frame(width: diameter - 14, height: diameter - 14)
                            .frame(width: diameter, height: diameter)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                            .contentShape(Circle())
                    }
                    .disabled(camera.isCapturing || camera.isSwitching || camera.isRecording || camera.isFinishingRecording)
                    .accessibilityLabel(countdown > 0 ? "Cancelar temporizador" : "Fotografar")
                    .accessibilityIdentifier("camera.styles.shutter")
                    .position(x: geometry.size.width / 2, y: max(diameter / 2, geometry.size.height - 325))
                }
                if showAspectPanel && !camera.isRecording {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { showAspectPanel = false }
                        }
                        .overlay(alignment: .bottom) {
                            PhotoAspectPanel(selection: $photoAspect) {
                                withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) { showAspectPanel = false }
                            }
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        }
                }
                if let flight = photoFlight {
                    let frame = CaptureMotion.aspectFit(flight.capture.image.size,
                                                        in: photoLanded ? galleryThumbnailFrame : previewFrame)
                    Image(uiImage: flight.capture.image).resizable()
                        .frame(width: frame.width, height: frame.height)
                        .clipShape(RoundedRectangle(cornerRadius: photoLanded ? 8 : 0))
                        .position(x: frame.midX, y: frame.midY)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                Rectangle().fill(.black.opacity(shutterOpacity))
                    .frame(width: previewFrame.width, height: previewFrame.height)
                    .position(x: previewFrame.midX, y: previewFrame.midY)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .coordinateSpace(name: "MomentraCamera")
            .task(id: photoFlight?.id) {
                guard let flight = photoFlight else { return }
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                guard photoFlight?.id == flight.id else { return }
                withAnimation(.easeInOut(duration: 0.34), completionCriteria: .logicallyComplete) {
                    photoLanded = true
                } completion: {
                    guard photoFlight?.id == flight.id else { return }
                    finishPhotoFlight()
                }
            }
        }
    }

    private var observedCamera: some View {
        cameraContent
        .allowsHitTesting(!displaysLaunchMark)
        .accessibilityHidden(displaysLaunchMark)
        .statusBarHidden()
        .overlay {
            if displaysLaunchMark {
                PhotomarkLaunchMark(showsProgress: launchMinimumElapsed && waitingForLaunchProfile)
                    .id(launchMarkID)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: displaysLaunchMark)
        .task(id: scenePhase == .active ? launchMarkID : nil) {
            guard scenePhase == .active, showLaunchMark else { return }
            launchMinimumElapsed = false
            let clock = ContinuousClock()
            let started = clock.now
            do { try await clock.sleep(until: started.advanced(by: .seconds(1))) } catch { return }
            launchMinimumElapsed = true
            resolveLocationProfile()
            if launchProfile.canCapture {
                showLaunchMark = false
                return
            }
            guard waitingForLaunchProfile else { return }
            do { try await clock.sleep(until: started.advanced(by: .seconds(8))) } catch { return }
            resolveLocationProfile()
            launchProfile.requirePersonalConfirmation()
        }
        .onChange(of: launchProfile) { _, state in
            guard state.canCapture else { return }
            if launchMinimumElapsed { showLaunchMark = false }
            publishCaptureContext()
        }
        .alert("Não foi possível confirmar sua localização", isPresented: Binding(
            get: { displaysLaunchMark && launchMinimumElapsed && launchProfile == .needsPersonalConfirmation },
            set: { _ in }
        )) {
            Button("OK") { confirmPersonalCamera() }
        } message: {
            Text("As próximas fotos serão capturadas no espaço Pessoal (Padrão). Toque em OK para abrir a câmera.")
        }
        .overlay(alignment: .top) {
            if showSupportPanel {
                MomentraSupportPanel { setSupportPanel(false) }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .modifier(CameraHardwareCaptureModifier(enabled: scenePhase == .active && !displaysLaunchMark && !showSettings && !showCameraOptions && stampEditorSection == nil && selectedRecognizedText == nil && !showOriginals && !showMap && !showSettingsImport && !showSupportPanel && cameraShareTask == nil && cameraShare == nil, action: handleHardwareCapture))
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                Task { await updates.check() }
                GalleryStartupSync.shared.start()
                BusinessGalleryWarmup.shared.start()
                DeferredPhotoRecovery.shared.resumePending()
            } else if phase == .background {
                endCaptureSession()
                GalleryStartupSync.shared.stop()
                BusinessGalleryWarmup.shared.stop()
            }
        }
        .onChange(of: directUpdate.ready) { _, ready in
            if ready { Task { await updates.check() } }
        }
        .onAppear {
            if !profileSessionStarted {
                profileLocations.beginSession()
                profileLocationReady = false
                profileSessionStarted = true
            }
            stampMotion.start()
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            if UIDevice.current.orientation.isPortrait || UIDevice.current.orientation.isLandscape {
                stampDeviceOrientation = UIDevice.current.orientation
            }
            if scenePhase == .active {
                location.setEnabled(gpsEnabled || profileLocations.hasEnabledAreas)
                resolveLocationProfile()
            }
            camera.recognition.preview = camera.styledPreview
            camera.setRecognition(qr: recognitionDemand.qr, text: recognitionDemand.text)
            camera.start()
            if scenePhase == .active { cloudNetwork.start() }
            if !addressPreviewMigrated {
                var layout = stampProfiles.selected.layout
                layout.showsAddress = true
                stampProfiles.setLayout(layout)
                addressEnabled = true
                addressPreviewMigrated = true
            }
            refreshGalleryThumbnail()
            pressure.setEnabled(wantsPressure)
            refreshLogo()
            refreshAddress()
            publishCaptureContext()
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; endCaptureSession(); stampMotion.stop(); UIDevice.current.endGeneratingDeviceOrientationNotifications(); modeTransitionTask?.cancel(); modeTransitionBlur = false; finishPhotoFlight(); flashNoticeTask?.cancel(); dismissZoomDial(); cancelCountdown(); camera.setRecognition(qr: false, text: false); camera.stop(); location.setEnabled(false); pressure.setEnabled(false); weather.cancel(); addressPreview.clear() }
        .onChange(of: keepsCameraDisplayAwake, initial: true) { _, keepAwake in
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepsCameraDisplayAwake }
        .onChange(of: stampMotion.orientation) { _, orientation in stampDeviceOrientation = orientation }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            let orientation = UIDevice.current.orientation
            if orientation.isPortrait || orientation.isLandscape { stampDeviceOrientation = orientation }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                cloudNetwork.start()
                let orientation = UIDevice.current.orientation
                if orientation.isPortrait || orientation.isLandscape { stampDeviceOrientation = orientation }
                location.setEnabled(gpsEnabled || profileLocations.hasEnabledAreas)
                resolveLocationProfile()
                camera.start()
                refreshAddress(); retryCloudCaptures()
                Task { await scanSharedPhotos() }
            } else {
                cloudNetwork.stop()
                if phase == .background { location.setEnabled(false) }
                finishPhotoFlight(); dismissZoomDial(); CloudBackgroundScheduler.scheduleIfNeeded(); cancelCountdown(); camera.stop(); pressure.setEnabled(false); weather.cancel(); addressPreview.clear()
            }
        }
    }

    private var locationObservedCamera: some View {
        observedCamera
        .onChange(of: hasLeftCaptureScreen) { _, left in
            if left { endCaptureSession() }
        }
        .onReceive(location.$canResolveProfile) { allowed in
            if !allowed && scenePhase == .active && profileLocations.hasEnabledAreas {
                launchProfile.requirePersonalConfirmation()
            }
        }
        .onReceive(location.$location) { fix in
            addressPreview.update(location: fix, enabled: canPreviewAddress)
            if canConsultForecast { weather.refresh(location: fix) }
            resolveLocationProfile(using: fix)
        }
        .onReceive(Timer.publish(every: 10, on: .main, in: .common).autoconnect()) { _ in
            resolveLocationProfile()
            if canPreviewAddress { refreshAddress() }
            if canConsultForecast { weather.refresh(location: location.location) }
            if scenePhase == .active && Date().timeIntervalSince(lastCloudAttempt) >= 30 { retryCloudCaptures() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .momentraLockedCaptureImported).receive(on: RunLoop.main)) { _ in
            if photoFlight == nil { refreshGalleryThumbnail() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .momentraCloudCaptureStaged).receive(on: RunLoop.main)) { _ in
            retryCloudCaptures()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudNetworkRestored).receive(on: RunLoop.main)) { _ in
            if scenePhase == .active { retryCloudCaptures() }
        }
        .onChange(of: lockedCameraGallery.pending, initial: true) { _, pending in
            guard pending else { return }
            lockedCameraGallery.pending = false
            returnToCamera()
            openGallery()
        }
        .onChange(of: lockedCameraGallery.cameraPending, initial: true) { _, pending in
            guard pending else { return }
            lockedCameraGallery.cameraPending = false
            resumeCompleteCamera()
        }
        .onChange(of: lockedCameraGallery.videoPending, initial: true) { _, pending in
            guard pending else { return }
            lockedCameraGallery.videoPending = false
            resumeCompleteCamera()
            mode = .video
        }
        .onChange(of: lockedCameraGallery.settingsPending, initial: true) { _, pending in
            guard pending else { return }
            lockedCameraGallery.settingsPending = false
            returnToCamera()
            showSettings = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .momentraOpenCamera).receive(on: RunLoop.main)) { _ in
            resumeCompleteCamera()
        }
    }

    private func resumeCompleteCamera() {
        returnToCamera()
        if camera.isRecording { stopVideoWithFeedback() }
        mode = .photo
        pinchZoom = nil
        zoomDrag = nil
        beginCameraProfileLaunch()
        location.setEnabled(gpsEnabled || profileLocations.hasEnabledAreas)
        resolveLocationProfile()
        camera.start()
    }

    private func beginCameraProfileLaunch() {
        profileLocations.beginSession()
        profileLocationReady = false
        launchProfile = .waiting
        launchMinimumElapsed = false
        showLaunchMark = true
        launchMarkID = UUID()
    }

    private func confirmPersonalCamera() {
        guard launchProfile.confirmPersonal() else { return }
        stampProfiles.selectPersonalForThisSession()
        profileLocationReady = true
    }

    private func returnToCamera() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            showSettings = false
            stampEditorSection = nil
            showSupportPanel = false
            showOriginals = false
            cameraShareTask?.cancel()
            cameraShare = nil
            showMap = false
            openMapAfterOptions = false
            showCameraOptions = false
            showingStyleEditor = false
            showSettingsImport = false
            showAspectPanel = false
            selectedRecognizedText = nil
        }
    }

    private var recognitionTrackedCamera: some View {
        locationObservedCamera
        .onChange(of: recognitionDemand) { _, demand in
            camera.setRecognition(qr: demand.qr, text: demand.text)
        }
        .onChange(of: wantsPressure) { _, enabled in pressure.setEnabled(enabled) }
        .onChange(of: gpsEnabled) { _, enabled in location.setEnabled(enabled || profileLocations.hasEnabledAreas); resolveLocationProfile(); refreshAddress() }
        .onChange(of: profileLocations.areas) { _, _ in
            if scenePhase == .active && launchProfile != .personalConfirmed {
                profileLocations.beginSession()
                profileLocationReady = false
                location.setEnabled(gpsEnabled || profileLocations.hasEnabledAreas)
                resolveLocationProfile()
            }
            publishCaptureContext()
        }
        .onChange(of: stampProfiles.organizationProfiles) { _, _ in
            if scenePhase == .active { location.setEnabled(gpsEnabled || profileLocations.hasEnabledAreas); resolveLocationProfile() }
        }
        .onChange(of: stampProfiles.selected.layout.showsAddress) { _, _ in refreshAddress() }
        .onChange(of: stampEnabled) { _, _ in refreshAddress() }
    }

    private var modeTrackedCamera: some View {
        recognitionTrackedCamera
        .onChange(of: frontHighResolutionAllowed, initial: true) { _, allowed in
            camera.setHighResolutionFrontAllowed(allowed)
        }
        .onChange(of: mode) { _, _ in
            FotomarcoHaptics.play(.mode)
            refreshAddress()
            modeTransitionTask?.cancel()
            guard !reduceMotion else { modeTransitionBlur = false; return }
            withAnimation(.easeOut(duration: 0.25)) { modeTransitionBlur = true }
            modeTransitionTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.5)) { modeTransitionBlur = false }
            }
        }
        .onChange(of: camera.zoomFactor) { old, new in
            let now = ProcessInfo.processInfo.systemUptime
            guard cameraSurfaceVisible, camera.ready, (old * 10).rounded() != (new * 10).rounded(),
                  now - lastZoomHaptic >= 0.1 else { return }
            lastZoomHaptic = now
            FotomarcoHaptics.play(.zoom)
        }
        .onChange(of: showSettings) { _, _ in refreshAddress() }
        .onChange(of: showOriginals) { _, showing in refreshAddress(); if !showing { refreshGalleryThumbnail() } }
    }

    private var trackedCamera: some View {
        modeTrackedCamera
        .onChange(of: camera.isRecording) { _, recording in
            if recording {
                if quickRecording && quickReleasePending && !quickRecordingLocked {
                    camera.stopRecording(); quickRecording = false
                }
            } else {
                quickRecordingLocked = false
                resolveLocationProfile()
            }
        }
        .onChange(of: camera.isCapturing) { _, capturing in if !capturing { resolveLocationProfile() } }
        .onChange(of: camera.isFinishingRecording) { _, finishing in
            if !finishing { resolveLocationProfile() }
            if !finishing && !camera.isRecording && quickRecording {
                quickRecording = false; quickRecordingLocked = false; quickReleasePending = false
                suppressQuickPhoto = false
            }
        }
        .onReceive(camera.capturedPhoto) { _ in
            FotomarcoHaptics.play(.photo)
            showShutterFeedback()
        }
        .onReceive(camera.stagedPhoto) { showCapturedPhoto($0) }
        .onReceive(camera.completedPhoto) { showProcessedPhoto($0) }
        .onReceive(NotificationCenter.default.publisher(for: .momentraDeferredPhotoAvailable)) { notification in
            guard let result = notification.object as? DeferredPhotoAvailable else { return }
            Task {
                guard let image = await Thumbnail.bitmap(file: result.file, video: false) else { return }
                showProcessedPhoto(.init(image: UIImage(cgImage: image), file: result.file, sessionID: result.sessionID))
            }
        }
        .onChange(of: reduceMotion) { _, enabled in if enabled { finishPhotoFlight() } }
    }

    private var profileTrackedCamera: some View {
        trackedCamera
        .onChange(of: showMap) { _, _ in refreshAddress() }
        .onChange(of: stampProfiles.selectedID) { _, _ in refreshLogo(); refreshAddress(); publishCaptureContext() }
        .onChange(of: stampProfiles.selectedScope) { _, _ in refreshLogo(); refreshAddress(); publishCaptureContext() }
        .onChange(of: stampProfiles.selected.effectiveLogoName) { _, _ in refreshLogo() }
        .onChange(of: stampProfiles.selected.additionalLogoNames) { _, _ in refreshLogo() }
        .onChange(of: stampProfiles.selected.layout) { _, _ in publishCaptureContext() }
        .onChange(of: stampProfiles.selected.name) { _, _ in publishCaptureContext() }
        .onChange(of: stampProfiles.selected.note) { _, _ in publishCaptureContext() }
        .onChange(of: showGrid) { _, _ in publishCaptureContext() }
        .onChange(of: mirrorFrontPhoto) { _, _ in publishCaptureContext() }
    }

    private var moreTrackedCamera: some View {
        profileTrackedCamera
        .onChange(of: keepArchiveLocal) { _, _ in publishCaptureContext() }
        .onChange(of: keepArchiveOriginal) { _, _ in publishCaptureContext() }
        .onChange(of: canConsultForecast) { _, enabled in
            if enabled { weather.refresh(location: location.location) } else { weather.cancel() }
        }
        .onChange(of: archiveAccounts.accounts.map { $0.enabled ? $0.id : nil }) { _, _ in
            publishCaptureContext()
            retryCloudCaptures()
            GalleryStartupSync.shared.stop()
            if scenePhase == .active { GalleryStartupSync.shared.start() }
        }
        .onChange(of: showSettings) { _, showing in
            if !showing { resolveLocationProfile(); publishCaptureContext(); Task { await scanSharedPhotos() } }
        }
        .onChange(of: stampEditorSection) { _, section in
            if section == nil { creatingProfileFromCamera = false; resolveLocationProfile(); publishCaptureContext() }
        }
        .onChange(of: showingCameraProfiles) { _, showing in
            if !showing && pendingLocationScopeRepair {
                pendingLocationScopeRepair = false
                showingLocationScopeRepair = true
            }
            if !showing && pendingProfileCreation {
                pendingProfileCreation = false
                creatingProfileFromCamera = true
                openStampEditor(.map)
            }
        }
        .onChange(of: locationProfile) { _, profile in if profile == nil { resolveLocationProfile() } }

    }

    private var galleryTrackedCamera: some View {
        moreTrackedCamera
        .modifier(CameraAwakeProbe(identifier: "debug.camera.screen-awake"))
        .modifier(SharedPhotoCatalogPublisher(catalog: SharedPhotoCatalogBuilder.make(
            personal: stampProfiles.profiles, organizations: stampProfiles.organizationProfiles,
            selectedID: launchProfile.canCapture ? stampProfiles.selectedID : nil, currentUserID: businessIdentity.userID,
            verified: businessIdentity.emailVerified, organizationUserID: stampProfiles.organizationIdentityUserID,
            defaultProfileID: stampProfiles.personalID, selectedOrganization: stampProfiles.isOrganizationSelected)))
        .task(id: "\(businessIdentity.userID ?? "")-\(businessIdentity.emailVerified)") {
            BusinessGalleryWarmup.shared.stop()
            if scenePhase == .active { BusinessGalleryWarmup.shared.start() }
            stampProfiles.replaceOrganizationProfiles([])
            BusinessLegacyImportCoordinator.shared.configure(organizationID: nil, userID: nil)
            await BusinessProfileSync.refresh(into: stampProfiles, identity: businessIdentity)
            await scanSharedPhotos()
        }
        .onChange(of: businessIdentity.userID) { _, _ in businessArchiveStatus = BusinessArchiveDelivery.Summary() }
        .onChange(of: businessIdentity.emailVerified) { _, _ in businessArchiveStatus = BusinessArchiveDelivery.Summary() }
        .onReceive(NotificationCenter.default.publisher(for: .businessOrganizationsDidChange)) { _ in
            BusinessGalleryWarmup.shared.stop()
            if scenePhase == .active { BusinessGalleryWarmup.shared.start() }
            Task { await BusinessProfileSync.refresh(into: stampProfiles, identity: businessIdentity) }
        }
        .sheet(item: $selectedRecognizedText) { item in RecognizedTextSheet(text: item.text) }
        .sheet(item: $sharedPhotoRequest, onDismiss: {
            if advanceSharedPhoto { advanceSharedPhoto = false; Task { await scanSharedPhotos() } }
        }) { request in
            SharedPhotoReviewView(request: request,
                profile: stampProfiles.profile(for: .init(id: request.profileID, scope: request.ownerUserID == nil ? .local : .organization)),
                save: saveSharedPhoto, didSave: { advanceSharedPhoto = true; refreshGalleryThumbnail() })
        }
        .sheet(item: $locationProfile) { profile in
            NavigationStack { ProfileLocationSettingsView(profile: profile, choices: stampProfiles.scopedProfiles, scope: locationProfileScope, currentLocation: location.location, rules: profileLocations) }
        }
        .sheet(isPresented: $showingLocationScopeRepair, onDismiss: { resolveLocationProfile() }) {
            NavigationStack {
                ProfileLocationScopeRepairView(store: stampProfiles, rules: profileLocations,
                                               expectedUserID: businessIdentity.userID ?? "")
            }
        }
        .fullScreenCover(isPresented: $showOriginals) { OriginalsView(stampProfiles: stampProfiles, entryProgress: galleryEntryProgress) }
    }

    var body: some View {
        galleryTrackedCamera
        .overlay { if let cameraShareProgress { GalleryShareProgressOverlay(progress: cameraShareProgress) } }
        .sheet(item: $cameraShare) { review in
            if let current = review.items.last {
                GalleryShareComposer(items: review.items, current: current,
                                     initialSelection: Set(review.items.map(\.id)),
                                     copyWithProgress: { item, directory, progress in
                    guard case .capture(let file) = item.source else { throw CocoaError(.fileNoSuchFile) }
                    return try await copyCameraThumbnail(file.url, to: directory, progress: progress)
                }, onSuccess: { cameraShare = nil }) { $0.thumbnail() }
            }
        }
        .alert("Carimbo da organização", isPresented: $showOrganizationReadOnly) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("O carimbo da organização é definido pelo administrador.")
        }
        .alert("Captura da equipe", isPresented: Binding(get: { businessCaptureNotice != nil }, set: { if !$0 { businessCaptureNotice = nil } })) {
            Button("OK", role: .cancel) { businessCaptureNotice = nil }
        } message: { Text(businessCaptureNotice ?? "") }
        .alert("Atualização do Photomark", isPresented: $showUpdateMessage) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(directUpdate.message ?? "")
        }
        .alert("Não foi possível preparar a foto", isPresented: $cameraShareFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Confira se o arquivo ainda está disponível no iPhone ou na conta de armazenamento.")
        }
        .sheet(isPresented: $showCameraOptions, onDismiss: {
            if openMapAfterOptions { openMapAfterOptions = false; showMap = true }
        }) { cameraOptionsTray }
        .sheet(isPresented: $showMap) {
            NavigationStack {
                CameraSearchableMap(coordinate: mapLocation?.coordinate)
                .navigationTitle("Mapa")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { FotomarcoHaptics.play(.buttons); showMap = false } } }
            }
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled)
        }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .sheet(item: $stampEditorSection) { section in
            NavigationStack { StampLayoutEditor(store: stampProfiles, initialElement: section, createOnOpen: creatingProfileFromCamera) }
                .presentationDetents([.medium, .large], selection: $stampEditorDetent)
                .presentationDragIndicator(.visible)
        }
        .alert("Photomark", isPresented: Binding(get: { camera.errorMessage != nil }, set: { if !$0 { camera.clearError() } })) {
            Button("OK") { camera.clearError() }
        } message: { Text(camera.errorMessage ?? "") }
    }

    private func scanSharedPhotos() async {
        guard scenePhase == .active, sharedPhotoRequest == nil, !showSettings, !showOriginals,
              let root = try? SharedPhotoIntake.groupRoot() else { return }
        let user = businessIdentity.userID
        let verified = businessIdentity.emailVerified
        let requests = (try? await Task.detached(priority: .utility) { try SharedPhotoIntake.pending(root: root) }.value) ?? []
        guard !Task.isCancelled, scenePhase == .active, sharedPhotoRequest == nil,
              user == businessIdentity.userID, verified == businessIdentity.emailVerified else { return }
        sharedPhotoRequest = requests.first { $0.ownerUserID == nil || (verified && $0.ownerUserID == user) }
    }

    private func saveSharedPhoto(_ request: SharedPhotoIntake.Request, date: Date) async throws {
        guard request.ownerUserID != nil || request.profileID != stampProfiles.personalID else {
            throw SharedPhotoIntake.Failure.invalidRequest
        }
        guard let profile = stampProfiles.profile(for: .init(id: request.profileID, scope: request.ownerUserID == nil ? .local : .organization)) else {
            throw SharedPhotoIntake.Failure.invalidRequest
        }
        let target: BusinessCaptureTarget?
        if let owner = request.ownerUserID {
            guard businessIdentity.emailVerified, businessIdentity.userID == owner,
                  stampProfiles.organizationIdentityUserID == owner,
                  stampProfiles.organizationProfiles.contains(where: { $0.id == profile.id }),
                  let provider = stampProfiles.organizationStorageProviders[profile.id],
                  let storageIdentity = stampProfiles.organizationStorageIdentities[profile.id] else {
                throw SharedPhotoIntake.Failure.invalidRequest
            }
            target = BusinessCaptureTarget(organizationID: profile.id, userID: owner, keepsOriginal: keepArchiveOriginal,
                                           provider: provider, storageIdentity: storageIdentity)
        } else {
            guard stampProfiles.profiles.contains(where: { $0.id == profile.id }) else { throw SharedPhotoIntake.Failure.invalidRequest }
            target = nil
        }
        let plan: CloudDeliveryPlan?
        if let target { plan = businessPersonalArchivePlan(target: target) }
        else { plan = currentArchivePlan }
        guard let plan else { throw SharedPhotoIntake.Failure.invalidRequest }
        let intake = try SharedPhotoIntake.groupRoot()
        let appRoot = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let id = request.id
        let staged = try await Task.detached(priority: .userInitiated) {
            try SharedPhotoImport.stage(id: id, intakeRoot: intake, appRoot: appRoot, profile: profile,
                                        date: date, plan: plan, target: target)
        }.value
        if let owner = request.ownerUserID {
            guard businessIdentity.userID == owner, businessIdentity.emailVerified,
                  stampProfiles.organizationIdentityUserID == owner else { throw SharedPhotoIntake.Failure.invalidRequest }
        }
        _ = try await SharedPhotoImport.finish(staged)
    }

    private func shareCameraThumbnail() {
        guard cameraSurfaceVisible, cameraShareTask == nil, cameraShare == nil else { return }
        let files = sessionCaptureFiles.isEmpty ? galleryThumbnail.map { [$0.file] } ?? [] : sessionCaptureFiles
        guard !files.isEmpty else { return }
        FotomarcoHaptics.play(.quickShare)
        let items = files.map { file in
            GalleryItem(source: .capture(OriginalFile(url: file, isVideo: false,
                isProcessed: file.deletingLastPathComponent().lastPathComponent == "Processed", date: nil)),
                date: nil, profile: nil)
        }
        cameraShare = GalleryShareReview(items: items)
    }

    private func copyCameraThumbnail(_ file: URL, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let root = file.deletingLastPathComponent().deletingLastPathComponent()
        let journal = CloudArchiveJournal(root: root)
        let wasStaged = file.deletingLastPathComponent().lastPathComponent == "Originals"
        let localFile = root.appendingPathComponent("Processed", isDirectory: true)
            .appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".jpg")
        let captureID = UUID(uuidString: localFile.deletingPathExtension().lastPathComponent)
        if let captureID { try await DeferredPhotoRecovery.waitForFinal(captureID: captureID, root: root) }
        if wasStaged {
            // The preview can appear before the stamped file has finished rendering.
            for _ in 0..<60 {
                try Task.checkCancellation()
                if FileManager.default.fileExists(atPath: localFile.path) ||
                    captureID.flatMap({ CloudThumbnailCache.shareOriginal(root: root, captureID: $0) }) != nil { break }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        let copied = try await Task.detached(priority: .userInitiated) { () -> URL? in
            try journal.serializeCleanup {
                let copy = directory.appendingPathComponent(localFile.lastPathComponent)
                do {
                    if try CloudThumbnailCache.copyFullResolutionFile(localFile, to: copy) { return copy }
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                    // Handle a concurrent move by the legacy Photos cleanup.
                }
                if let id = captureID,
                   try CloudThumbnailCache.copyShareOriginal(root: root, captureID: id, to: copy) { return copy }
                return nil
            }
        }.value
        if let copied { return copied }

        guard let id = captureID else { throw CocoaError(.fileNoSuchFile) }
        let receipt = try await Task.detached(priority: .userInitiated) { try journal.read(id) }.value
        var lastError: Error = CocoaError(.fileNoSuchFile)
        for delivery in receipt.plan.deliveries where delivery.phase == .verified {
            try Task.checkCancellation()
            guard let remoteID = delivery.stampedID,
                  let account = archiveAccounts.accounts.first(where: { $0.id == delivery.destination }) else { continue }
            let entry = CloudGalleryCatalog.Entry(id: remoteID, name: receipt.remoteName(stamped: true, destination: delivery.destination),
                                                  date: receipt.createdAt, revision: nil)
            guard let item = GalleryCloudItem.cachedPage([entry], for: account).items.first else { continue }
            do { return try await item.copy(to: directory, progress: progress) }
            catch { lastError = error }
        }
        throw lastError
    }

    private func requestUpdate(_ version: String, fromBanner: Bool = false) {
        guard !directUpdate.busy else { return }
        FotomarcoHaptics.play(.buttons)
        Task {
            await directUpdate.install(expectedVersion: version) {
                UpdateCloseReadiness.allowsClose(capturing: camera.isCapturing, switching: camera.isSwitching,
                    recording: camera.isRecording, finishing: camera.isFinishingRecording,
                    processingVideos: camera.processingVideos, processingPhotos: camera.processingPhotos,
                    cloudBusy: connectingArchive || cameraShareTask != nil || cameraShare != nil)
            }
            if fromBanner, directUpdate.message != nil { showUpdateMessage = true }
        }
    }

    private var galleryGestureEnabled: Bool {
        cameraSurfaceVisible && !showingZoomDial && pinchZoom == nil && !camera.isRecording &&
            !camera.isFinishingRecording && !camera.isCapturing && countdown == 0
    }

    private func openGallery(entryProgress: CGFloat = 0) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            galleryEntryProgress = entryProgress
            showOriginals = true
        }
    }

    @ViewBuilder private var archiveSettingsSection: some View {
        Section("Contas") {
            ForEach(archiveAccounts.accounts, id: \.id) { account in
                let service = account.id.provider == .googleDrive ? "Google Drive" : "OneDrive"
                VStack(alignment: .leading, spacing: 10) {
                    NavigationLink {
                        Form {
                            Section {
                                LabeledContent("Conta", value: account.label)
                                LabeledContent("Serviço", value: service)
                            }
                        }.navigationTitle("Conta")
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.label)
                            Text("\(service) · Conta conectada")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    Toggle("Envio automático", isOn: Binding(
                        get: { archiveAccounts.accounts.first(where: { $0.id == account.id })?.enabled ?? false },
                        set: { applyArchivePolicy(keepLocal: keepArchiveLocal, destination: account.id, enabled: $0) }
                    ))
                    .disabled(pendingArchivePolicy != nil)
                    .accessibilityLabel("Envio automático: \(service), \(account.label)")
                }
            }
            if let archivePolicyNotice {
                Text(archivePolicyNotice).font(.footnote).foregroundStyle(.secondary)
            }
            NavigationLink {
                StorageProviderPicker {
                    ForEach(StorageProviderPresentation.providers, id: \.rawValue) { provider in
                        Button { FotomarcoHaptics.play(.buttons); connectArchive(provider) } label: {
                            StorageProviderLabel(provider: provider)
                        }.disabled(connectingArchive)
                    }
                    if connectingArchive { ProgressView("Confirmando a conta…").font(.footnote) }
                    if let archiveNotice { Text(archiveNotice).font(.footnote) }
                }
            } label: { settingsRowLabel("Adicionar Conta") }
        }
        Section("Armazenamento") {
            if #available(iOS 18.0, *) {
                NavigationLink {
                    LockedCaptureReviewList(profiles: stampProfiles, keepsOriginal: keepArchiveOriginal)
                } label: { settingsRowLabel("Fotos a confirmar") }
            }
            NavigationLink {
                CloudSyncOverview(retry: retryCloudCaptures, network: cloudNetwork,
                                  organizationProfiles: stampProfiles.organizationProfiles,
                                  organizationProfileUserID: stampProfiles.organizationIdentityUserID,
                                  personalNeedsAttention: archiveStatus.needsAttention,
                                  businessNeedsAttention: businessArchiveStatus.visibleNeedsAttention,
                                  issues: archiveStatus.issues + businessArchiveStatus.issues.map(\.message).sorted())
            } label: { settingsRowLabel("Sincronização") }
            NavigationLink { StorageCacheSettings() } label: { settingsRowLabel("Uso do cache") }
            Toggle("Armazenamento local", isOn: Binding(get: { effectiveLocalStorage }, set: {
                applyArchivePolicy(keepLocal: $0)
            }))
                .disabled(pendingArchivePolicy != nil || (keepArchiveLocal && archiveDestinations.isEmpty))
            Toggle("Manter também o original sem carimbo", isOn: $keepArchiveOriginal)
                .disabled(pendingArchivePolicy != nil)
            Text("A escolha vale para as próximas fotos e seus destinos. Com o envio pendente, a foto fica no iPhone para ser enviada quando houver conexão.")
                .font(.footnote).foregroundStyle(.secondary)
            if archiveStatus.pending + businessArchiveStatus.visiblePending > 0 {
                Text("\(archiveStatus.pending + businessArchiveStatus.visiblePending) captura(s) aguardando envio").font(.footnote)
            }
            if archiveStatus.needsAttention || businessArchiveStatus.visibleNeedsAttention {
                Text("Há envios que precisam de atenção. Confira as contas, a conexão e o espaço disponível. Os arquivos pendentes ficam no iPhone.")
                    .font(.footnote).foregroundStyle(.orange)
            }
            ForEach(archiveStatus.issues, id: \.self) { issue in
                Text(issue).font(.footnote).foregroundStyle(.orange)
            }
        }
        if let archiveNotice {
            Section { Text(archiveNotice).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func settingsRowLabel(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private func settingsRootLabel(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: PhotomarkControlMetrics.navigationRowHeight)
        .contentShape(Rectangle())
    }

    private var settingsSheet: some View {
            NavigationStack {
                Form {
                    Section {
                        NavigationLink { BusinessAccountView().onAppear { FotomarcoHaptics.play(.buttons) } } label: {
                            HStack(spacing: 14) {
                                Group {
                                    if let photo = businessIdentity.profilePhoto {
                                        Image(uiImage: photo).resizable().scaledToFill()
                                    } else {
                                        AsyncImage(url: businessIdentity.photoURL) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: {
                                            Image(systemName: "person.fill").font(.title2).foregroundStyle(.secondary)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                                        }
                                    }
                                }
                                .frame(width: 56, height: 56).clipShape(Circle()).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(businessIdentity.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Minha conta").font(.headline)
                                    if let email = businessIdentity.email { Text(email).font(.subheadline).foregroundStyle(.secondary) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.vertical, 4).contentShape(Rectangle())
                        }
                        if settingsOrganizations?.isEmpty == false {
                            NavigationLink { BusinessOrganizationsView(profiles: stampProfiles).onAppear { FotomarcoHaptics.play(.buttons) } } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "building.2.fill").foregroundStyle(.white)
                                        .frame(width: 32, height: 32).background(.blue.gradient, in: Circle()).accessibilityHidden(true)
                                    Text("Espaço corporativo").frame(maxWidth: .infinity, alignment: .leading)
                                }.frame(minHeight: 50).contentShape(Rectangle())
                            }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        } else if businessIdentity.userID == nil || settingsOrganizations?.isEmpty == true {
                            NavigationLink { BusinessPlansView().onAppear { FotomarcoHaptics.play(.buttons) } } label: {
                                settingsRootLabel("Faça o upgrade do seu plano", symbol: "star.fill", color: .yellow)
                            }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        } else {
                            NavigationLink { BusinessOrganizationsView(profiles: stampProfiles) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "building.2.fill").foregroundStyle(.white)
                                        .frame(width: 32, height: 32).background(.blue.gradient, in: Circle()).accessibilityHidden(true)
                                    Text("Espaço corporativo").frame(maxWidth: .infinity, alignment: .leading)
                                }.frame(minHeight: 50).contentShape(Rectangle())
                            }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        }
                    }
                    Section {
                        NavigationLink {
                            Form {
                                Section("Câmera") {
                                    NavigationLink { PhotoStylesView(selected: $photoStyle).onAppear { FotomarcoHaptics.play(.buttons) } } label: { settingsRowLabel("Estilos fotográficos") }
                                    Toggle("Espelhar câmera frontal", isOn: $mirrorFrontPhoto)
                                    Text("Salva as selfies invertidas na horizontal, como na prévia.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    Toggle("Grade", isOn: $showGrid)
                                    Toggle("Localização", isOn: $gpsEnabled)
                                    Text("A localização também é usada pelo mapa e pelas informações das capturas.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    Toggle("Escanear QR Codes", isOn: $scanQR)
                                    Toggle("Mostrar Texto Detectado", isOn: $scanText)
                                    Text("QR Codes e textos são reconhecidos automaticamente na prévia. Toque no resultado para abrir ou selecionar.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if !camera.recognition.available {
                                        Text("A leitura automática não está disponível com a configuração atual da câmera.")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }.toggleStyle(DirectionalSwitchStyle()).navigationTitle("Câmera").onAppear { FotomarcoHaptics.play(.buttons) }
                        } label: { settingsRootLabel("Câmera", symbol: "camera.fill", color: .yellow) }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        NavigationLink {
                            Form {
                                Section("Layout e perfis") {
                                    NavigationLink { StampLayoutEditor(store: stampProfiles).onAppear { FotomarcoHaptics.play(.buttons) } } label: { settingsRowLabel("Escolher e editar perfil") }
                                    if stampProfiles.profiles.count > 1 {
                                        Picker("Perfil ao abrir o app", selection: Binding(
                                            get: { stampProfiles.startupSelection }, set: { stampProfiles.setStartup($0) }
                                        )) {
                                            Text("Usado por último").tag("last")
                                            ForEach(stampProfiles.profiles) { item in
                                                Text(item.name.isEmpty ? "Sem nome" : item.name).tag(item.id.uuidString)
                                            }
                                        }
                                    }
                                    if !stampProfiles.isPersonalSelected {
                                        Toggle("Carimbo", isOn: $stampEnabled)
                                    }
                                }
                            }.toggleStyle(DirectionalSwitchStyle()).navigationTitle("Layout e perfis").onAppear { FotomarcoHaptics.play(.buttons) }
                        } label: { settingsRootLabel("Layout e perfis", symbol: "square.grid.2x2.fill", color: .orange) }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        NavigationLink {
                            Form { archiveSettingsSection }
                                .toggleStyle(DirectionalSwitchStyle()).navigationTitle("Armazenamento").onAppear { FotomarcoHaptics.play(.buttons) }
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "externaldrive.fill")
                                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.blue)
                                    .frame(width: 32, height: 32)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading) {
                                    Text("Armazenamento")
                                    if archiveStatus.pending + businessArchiveStatus.visiblePending > 0 {
                                        Text("\(archiveStatus.pending + businessArchiveStatus.visiblePending) captura(s) aguardando envio")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(minHeight: 50).contentShape(Rectangle())
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        NavigationLink {
                            Form {
                                NavigationLink { HapticSettingsView { publishCaptureContext() }.onAppear { FotomarcoHaptics.play(.buttons) } } label: { settingsRowLabel("Vibrações") }
                                NavigationLink { AppIconPicker().onAppear { FotomarcoHaptics.play(.buttons) } } label: { settingsRowLabel("Ícone do aplicativo") }
                            }.navigationTitle("Preferências").onAppear { FotomarcoHaptics.play(.buttons) }
                        } label: { settingsRootLabel("Preferências", symbol: "gearshape.fill", color: .gray) }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    }
                    Section {
                        NavigationLink {
                            Form {
                    Section {
                        LabeledContent("Versão instalada", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Indisponível")
                        let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                        let installedNews = ReleaseNews.items(for: installedVersion)
                        if !installedNews.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Novidades desta versão").font(.headline)
                                ForEach(installedNews, id: \.self) { item in
                                    Text("\((installedNews.firstIndex(of: item) ?? 0) + 1). \(item)")
                                        .font(.subheadline)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                        }
                        if let version = updates.availableVersion {
                            Text("Nova versão disponível: \(version)").font(.headline)
                            if directUpdate.ready {
                                Button { requestUpdate(version) } label: { settingsRowLabel("Atualizar agora") }
                                    .disabled(directUpdate.busy)
                            } else {
                                Text("Para atualizar diretamente, ative uma vez pelo link pessoal de instalação.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Link(destination: UpdateService.releasesURL) { settingsRowLabel("Ver instruções") }
                            }
                        }
                        Button {
                            FotomarcoHaptics.play(.buttons)
                            Task { await updates.check() }
                        } label: { settingsRowLabel(updates.checking ? "Verificando…" : "Buscar atualizações") }
                            .disabled(updates.checking)
                        if let status = updates.status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                        if let message = directUpdate.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                        NavigationLink {
#if FRONT_CAMERA_PROBE
                            PhotomarkDiagnostics(locationStatus: location.authorizationStatus, cameraProbe: { completion in
                                camera.frontCameraProbe(aspect: photoAspect, completion: completion)
                            }, camera: camera, photoAspect: photoAspect)
#else
                            PhotomarkDiagnostics(locationStatus: location.authorizationStatus)
#endif
                        } label: { settingsRowLabel("Diagnóstico") }
                        Link(destination: URL(string: "https://momentra-camera.vercel.app/privacidade.html")!) {
                            settingsRowLabel("Privacidade e créditos")
                        }
                    } header: {
                        Text("Sobre")
                    } footer: {
                        Text("Desenvolvido por Marcos Rodrigues Pires · 2026")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                            }.navigationTitle("Sobre").onAppear { FotomarcoHaptics.play(.buttons) }
                        } label: { settingsRootLabel("Sobre", symbol: "info.circle.fill", color: .blue) }
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    }
                }
                .toggleStyle(DirectionalSwitchStyle())
                .environment(\.defaultMinListRowHeight, 50)
                .navigationTitle("Configurações")
                .navigationBarTitleDisplayMode(.large)
                .task(id: "\(businessIdentity.userID ?? "")-\(businessIdentity.emailVerified)") {
                    settingsOrganizations = nil
                    guard let userID = businessIdentity.userID, businessIdentity.emailVerified,
                          let client = BusinessAPIClient.configured() else { return }
                    do {
                        let organizations = try await client.myOrganizations(token: businessIdentity.verifiedToken()).organizations
                        guard businessIdentity.userID == userID else { return }
                        settingsOrganizations = organizations
                    } catch {
                        if businessIdentity.userID == userID { settingsOrganizations = nil }
                    }
                }
                .toolbar { Button("Concluído") { FotomarcoHaptics.play(.buttons); showSettings = false } }
                .alert("Conexão de armazenamento", isPresented: Binding(
                    get: { archiveConnectionError != nil },
                    set: { if !$0 { archiveConnectionError = nil } }
                )) {
                    Button("OK", role: .cancel) { archiveConnectionError = nil }
                } message: { Text(archiveConnectionError ?? "") }
                .fileImporter(isPresented: $showSettingsImport, allowedContentTypes: [.json]) { result in
                    do {
                        let url = try result.get()
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let file = try FileHandle(forReadingFrom: url)
                        defer { try? file.close() }
                        let data = try file.read(upToCount: 65_537) ?? Data()
                        let transfer = try SettingsTransfer.decode(data)
                        apply(transfer)
                        importMessage = "Ajustes compatíveis importados. Os logotipos devem ser importados separadamente; confira as posições na foto."
                    } catch {
                        importMessage = (error as? LocalizedError)?.errorDescription ?? "Não foi possível importar o arquivo. Nenhuma configuração foi alterada."
                    }
                }
                .alert("Photomark", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                    Button("OK") { importMessage = nil }
                } message: { Text(importMessage ?? "") }
            }
    }

    private func updatePreviewPinch(_ magnification: CGFloat?) {
        guard let magnification, camera.ready, !camera.isSwitching, !camera.isCapturing,
              !camera.isFinishingRecording, camera.zoomRange.lowerBound < camera.zoomRange.upperBound else {
            pinchZoom = nil
            return
        }
        if pinchZoom == nil { dismissZoomDial() }
        var zoom = pinchZoom ?? PreviewPinchZoom(value: camera.zoomFactor)
        let previous = zoom.value
        zoom.move(to: magnification, range: camera.zoomRange)
        pinchZoom = zoom
        if zoom.value != previous { camera.setZoom(zoom.value) }
    }

    private func zoomEditingChanged(_ editing: Bool) {
        zoomDismissTask?.cancel()
        if !editing { scheduleZoomDismiss() }
    }

    private func scheduleZoomDismiss() {
        zoomDismissTask?.cancel()
        zoomDismissTask = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard !Task.isCancelled else { return }
            suppressZoomPresetTap = false
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.22)) { showingZoomDial = false }
        }
    }

    private func updateZoomDrag(_ translation: CGFloat) {
        if zoomDrag == nil {
            guard camera.ready, !camera.isSwitching else { return }
            zoomDrag = ContinuousCameraZoom(value: camera.zoomFactor)
            suppressZoomPresetTap = true
            zoomEditingChanged(true)
            if !showingZoomDial {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { showingZoomDial = true }
            }
            zoomMotionTask = Task { @MainActor in
                let clock = ContinuousClock()
                var previous = clock.now
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                    let now = clock.now
                    let elapsed = previous.duration(to: now).components
                    previous = now
                    guard var drag = zoomDrag else { return }
                    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                    let next = drag.advance(seconds: min(seconds, 0.1), range: camera.zoomRange)
                    if next != zoomDrag?.value { camera.setZoom(next) }
                    zoomDrag = drag
                }
            }
        }
        if var drag = zoomDrag {
            let previous = drag.value
            drag.move(to: translation, range: camera.zoomRange)
            if drag.value != previous { camera.setZoom(drag.value) }
            zoomDrag = drag
        }
    }

    private func finishZoomDrag() {
        guard zoomDrag != nil else { return }
        zoomMotionTask?.cancel()
        zoomMotionTask = nil
        zoomDrag = nil
        zoomEditingChanged(false)
        DispatchQueue.main.async {
            if zoomDrag == nil { suppressZoomPresetTap = false }
        }
    }

    private func dismissZoomDial() {
        finishZoomDrag()
        zoomDismissTask?.cancel()
        suppressZoomPresetTap = false
        if showingZoomDial {
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.22)) { showingZoomDial = false }
        }
    }

    private func cycleFlash() {
        let next = FlashCycle.next(current: camera.flashMode, supported: camera.availableFlashModes)
        camera.flashMode = next
        let label = next == .on ? "FLASH ATIVADO" : next == .auto ? "FLASH AUTOMÁTICO" : "FLASH DESATIVADO"
        flashNoticeTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { flashNotice = label }
        flashNoticeTask = Task {
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { flashNotice = nil }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = 0
    }

    private var profileCaptureAllowed: Bool {
        launchProfile.canCapture && (!profileLocations.hasEnabledAreas || profileLocationReady)
    }

    private func resolveLocationProfile() {
        resolveLocationProfile(using: location.location)
    }

    private func resolveLocationProfile(using fix: CLLocation?) {
        guard scenePhase == .active, !showSettings, stampEditorSection == nil, locationProfile == nil,
              !camera.isCapturing, !camera.isRecording, !camera.isFinishingRecording, countdown == 0,
              launchProfile != .needsPersonalConfirmation, launchProfile != .personalConfirmed else { return }
        if waitingForLaunchProfile && profileLocations.hasEnabledAreas && !location.canResolveProfile {
            launchProfile.requirePersonalConfirmation()
            return
        }
        let localIDs = Set(stampProfiles.profiles.map(\.id))
        let collisions = localIDs.intersection(stampProfiles.organizationProfiles.map(\.id))
        guard !profileLocations.hasAmbiguousStoredReference(in: collisions) else {
            profileLocationReady = false
            return
        }
        let available = Set(stampProfiles.profiles.map { StampProfilesStore.Reference(id: $0.id, scope: .local) } +
                            stampProfiles.organizationProfiles.map { StampProfilesStore.Reference(id: $0.id, scope: .organization) })
        let personal = StampProfilesStore.Reference(id: stampProfiles.personalID, scope: .local)
        let result = profileLocations.resolveScoped(for: fix, available: available,
                                                    current: stampProfiles.selectedReference,
                                                    outsideAtLaunch: waitingForLaunchProfile ? personal : nil)
        if let selected = result.selection {
            if waitingForLaunchProfile && selected == personal { stampProfiles.selectPersonalForThisSession() }
            else { stampProfiles.select(selected) }
        }
        profileLocationReady = result.ready
        launchProfile.acceptResolution(ready: result.ready)
    }

    private func ensureLocationProfileReady() -> Bool {
        resolveLocationProfile()
        return !showLaunchMark && profileCaptureAllowed
    }

    private func schedulePhoto() {
        guard ensureLocationProfileReady() else { return }
        guard camera.canStartPhoto() else { return }
        if timerSeconds == 0 { capturePhoto(); return }
        countdown = timerSeconds
        countdownTask = Task { @MainActor in
            while countdown > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !Task.isCancelled else { return }
                countdown -= 1
            }
            countdownTask = nil
            guard scenePhase == .active else { return }
            capturePhoto()
        }
    }

    private func startVideoRecording() {
        guard ensureLocationProfileReady() else { quickRecording = false; quickReleasePending = false; quickRecordingLocked = false; return }
        let isBusiness = stampProfiles.isOrganizationSelected
        var target: BusinessCaptureTarget?
        var saveToPhotos = effectiveLocalStorage
        if isBusiness {
            guard let userID = businessIdentity.userID, businessIdentity.emailVerified else {
                quickRecording = false; quickReleasePending = false; quickRecordingLocked = false
                businessCaptureNotice = "Entre novamente na sua conta para capturar pela organização."
                return
            }
            guard stampProfiles.organizationIdentityUserID == userID,
                  let provider = stampProfiles.organizationStorageProviders[stampProfiles.selectedID],
                  let storageIdentity = stampProfiles.organizationStorageIdentities[stampProfiles.selectedID] else {
                quickRecording = false; quickReleasePending = false; quickRecordingLocked = false
                businessCaptureNotice = "Não foi possível confirmar o armazenamento da organização. Atualize a conexão e tente novamente."
                return
            }
            let policy = BusinessDeviceCapturePolicy.freeze(userID: userID, organizationID: stampProfiles.selectedID,
                keepOriginal: keepArchiveOriginal, personalDestinations: !archiveDestinations.isEmpty,
                personalPhotosFallback: effectiveLocalStorage)
            saveToPhotos = policy.saveToPhotos
            target = BusinessCaptureTarget(organizationID: stampProfiles.selectedID, userID: userID,
                keepsOriginal: keepArchiveOriginal, provider: provider, storageIdentity: storageIdentity)
        }
        let snapshot = activeStampEnabled ? makeSnapshot(at: Date()) : nil
        let profile = CaptureProfileTag(id: stampProfiles.selected.id, name: stampProfiles.selected.name,
            organizationID: isBusiness ? stampProfiles.selectedID : nil, scope: isBusiness ? "organization" : "local")
        camera.startRecording(saveToPhotos: saveToPhotos, snapshot: snapshot, profile: profile, businessTarget: target)
    }

    private func capturePhoto() {
        guard ensureLocationProfileReady() else { return }
        guard !camera.isCapturing else { return }
        let isBusiness = stampProfiles.isOrganizationSelected
        let target: BusinessCaptureTarget?
        let photoLibraryCopy: Bool
        if isBusiness {
            guard let userID = businessIdentity.userID, businessIdentity.emailVerified else {
                businessCaptureNotice = "Entre novamente na sua conta para capturar pela organização."
                return
            }
            guard stampProfiles.organizationIdentityUserID == userID,
                  let provider = stampProfiles.organizationStorageProviders[stampProfiles.selectedID],
                  let storageIdentity = stampProfiles.organizationStorageIdentities[stampProfiles.selectedID] else {
                businessCaptureNotice = "Não foi possível confirmar o armazenamento da organização. Atualize a conexão e tente novamente."
                return
            }
            let devicePolicy = BusinessDeviceCapturePolicy.freeze(userID: userID, organizationID: stampProfiles.selectedID,
                keepOriginal: keepArchiveOriginal, personalDestinations: !archiveDestinations.isEmpty,
                personalPhotosFallback: effectiveLocalStorage)
            photoLibraryCopy = devicePolicy.saveToPhotos
            target = BusinessCaptureTarget(organizationID: stampProfiles.selectedID, userID: userID, keepsOriginal: keepArchiveOriginal,
                provider: provider, storageIdentity: storageIdentity, keepDeviceCopy: devicePolicy.keepDeviceCopy,
                expectsPersonalQueue: devicePolicy.expectsPersonalQueue,
                expectsPhotoLibraryCopy: devicePolicy.expectsPhotoLibraryCopy)
        } else { target = nil; photoLibraryCopy = effectiveLocalStorage }
        let snapshot = activeStampEnabled ? makeSnapshot(at: Date()) : nil
        let archivePlan: CloudDeliveryPlan?
        if let target { archivePlan = businessPersonalArchivePlan(target: target) }
        else { archivePlan = currentArchivePlan }
        camera.capture(snapshot: snapshot, aspect: PhotoAspect(rawValue: photoAspect) ?? .standard,
                       saveToPhotos: photoLibraryCopy,
                       style: MomentraPhotoStyle(rawValue: photoStyle) ?? .natural,
                       styleAdjustments: PhotoStyleAdjustments(tone: styleTone, color: styleColor, palette: stylePalette),
                       profile: CaptureProfileTag(id: stampProfiles.selected.id, name: stampProfiles.selected.name,
                                                  organizationID: isBusiness ? stampProfiles.selectedID : nil,
                                                  scope: isBusiness ? "organization" : "local"),
                       personalProfileID: stampProfiles.personalID, archivePlan: archivePlan, businessTarget: target, sessionID: captureSessionID,
                       mirrorFrontPhoto: mirrorFrontPhoto)
        if camera.isCapturing { sessionStartedCount += 1 }
    }

    private var archiveDestinations: [CloudDeliveryPlan.Destination] {
        archiveAccounts.accounts.filter(\.enabled).map(\.id)
    }

    private var effectiveLocalStorage: Bool { keepArchiveLocal || archiveDestinations.isEmpty }

    private var frontHighResolutionAllowed: Bool {
        let photosCopy: Bool
        if stampProfiles.isOrganizationSelected {
            guard let userID = businessIdentity.userID, businessIdentity.emailVerified,
                  stampProfiles.organizationIdentityUserID == userID,
                  stampProfiles.organizationStorageProviders[stampProfiles.selectedID] != nil,
                  stampProfiles.organizationStorageIdentities[stampProfiles.selectedID] != nil else { return false }
            photosCopy = BusinessDeviceCapturePolicy.freeze(userID: userID, organizationID: stampProfiles.selectedID,
                keepOriginal: keepArchiveOriginal, personalDestinations: !archiveDestinations.isEmpty,
                personalPhotosFallback: effectiveLocalStorage).saveToPhotos
        } else { photosCopy = effectiveLocalStorage }
        return FrontHighResolutionPolicy.allows(photoMode: mode == .photo,
            standardAspect: photoAspect == PhotoAspect.standard.rawValue, photosCopy: photosCopy)
    }

    private var currentArchivePlan: CloudDeliveryPlan? {
        CloudDeliveryPlan(keepLocal: effectiveLocalStorage, destinations: archiveDestinations, keepOriginal: keepArchiveOriginal)
    }

    private func businessPersonalArchivePlan(target: BusinessCaptureTarget) -> CloudDeliveryPlan? {
        CloudDeliveryPlan(keepLocal: true, destinations: archiveDestinations, keepOriginal: keepArchiveOriginal,
                          organizationDedup: .init(organizationID: target.organizationID, userID: target.userID))
    }

    private func applyArchivePolicy(keepLocal: Bool, destination: CloudDeliveryPlan.Destination? = nil,
                                    enabled: Bool = false) {
        guard pendingArchivePolicy == nil else { return }
        var destinations = archiveDestinations
        if let destination {
            destinations.removeAll { $0 == destination }
            if enabled { destinations.append(destination) }
        }
        guard let proposed = CloudDeliveryPlan(keepLocal: keepLocal || destinations.isEmpty,
                                               destinations: destinations, keepOriginal: keepArchiveOriginal) else { return }
        pendingArchivePolicy = proposed
        archivePolicyNotice = nil
        let sync = publishCaptureContext()
        Task { @MainActor in
            if let sync, !(await sync.value) {
                pendingArchivePolicy = nil
                archivePolicyNotice = "Não foi possível atualizar os destinos da câmera bloqueada. Tente novamente."
                return
            }
            do {
                if let destination { try archiveAccounts.setEnabled(enabled, for: destination) }
                keepArchiveLocal = proposed.keepLocal
            } catch {
                archivePolicyNotice = "Não foi possível alterar o destino."
            }
            pendingArchivePolicy = nil
            publishCaptureContext()
        }
    }

    private func connectArchive(_ provider: CloudDeliveryPlan.Provider) {
        guard let window = Self.presentingController()?.view.window else {
            archiveNotice = "Não foi possível abrir a autenticação."
            archiveConnectionError = archiveNotice
            return
        }
        connectingArchive = true
        archiveNotice = nil
        Task {
            defer { connectingArchive = false }
            do {
                try await archiveAccounts.connect(provider, presenting: window)
                archiveNotice = provider == .oneDrive ? "Conta OneDrive conectada." : "Conta Google Drive conectada."
            }
            catch {
                archiveNotice = (error as? CloudArchiveOAuth.Failure)?.errorDescription
                    ?? "Não foi possível conectar a conta. Confira a conexão e tente novamente."
                if let failure = error as? CloudArchiveOAuth.Failure, case .cancelled = failure { return }
                archiveConnectionError = archiveNotice
            }
        }
    }

    private func retryCloudCaptures() {
        guard scenePhase == .active, cloudPass == nil else { return }
        let businessUser = businessIdentity.userID
        let businessVerified = businessIdentity.emailVerified
        lastCloudAttempt = Date()
        cloudBackgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Sincronizar capturas do Photomark") {
            Task { @MainActor in
                cloudPass?.cancel()
                endCloudBackgroundTime()
            }
        }
        cloudPass = Task { @MainActor in
            defer {
                endCloudBackgroundTime()
                cloudPass = nil
            }
            await BusinessLegacyImportCoordinator.shared.stageIfReady()
            guard !Task.isCancelled else { return }
            async let personal = CloudArchiveDelivery.shared.drain()
            async let business = BusinessArchiveDelivery.shared.drain()
            let (personalStatus, businessStatus) = await (personal, business)
            // A personal destination using the same account must wait until the
            // organization copy is verified before it can be marked duplicate.
            // Retry after both concurrent queues finish so it is not left
            // pending until the next app lifecycle or background task.
            if let personalStatus, personalStatus.pending > 0,
               let businessStatus, businessStatus.pending == 0, !businessStatus.needsAttention,
               let retried = await CloudArchiveDelivery.shared.drain() {
                archiveStatus = retried
            } else if let personalStatus {
                archiveStatus = personalStatus
            }
            if businessIdentity.userID == businessUser && businessIdentity.emailVerified == businessVerified {
                if let businessStatus { businessArchiveStatus = businessStatus }
            } else {
                businessArchiveStatus = BusinessArchiveDelivery.Summary()
            }
            if !Task.isCancelled, businessIdentity.userID == businessUser, businessIdentity.emailVerified,
               let businessStatus, !businessStatus.cleanupCandidates.isEmpty {
                _ = await BusinessCloudOnlyRelease.shared.drain(businessStatus.cleanupCandidates)
            }
        }
    }

    private func endCloudBackgroundTime() {
        let identifier = cloudBackgroundTime
        guard identifier != .invalid else { return }
        cloudBackgroundTime = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }

    private func showShutterFeedback() {
        guard scenePhase == .active, mode == .photo, !showSettings, !showOriginals, !showAspectPanel, !showSupportPanel, !reduceMotion else { return }
        shutterFeedbackTask?.cancel()
        shutterOpacity = 0.35
        shutterFeedbackTask = Task {
            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
            withAnimation(.easeOut(duration: 0.10)) { shutterOpacity = 0 }
        }
    }

    private func setSupportPanel(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
            showSupportPanel = visible
        }
    }

    private func showCapturedPhoto(_ capture: CameraService.CapturePreview) {
        guard capture.sessionID == captureSessionID else {
            refreshGalleryThumbnail()
            return
        }
        finishPhotoFlight()
        if capture.sessionID == captureSessionID {
            sessionCaptureFiles.append(capture.file)
            sessionCaptureCount = sessionCaptureFiles.count
            let thumbnail = capture.image.preparingThumbnail(of: CGSize(width: 160, height: 160)) ?? capture.image
            sessionCaptures.insert(.init(image: thumbnail, file: capture.file), at: 0)
            if sessionCaptures.count > 3 { sessionCaptures.removeLast() }
        }
        galleryThumbnailRevision = UUID()
        guard scenePhase == .active, mode == .photo, !showSettings, !showOriginals, !showAspectPanel,
              !reduceMotion, !galleryThumbnailFrame.isEmpty else {
            galleryThumbnail = capture
            return
        }
        photoFlight = PhotoFlight(capture: capture)
    }

    private func showProcessedPhoto(_ capture: CameraService.CapturePreview) {
        let id = capture.file.deletingPathExtension().lastPathComponent
        guard let index = sessionCaptureFiles.firstIndex(where: { $0.deletingPathExtension().lastPathComponent == id }) else {
            // A preview may not have been decodable, or it may belong to an earlier session.
            if capture.sessionID == captureSessionID { showCapturedPhoto(capture) }
            else { refreshGalleryThumbnail() }
            return
        }
        sessionCaptureFiles[index] = capture.file
        if let previewIndex = sessionCaptures.firstIndex(where: { $0.file.deletingPathExtension().lastPathComponent == id }) {
            let thumbnail = capture.image.preparingThumbnail(of: CGSize(width: 160, height: 160)) ?? capture.image
            sessionCaptures[previewIndex] = .init(image: thumbnail, file: capture.file, sessionID: capture.sessionID)
        }
        // A slower earlier capture must not replace the latest one in the camera button.
        guard index == sessionCaptureFiles.count - 1 else { return }
        if photoFlight?.capture.file.deletingPathExtension().lastPathComponent == id { finishPhotoFlight() }
        galleryThumbnailRevision = UUID()
        galleryThumbnail = capture
    }

    private func finishPhotoFlight() {
        if let flight = photoFlight { galleryThumbnail = flight.capture }
        photoFlight = nil
        photoLanded = false
        shutterOpacity = 0
    }

    private func endCaptureSession() {
        captureSessionID = UUID()
        sessionCaptures.removeAll()
        sessionCaptureFiles.removeAll()
        sessionCaptureCount = 0
        sessionStartedCount = 0
        finishPhotoFlight()
        refreshGalleryThumbnail()
    }

    private func refreshGalleryThumbnail() {
        let hidden = CloudThumbnailCache.hiddenCaptureIDs()
        let previousCount = sessionCaptureFiles.count
        sessionCaptureFiles.removeAll { hidden.contains($0.deletingPathExtension().lastPathComponent.uppercased()) }
        sessionCaptures.removeAll { hidden.contains($0.file.deletingPathExtension().lastPathComponent.uppercased()) }
        sessionStartedCount = max(0, sessionStartedCount - (previousCount - sessionCaptureFiles.count))
        sessionCaptureCount = sessionCaptureFiles.count
        let revision = UUID()
        galleryThumbnailRevision = revision
        Task {
            let capture = await Task.detached(priority: .utility) { () -> CameraService.CapturePreview? in
                guard let root = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false),
                      let source = CloudThumbnailCache.latestCapturePreview(root: root) else { return nil }
                return .init(image: UIImage(cgImage: source.image), file: source.file)
            }.value
            if galleryThumbnailRevision == revision, photoFlight == nil { galleryThumbnail = capture }
        }
    }

    private func openStampEditor(_ section: StampLayoutEditor.Element) {
        FotomarcoHaptics.play(.buttons)
        guard !stampProfiles.isOrganizationSelected else { showOrganizationReadOnly = true; return }
        stampEditorDetent = .large
        stampEditorSection = section
    }

    private var liveStamp: some View {
        HStack(spacing: 0) {
            if stampProfiles.selected.layout.horizontal == "right" { Spacer(minLength: 0) }
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                LiveStampView(snapshot: makeSnapshot(at: timeline.date),
                              editMap: { openStampEditor(.map) },
                              editInformation: { openStampEditor(.information) },
                                                  editLogo: { openStampEditor(.logo) })
            }.frame(maxWidth: stampProfiles.selected.layout.horizontal == "auto" ? .infinity : 280)
            if stampProfiles.selected.layout.horizontal == "left" { Spacer(minLength: 0) }
        }.padding(.horizontal, 16)
            .padding(.top, stampProfiles.selected.layout.position == "top" ? 12 : 0)
            .padding(.bottom, stampProfiles.selected.layout.position == "top" ? 0 : 12)
    }

    private static func presentingController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var controller = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        return controller
    }

    private var cameraSurfaceVisible: Bool {
        scenePhase == .active && !showLaunchMark && !showSettings && !showCameraOptions && stampEditorSection == nil && !showOriginals && !showMap && !showSupportPanel &&
            !showAspectPanel && !showSettingsImport && selectedRecognizedText == nil && cameraShare == nil
    }

    private var keepsCameraDisplayAwake: Bool {
        let cameraVisible = !showSettings && !showOriginals && !showMap && stampEditorSection == nil &&
            !showSettingsImport && selectedRecognizedText == nil && cameraShare == nil &&
            locationProfile == nil && !showingLocationScopeRepair && sharedPhotoRequest == nil
        return CameraAwakePolicy.keepsDisplayAwake(sceneActive: scenePhase == .active,
            cameraVisible: cameraVisible, recording: camera.isRecording || camera.isFinishingRecording)
    }

    private var hasLeftCaptureScreen: Bool {
        showSettings || showCameraOptions || showingCameraProfiles || stampEditorSection != nil || showOriginals || showMap ||
            showSupportPanel || showAspectPanel || showSettingsImport || selectedRecognizedText != nil ||
            cameraShare != nil || locationProfile != nil || showingLocationScopeRepair
    }

    private struct RecognitionDemand: Equatable {
        let qr: Bool
        let text: Bool
    }

    private var recognitionDemand: RecognitionDemand {
        let scanning = cameraSurfaceVisible && !camera.isSwitching && !camera.isRecording && !camera.isFinishingRecording
        return RecognitionDemand(qr: scanning && scanQR, text: scanning && scanText)
    }

    private var wantsPressure: Bool {
        cameraSurfaceVisible && activeStampEnabled && stampProfiles.selected.layout.showsInformation
    }

    private var canConsultForecast: Bool {
        scenePhase == .active && gpsEnabled && activeStampEnabled && stampProfiles.selected.layout.showsInformation &&
            stampProfiles.selected.layout.showsForecast
    }

    private func makeSnapshot(at date: Date) -> StampSnapshot {
        let profile = stampProfiles.selected
        let names = [profile.effectiveLogoName] + profile.additionalLogoNames
        let mainLogo = names == loadedLogoNames ? logo : ProfileLogoStore.load(profile.effectiveLogoName)
        let additional = names == loadedLogoNames ? extraLogos : profile.additionalLogoNames.map { ProfileLogoStore.load($0) }
        return StampSnapshot(capturedAt: date, gpsEnabled: gpsEnabled,
            mapEnabled: profile.layout.showsMap, addressEnabled: profile.layout.showsAddress,
            cachedAddress: addressPreview.current(for: location.location, at: date), title: "", note: profile.note,
            logo: mainLogo, extraLogos: additional, logoCorner: "auto", compact: profile.layout.compact,
            position: profile.layout.position, horizontal: profile.layout.horizontal,
            longDate: profile.layout.dateFormat == "long", fontStyle: profile.layout.fontStyle,
            mapScale: profile.layout.mapScale, mapCorner: "auto",
            pressure: pressure.sample, forecast: canConsultForecast ? weather.current(location: location.location, at: date) : nil,
            location: location.location, heading: location.heading, layout: profile.layout)
    }

    @discardableResult
    private func publishCaptureContext() -> Task<Bool, Never>? {
        guard #available(iOS 18.0, *), launchProfile.canCapture else { return nil }
        let plan = pendingArchivePolicy ?? currentArchivePlan
        let layout = stampProfiles.selected.layout
        let hasLogo = !stampProfiles.selected.effectiveLogoName.isEmpty ||
            stampProfiles.selected.additionalLogoNames.contains(where: { !$0.isEmpty })
        let needsUnlockedStamp = activeStampEnabled &&
            ((layout.showsLogo && hasLogo) || (gpsEnabled && (layout.showsMap || layout.showsAddress || layout.showsForecast)))
        let context = MomentraCaptureContext(stampEnabled: activeStampEnabled, gpsEnabled: gpsEnabled,
            title: "", note: LockedCaptureMetadata.safeNote(stampProfiles.selected.note),
            compact: stampProfiles.selected.layout.compact, position: stampProfiles.selected.layout.position,
            horizontal: stampProfiles.selected.layout.horizontal, longDate: stampProfiles.selected.layout.dateFormat == "long",
            fontStyle: stampProfiles.selected.layout.fontStyle, aspect: photoAspect,
            saveToPhotos: plan?.keepLocal ?? effectiveLocalStorage,
            profileID: stampProfiles.selected.id, profileName: LockedCaptureMetadata.safeProfileName(stampProfiles.selected.name),
            cloudOwnerHash: nil,
            layoutData: (try? JSONEncoder().encode(stampProfiles.selected.layout.lockedCaptureLayout())).flatMap { $0.count <= 2000 ? $0 : nil },
            hasLogo: hasLogo,
            archivePlan: plan, hapticFocusIntensity: FotomarcoHaptics.intensity(.focus),
            requiresUnlockedProfileResolution: profileLocations.hasEnabledAreas || stampProfiles.isOrganizationSelected,
            profileScope: stampProfiles.selectedScope.rawValue, requiresUnlockedStampCompletion: needsUnlockedStamp,
            showsGrid: showGrid,
            mirrorFrontPhoto: mirrorFrontPhoto)
        let previous = captureContextTask
        let publish = Task { @MainActor in
            if let previous { _ = await previous.value }
            do {
                try await MomentraCaptureIntent.updateAppContext(context)
                return true
            } catch {
                return false
            }
        }
        captureContextTask = publish
        return publish
    }

    private func handleHardwareCapture() {
        guard !showLaunchMark, profileCaptureAllowed, camera.ready,
              !camera.isCapturing, !camera.isSwitching, !camera.isFinishingRecording else { return }
        if mode == .video {
            if camera.isRecording { stopVideoWithFeedback() } else { startVideoRecording() }
        } else if countdown > 0 {
            cancelCountdown()
        } else {
            schedulePhoto()
        }
    }

    private func stopVideoWithFeedback() {
        guard camera.isRecording, !camera.isFinishingRecording else { return }
        FotomarcoHaptics.play(.stopVideo)
        camera.stopRecording()
    }

    private var canPreviewAddress: Bool {
        scenePhase == .active && gpsEnabled && activeStampEnabled && stampProfiles.selected.layout.showsAddress
    }

    private func refreshAddress() { addressPreview.update(location: location.location, enabled: canPreviewAddress) }

    private func setLogo(_ name: String, for profileID: UUID) {
        stampProfiles.setLogo(name, for: profileID)
    }

    private func refreshLogo() {
        let profile = stampProfiles.selected
        logo = ProfileLogoStore.load(profile.effectiveLogoName)
        extraLogos = profile.additionalLogoNames.map { ProfileLogoStore.load($0) }
        loadedLogoNames = [profile.effectiveLogoName] + profile.additionalLogoNames
    }

    private func apply(_ transfer: SettingsTransfer) {
        let s = transfer.settings
        guard let h = s.profiles["HAMOA"], let p = s.profiles["PIRESCO"], let personal = s.profiles["PESSOAL"] else { return }
        hamoaTitle = h.title; hamoaNote = h.note
        pirescoTitle = p.title; pirescoNote = p.note
        pessoalTitle = personal.title; pessoalNote = personal.note
        profile = s.profile
        let selectedImport = s.profiles[s.profile] ?? h
        stampProfiles.setNote(selectedImport.note)
        stampEnabled = s.stamp; gpsEnabled = s.gps; mapEnabled = s.map
        if let size = s.size { stampSize = size }
        if let position = s.position { stampPosition = position }
        if let corner = s.timestampCorner {
            stampPosition = corner.hasPrefix("top-") ? "top" : "bottom"
            stampHorizontal = corner.hasSuffix("-left") ? "left" : "right"
        }
        if let format = s.timestampFormat { dateFormat = format }
        if let font = s.timestampFont { stampFont = font }
        if let scale = s.mapScale { mapScale = scale }
        if let corner = s.mapCorner { mapCorner = corner }
        if let corner = s.logoCorner { logoCorner = corner }
        photoAspect = s.aspectRatio
    }
}

private struct CameraHardwareCaptureModifier: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onCameraCaptureEvent(isEnabled: enabled) { event in
                if event.phase == .ended { action() }
            }
        } else {
            content
        }
    }
}

private struct LiveStampView: View {
    let snapshot: StampSnapshot
    let editMap: () -> Void
    let editInformation: () -> Void
    let editLogo: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if snapshot.mapEnabled, snapshot.location != nil {
                StampMapPreview(snapshot: snapshot, markerSize: 13)
                .frame(width: (snapshot.mapScale == "small" ? 60 : snapshot.mapScale == "large" ? 100 : 80) * snapshot.layout.mapSize * snapshot.layout.combinedSize,
                       height: (snapshot.mapScale == "small" ? 75 : snapshot.mapScale == "large" ? 125 : 100) * snapshot.layout.mapSize * snapshot.layout.combinedSize)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay { Color.clear.contentShape(Rectangle()).onTapGesture(perform: editMap) }
                .accessibilityLabel("Editar mapa")
            }
            if snapshot.layout.showsInformation {
            VStack(alignment: snapshot.layout.textAlignment == "right" ? .trailing : snapshot.layout.textAlignment == "center" ? .center : .leading, spacing: 2) {
                ForEach(snapshot.informationLines(address: snapshot.addressEnabled && snapshot.location != nil ? snapshot.cachedAddress ?? "Buscando endereço…" : nil), id: \.self) { line in
                    Text(line).font(.system(size: (snapshot.compact ? 10 : 12) * snapshot.layout.informationSize * snapshot.layout.combinedSize, weight: .medium)).lineLimit(1).minimumScaleFactor(0.35)
                        .fontDesign(snapshot.fontStyle == "mono" ? .monospaced : snapshot.fontStyle == "serif" ? .serif : .default)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: editInformation)
            }
            Spacer(minLength: 0)
            if snapshot.layout.showsLogo, let logo = snapshot.logo {
                Image(uiImage: logo).resizable().scaledToFit().frame(width: 38 * snapshot.layout.logoSize * snapshot.layout.combinedSize,
                                                                 height: 38 * snapshot.layout.logoSize * snapshot.layout.combinedSize)
                    .accessibilityLabel("Editar logotipo")
                    .contentShape(Rectangle())
                    .onTapGesture(perform: editLogo)
            }
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}
