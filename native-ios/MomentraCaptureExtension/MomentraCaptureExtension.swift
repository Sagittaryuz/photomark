import AVFoundation
import AVKit
import ExtensionKit
import LockedCameraCapture
import SwiftUI

@main
struct MomentraCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockedCameraScreen(session: session)
                .environment(\.locale, PhotomarkLocalization.locale)
        }
    }
}

private struct LockedCameraScreen: View {
    @StateObject private var camera = LockedCameraModel()
    @State private var location = LockedLocation()
    @State private var context: MomentraCaptureContext?
    @State private var contextLoaded = false
    let session: LockedCameraCaptureSession

    @State private var rawContext: MomentraCaptureContext?
    @State private var aspect: PhotoAspect = .standard
    @State private var openingApplication = false
    @State private var showOptions = false
    @State private var showGrid = false
    @State private var mirrorFrontPhoto = false
    @State private var optionsDetent: PresentationDetent = PhotomarkControlMetrics.compactTray
    @State private var timerSeconds = 0
    @State private var countdown = 0
    @State private var countdownTask: Task<Void, Never>?
    @State private var flash: AVCaptureDevice.FlashMode = .off
    @State private var wordmarkBottom: CGFloat = 45
    @State private var shutterTop: CGFloat = 0
    @State private var shutterCenterX: CGFloat?

    private var cameraOptionsActive: Bool {
        flash != .off || timerSeconds > 0 || aspect != .standard || showGrid || mirrorFrontPhoto
    }

    var body: some View {
        GeometryReader { geometry in
            let diameter = min(94, geometry.size.width * 0.25)
            let controlsInset = max(28, geometry.size.width * 0.08)
            let frame = aspect.previewFrame(in: geometry.size, top: wordmarkBottom,
                bottom: shutterTop > wordmarkBottom ? shutterTop : geometry.size.height - 150)
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreview(session: camera.session, device: camera.activeDevice,
                              onCaptureRotation: camera.updateCaptureRotation, focus: camera.focus,
                              focusHapticIntensity: rawContext?.hapticFocusIntensity)
                    .frame(width: frame.width, height: frame.height).clipped()
                    .overlay { if showGrid { CameraGrid().allowsHitTesting(false) } }
                    .overlay(alignment: context?.position == "top" ? .top : .bottom) {
                        stampPreview.allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottom) {
                        if contextLoaded && context == nil {
                            Text("Sem perfil ou carimbo · confirme após desbloquear")
                                .font(.caption.weight(.medium)).multilineTextAlignment(.center)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.black.opacity(0.75), in: Capsule())
                                .padding(8).allowsHitTesting(false)
                        }
                    }
                    .position(x: frame.midX, y: frame.midY)
                VStack(spacing: 0) {
                    cameraHeader
                    Spacer(minLength: 8)
                    if countdown > 0 {
                        Text("\(countdown)").font(.system(size: 56, weight: .bold, design: .rounded))
                            .shadow(radius: 6).accessibilityLabel("Temporizador em andamento")
                        Spacer(minLength: 8)
                    }
                    CameraZoomStrip(presets: camera.zoomOptions, zoom: camera.selectedZoom,
                                    shutterCenterX: shutterCenterX, select: camera.setZoom)
                        .padding(.bottom, 16)
                    HStack {
                        Button { showOptions = true } label: {
                            CameraOptionsControlLabel(active: cameraOptionsActive)
                        }
                        .disabled(camera.capturing || countdown > 0 || openingApplication)
                        .accessibilityLabel("Opções da câmera")
                        .accessibilityValue(cameraOptionsActive ? "Ajustes ativos" : "Sem ajustes ativos")
                        .frame(width: 70)
                        Spacer(minLength: 0)
                        Button(action: requestCapture) {
                            Circle().fill(.white).frame(width: diameter - 14, height: diameter - 14)
                                .frame(width: diameter, height: diameter)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .onGeometryChange(for: CGRect.self) { proxy in
                                    proxy.frame(in: .named("MomentraCamera"))
                                } action: { rect in
                                    shutterTop = rect.minY - 1.5
                                    shutterCenterX = rect.midX
                                }
                        }
                        .disabled(!camera.ready || camera.capturing || !contextLoaded || openingApplication)
                        .accessibilityLabel(countdown > 0 ? "Cancelar temporizador" : "Fotografar")
                        Spacer(minLength: 0)
                        Button { openApplication(destination: LockedCameraLaunchRoute.camera) } label: {
                            CameraProfileControlLabel().accessibilityHidden(true).frame(width: 70)
                        }
                        .disabled(openingApplication || camera.capturing || countdown > 0)
                        .accessibilityLabel("Abrir câmera completa")
                        .accessibilityHint("Desbloqueia o iPhone para verificar o perfil pela localização")
                        .frame(width: CameraProfileBadge.circleDiameter)
                    }
                    .padding(.horizontal, controlsInset)
                    .padding(.bottom, 16)
                    .offset(y: 6)
                    HStack(spacing: 10) {
                        Button { openApplication(destination: LockedCameraLaunchRoute.gallery) } label: {
                            // This image is only from a capture in the current locked session.
                            Group {
                                if let thumbnail = camera.sessionThumbnail {
                                    Image(uiImage: thumbnail).resizable().scaledToFill()
                                } else {
                                    CameraGalleryPlaceholder()
                                }
                            }.frame(width: 52, height: 52).clipShape(Circle())
                        }
                        .disabled(openingApplication || camera.capturing || countdown > 0)
                        .accessibilityLabel("Galeria")
                        .accessibilityHint("Desbloqueia o iPhone para abrir suas fotos")
                        .accessibilityIdentifier("lockedCamera.gallery")
                        Spacer(minLength: 0)
                        lockedModePicker
                        Spacer(minLength: 0)
                        Button { flash = .off; camera.flipCamera() } label: {
                            Image(systemName: "camera.rotate").font(.title2).frame(width: 52, height: 52)
                                .background(.white.opacity(0.10), in: Circle())
                        }
                        .disabled(!camera.ready || camera.capturing || countdown > 0)
                        .accessibilityLabel("Trocar câmera")
                    }
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
                    .background(Color.black)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                if showOptions {
                    Button { showOptions = false } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar painel")
                }
            }.coordinateSpace(name: "MomentraCamera")
        }
        .preferredColorScheme(.dark)
        .onCameraCaptureEvent { event in
            if event.phase == .ended { requestCapture() }
        }
        .task {
            rawContext = try? await MomentraCaptureIntent.appContext
            aspect = PhotoAspect(rawValue: rawContext?.aspect ?? "") ?? .standard
            showGrid = rawContext?.showsGrid ?? false
            mirrorFrontPhoto = rawContext?.mirrorFrontPhoto ?? false
            context = LockedProfileResolutionPolicy.verifiedCaptureContext(rawContext)
            contextLoaded = true
            // GPS is an independent capture preference; it is never used to
            // infer an unverified profile or choose a cloud destination.
            location.startIfAuthorized(rawContext?.gpsEnabled == true)
            camera.start()
        }
        .onDisappear { countdownTask?.cancel(); camera.stop(); location.stop() }
        .sheet(isPresented: $showOptions) { cameraOptionsTray }
        .alert("Photomark", isPresented: Binding(get: { camera.error != nil }, set: { if !$0 { camera.error = nil } })) {
            Button("OK", role: .cancel) { camera.error = nil }
        } message: { Text(camera.error ?? "") }
    }

    private var cameraHeader: some View {
        HStack(spacing: 4) {
            Button {
                flash = flash == .off ? .auto : flash == .auto ? .on : .off
            } label: {
                Image(systemName: flash == .off ? "bolt.slash.fill" : flash == .auto ? "bolt.badge.a" : "bolt.fill")
                    .font(.title2).foregroundStyle(flash == .off ? Color.white : Color.yellow)
                    .frame(width: 44, height: 44)
            }.disabled(camera.activeDevice?.hasFlash != true || camera.capturing || countdown > 0)
                .accessibilityLabel("Flash")
            Menu {
                Button("Desligado") { timerSeconds = 0 }
                Button("3 segundos") { timerSeconds = 3 }
                Button("10 segundos") { timerSeconds = 10 }
            } label: {
                VStack(spacing: 0) {
                    Image(systemName: "timer").font(.title2)
                    if timerSeconds > 0 { Text("\(timerSeconds)s").font(.caption2) }
                }.frame(width: 44, height: 44)
            }.disabled(countdown > 0).accessibilityLabel("Temporizador")
            Spacer(minLength: 4)
            PhotomarkCameraWordmark().fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("MomentraCamera")).maxY }
                action: { wordmarkBottom = $0 }
                .frame(minHeight: 44)
            Spacer(minLength: 4)
            Menu {
                ForEach(PhotoAspect.allCases, id: \.self) { choice in
                    Button(choice.rawValue) { aspect = choice }
                }
            } label: {
                Text(aspect.rawValue).font(.system(size: 17, weight: .semibold)).monospacedDigit().frame(width: 44, height: 44)
            }.disabled(camera.capturing || countdown > 0).accessibilityLabel("Proporção da foto")
            Button { openApplication(destination: LockedCameraLaunchRoute.settings) } label: {
                Image(systemName: "gearshape.fill").font(.title2).frame(width: 44, height: 44)
            }
            .disabled(camera.capturing || countdown > 0 || openingApplication)
            .accessibilityLabel("Configurações")
            .accessibilityHint("Desbloqueia o iPhone para abrir as configurações")
        }.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 6)
            .frame(maxWidth: 420).frame(maxWidth: .infinity)
    }

    private var lockedModePicker: some View {
        let available = !openingApplication && !camera.capturing && countdown == 0
        return SlidingCapsule(selectedRight: true, canSelectLeft: available, canSelectRight: available,
                              selectionChanged: { if !$0 { openApplication(destination: LockedCameraLaunchRoute.video) } },
                              height: 48) { _ in
            HStack(spacing: 0) {
                Button { openApplication(destination: LockedCameraLaunchRoute.video) } label: {
                    Text("VÍDEO").foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity).frame(height: 48).contentShape(Rectangle())
                }
                .disabled(!available)
                .accessibilityHint("Abre a câmera de vídeo após desbloquear o iPhone")
                Text("FOTO").foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .accessibilityAddTraits(.isSelected)
            }
            .font(.subheadline.weight(.medium))
        }
        .frame(maxWidth: 220)
    }

    private var cameraOptionsTray: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    Button { showOptions = false } label: {
                        Text("Fechar")
                            .font(PhotomarkControlMetrics.headerActionFont)
                            .padding(.horizontal, 14)
                            .frame(minHeight: PhotomarkControlMetrics.controlHeight)
                            .modifier(GalleryControlSurface(rounded: true))
                    }.buttonStyle(.plain)
                }.padding(.horizontal, 16).padding(.top, 12)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 20) {
                        Button {
                            flash = flash == .off ? .auto : flash == .auto ? .on : .off
                        } label: {
                            CameraOptionLabel(title: "Flash", symbol: flash == .off ? "bolt.slash.fill" : "bolt.fill", active: flash != .off)
                        }.disabled(camera.activeDevice?.hasFlash != true || camera.capturing || countdown > 0)
                        Menu {
                            Button("Desligado") { timerSeconds = 0 }
                            Button("3 segundos") { timerSeconds = 3 }
                            Button("10 segundos") { timerSeconds = 10 }
                        } label: { CameraOptionLabel(title: "Timer", symbol: "timer", active: timerSeconds > 0) }
                        .disabled(camera.capturing || countdown > 0 || openingApplication)
                        Menu {
                            ForEach(PhotoAspect.allCases, id: \.self) { choice in
                                Button(choice.rawValue) { aspect = choice }
                            }
                        } label: { CameraOptionLabel(title: "Proporção", symbol: "aspectratio", active: aspect != .standard) }
                        .disabled(camera.capturing || countdown > 0 || openingApplication)
                        Button { showGrid.toggle() } label: {
                            CameraOptionLabel(title: "Grade", symbol: "grid", active: showGrid)
                        }
                        .accessibilityValue(showGrid ? "Ativada" : "Desativada")
                        Button { mirrorFrontPhoto.toggle() } label: {
                            CameraOptionLabel(title: "Espelhar frontal", symbol: "arrow.left.and.right", active: mirrorFrontPhoto)
                        }
                        .disabled(camera.capturing || countdown > 0 || openingApplication)
                        .accessibilityLabel("Espelhar câmera frontal")
                        .accessibilityValue(mirrorFrontPhoto ? "Ativado" : "Desativado")
                    }.padding(.horizontal, 16).padding(.top, 8)
                    Text("Alterações de grade e espelhamento valem nesta sessão. Outras opções ficam disponíveis ao desbloquear o iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.top, 16)
                    Button("Abrir câmera completa") {
                        showOptions = false
                        openApplication(destination: LockedCameraLaunchRoute.camera)
                    }
                    .accessibilityHint("Desbloqueia o iPhone para acessar todas as opções")
                    .disabled(openingApplication || camera.capturing || countdown > 0)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .background(Color.clear)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([PhotomarkControlMetrics.compactTray, .medium, .large], selection: $optionsDetent)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .presentationBackground {
            if #available(iOS 26, *) { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 30)) }
            else { Rectangle().fill(.ultraThinMaterial) }
        }
        .presentationBackgroundInteraction(.enabled)
    }

    private func openApplication(destination: String) {
        guard !openingApplication else { return }
        openingApplication = true
        Task { @MainActor in
            defer { openingApplication = false }
            let activity = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
            activity.userInfo = [LockedCameraLaunchRoute.destinationKey: destination]
            // The OS owns authentication. Its API reports failed authentication
            // without distinguishing a cancellation from a failed attempt.
            do {
                try await session.openApplication(for: activity)
            } catch let failure as LockedCameraCaptureSession.ApplicationLaunchError {
                switch failure {
                case .authenticationFailed:
                    camera.error = "Desbloqueie o iPhone para continuar no Photomark."
                case .applicationNotFound:
                    camera.error = "Não foi possível encontrar o Photomark. Abra o aplicativo novamente."
                case .unknown:
                    camera.error = "Não foi possível abrir o Photomark. Tente novamente."
                @unknown default:
                    camera.error = "Não foi possível abrir o Photomark. Tente novamente."
                }
            } catch {
                camera.error = "Não foi possível abrir o Photomark. Tente novamente."
            }
        }
    }

    private func requestCapture() {
        guard LockedCameraCapturePolicy.canRequest(ready: camera.ready, capturing: camera.capturing,
            contextLoaded: contextLoaded, openingApplication: openingApplication,
            showingOptions: showOptions) else { return }
        if countdown > 0 {
            countdownTask?.cancel()
            countdown = 0
        } else if timerSeconds > 0 {
            countdown = timerSeconds
            countdownTask = Task { @MainActor in
                while countdown > 0 {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    countdown -= 1
                }
                takePhoto()
            }
        } else {
            takePhoto()
        }
    }

    @ViewBuilder
    private var stampPreview: some View {
        if let context, context.stampEnabled {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let layout = context.layoutData.flatMap { try? JSONDecoder().decode(StampLayout.self, from: $0) } ?? StampLayout()
                if layout.template.hasFixedRenderer {
                    let snapshot = StampSnapshot(capturedAt: timeline.date, gpsEnabled: context.gpsEnabled,
                                                 location: location.location, heading: location.heading, layout: layout)
                    if let image = StampRenderer.overlay(size: CGSize(width: 320, height: 140), snapshot: snapshot, map: nil, address: nil) {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 140)
                            .accessibilityLabel("Pré-visualização do carimbo")
                    }
                } else {
                VStack(alignment: .leading, spacing: 4) {
                    if !context.note.isEmpty { Text(context.note) }
                    Text(timeline.date, format: .dateTime.day().month().year().hour().minute().second())
                    if context.gpsEnabled, let fix = location.location,
                       abs(fix.timestamp.timeIntervalSince(timeline.date)) <= 60 {
                        Text(String(format: "Lat: %.6f  Lon: %.6f", fix.coordinate.latitude, fix.coordinate.longitude))
                    } else {
                        Text(context.gpsEnabled ? "Localização indisponível nesta captura" : "Localização desativada")
                    }
                }
                .font(context.compact ? .caption2 : .caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                }
            }.padding(.horizontal)
        }
    }

    private func takePhoto() {
        guard LockedCameraCapturePolicy.canRequest(ready: camera.ready, capturing: camera.capturing,
            contextLoaded: contextLoaded, openingApplication: openingApplication,
            showingOptions: showOptions) else { return }
        camera.capture(directory: session.sessionContentURL, context: context, location: location.location,
                       gpsEnabled: rawContext?.gpsEnabled == true,
                       heading: location.heading, aspect: aspect, flash: flash, mirrorFrontPhoto: mirrorFrontPhoto)
    }
}
