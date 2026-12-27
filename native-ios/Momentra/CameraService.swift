import AVFoundation
import Combine
import Photos
import SwiftUI
import ImageIO
import OSLog
import UniformTypeIdentifiers

final class CameraService: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate {
    private static let photoTiming = Logger(subsystem: "br.com.momentra", category: "PhotoPerformance")
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "br.com.momentra.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let recognitionOutput = AVCaptureVideoDataOutput()
    let recognition = LiveRecognitionEngine()
    let styledPreview = CameraStylePreviewRenderer()
    private var wantsRecognition = false
    private var wantsStyledPreview = false
    private var input: AVCaptureDeviceInput?
    private var microphoneInput: AVCaptureDeviceInput?
    private var configured = false
    private var wantsSession = false
    private var needsRearWideReset = false
    private var startingRecording = false
    private var stopRequested = false
    // Accessed on the session queue; the setting follows the current profile,
    // aspect and Photos-copy choice, never a late profile change.
    private var wantsHighResolutionFront = false
    private var highResolutionFrontActive = false
    private var highResolutionTransition: UUID?
    private var highResolutionFrontUnavailable = false
    private struct PhotoRequest {
        let settingsID: Int64
        let id: UUID
        let capturedAt: Date
        let requestedUptime: TimeInterval
        let snapshot: StampSnapshot?
        let aspect: PhotoAspect
        let style: MomentraPhotoStyle
        let styleAdjustments: PhotoStyleAdjustments
        let saveToPhotos: Bool
        let profile: CaptureProfileTag?
        let archivePlan: CloudDeliveryPlan?
        let businessTarget: BusinessCaptureTarget?
        let sessionID: UUID?
        let deferredPrepared: Bool
    }

    private struct StagedPhoto {
        let request: PhotoRequest
        let original: URL
        let root: URL
        let archiveQueued: Bool
        let businessQueued: Bool
    }

    private var pendingPhoto: PhotoRequest?
    private var pendingPhotoData: Data?
    private var pendingDeferredStored = false
    private let photoStagingQueue = DispatchQueue(label: "br.com.momentra.photo.staging", qos: .userInitiated)
    private let photoRenderQueue = DispatchQueue(label: "br.com.momentra.photo.render", qos: .utility)
    private var stagedPhotos: [StagedPhoto] = []
    private var renderingPhoto = false
    private var photoBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    @Published private(set) var processingPhotos = 0
    let capturedPhoto = PassthroughSubject<Void, Never>()
    private var pendingVideoSaveToPhotos = true
    private var pendingVideoSnapshot: StampSnapshot?
    @Published private(set) var processingVideos = 0
    private var captureRotation: CGFloat = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var ready = false
    @Published private(set) var isCapturing = false
    struct CapturePreview {
        let image: UIImage
        let file: URL
        let sessionID: UUID?
        init(image: UIImage, file: URL, sessionID: UUID? = nil) {
            self.image = image; self.file = file; self.sessionID = sessionID
        }
    }

    let completedPhoto = PassthroughSubject<CapturePreview, Never>()
    let stagedPhoto = PassthroughSubject<CapturePreview, Never>()
    @Published private(set) var isSwitching = false
    @Published private(set) var recordingStartedAt: ContinuousClock.Instant?
    var isRecording: Bool { recordingStartedAt != nil }
    @Published private(set) var isFinishingRecording = false
    @Published private(set) var videoAvailable = false
    @Published private(set) var zoomOptions: [CGFloat] = []
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var zoomRange: ClosedRange<CGFloat> = 1...1
    @Published private(set) var hasFlash = false
    @Published private(set) var availableFlashModes: [AVCaptureDevice.FlashMode] = [.off]
    @Published private(set) var activeDevice: AVCaptureDevice?
    @Published var flashMode: AVCaptureDevice.FlashMode = .off

#if FRONT_CAMERA_PROBE
    private var probeLastCapture: FrontCameraProbeReport.Capture?
    // A supervised comparison borrows the camera while the normal session is
    // paused. It never changes the normal input, zoom, profile or output.
    private var frontComparisonLease = FrontCameraComparisonLease()

    func frontCameraProbe(aspect: String, completion: @escaping (String) -> Void) {
        queue.async {
            let report = FrontCameraProbeReport.read(input: self.input, output: self.photoOutput, aspect: aspect,
                                                     capture: self.probeLastCapture).text
            DispatchQueue.main.async { completion(report) }
        }
    }

    func suspendForFrontComparison(aspect: String, completion: @escaping (FrontCameraComparisonReference?) -> Void) {
        queue.async {
            guard self.frontComparisonLease.token == nil, self.wantsSession,
                  self.pendingPhoto == nil, !self.movieOutput.isRecording, !self.startingRecording,
                  let device = self.input?.device, device.position == .front, aspect == "4:3" else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            guard let token = self.frontComparisonLease.acquire() else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let video = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let maximum = self.photoOutput.maxPhotoDimensions
            let corrected = device.isGeometricDistortionCorrectionEnabled
            guard let effectiveFOV = FrontCameraComparisonGeometry.fieldOfView(
                uncorrected: Double(device.activeFormat.videoFieldOfView),
                corrected: Double(device.activeFormat.geometricDistortionCorrectedVideoFieldOfView),
                correctionEnabled: corrected) else {
                _ = self.frontComparisonLease.release(token)
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let reference = FrontCameraComparisonReference(token: token, zoom: Double(device.videoZoomFactor),
                fieldOfView: effectiveFOV, distortionCorrected: corrected, rotation: self.captureRotation,
                videoWidth: video.width, videoHeight: video.height,
                photoWidth: maximum.width, photoHeight: maximum.height)
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.ready = false; completion(reference) }
        }
    }

    func resumeAfterFrontComparison(token: UUID) {
        queue.async {
            guard self.frontComparisonLease.release(token) else { return }
            if self.wantsSession { self.startAuthorizedSession() }
        }
    }
#endif

    func start(resetToRearWide: Bool = false) {
        let requestedUptime = ProcessInfo.processInfo.systemUptime
        queue.async {
            if resetToRearWide { self.needsRearWideReset = true }
            if !self.wantsSession { self.highResolutionFrontUnavailable = false }
            self.wantsSession = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                guard let self else { return }
                self.queue.async {
                    guard self.wantsSession else { return }
                    guard allowed else { self.report("Permita o acesso à câmera nos Ajustes do iPhone."); return }
                    self.startAuthorizedSession(requestedUptime: requestedUptime)
                }
            }
        }
    }

    // All camera changes and readiness publication are serialized with capture.
    private func startAuthorizedSession(requestedUptime: TimeInterval? = nil) {
        guard wantsSession, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
#if FRONT_CAMERA_PROBE
        guard frontComparisonLease.token == nil else { return }
#endif
        if needsRearWideReset && (pendingPhoto != nil || movieOutput.isRecording || startingRecording || stopRequested) { return }
        do {
            if !configured {
                try configure() // New sessions already start rear-wide.
            } else if needsRearWideReset, let device = input?.device {
                if session.isRunning { session.stopRunning() }
                if device.position == .back {
                    resetZoom(for: device)
                } else if let rear = preferredCamera(position: .back),
                          let replacement = try? AVCaptureDeviceInput(device: rear), let previous = input {
                    guard replaceCameraInput(previous, with: replacement) else { throw CameraError.configuration }
                } else {
                    throw CameraError.unavailable
                }
            }
            needsRearWideReset = false
            let wasRunning = session.isRunning
            if !wasRunning { session.startRunning() }
            let running = session.isRunning
            if running, !wasRunning, let requestedUptime {
                Self.photoTiming.info("camera_ready_ms=\(Self.milliseconds(since: requestedUptime), privacy: .public)")
            }
            DispatchQueue.main.async { self.ready = running }
            if running { reconcileHighResolutionFront() }
        } catch {
            DispatchQueue.main.async { self.ready = false }
            report((error as? CameraError)?.errorDescription ?? "Não foi possível iniciar a câmera. Tente novamente.")
        }
    }

    private func configure() throws {
        guard let device = preferredCamera(position: .back) else {
            throw CameraError.unavailable
        }
        let candidate = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer {
            session.commitConfiguration()
            applyCaptureRotation(to: recognitionOutput.connection(with: .video))
            applyRecognitionDemand()
        }
        session.sessionPreset = .photo
        guard session.canAddInput(candidate), session.canAddOutput(photoOutput) else { throw CameraError.configuration }
        session.addInput(candidate)
        session.addOutput(photoOutput)
        configureLowLight(for: device)
        let supportsVideo = session.canAddOutput(movieOutput)
        if supportsVideo { session.addOutput(movieOutput) }
        if session.canAddOutput(recognitionOutput) {
            recognitionOutput.alwaysDiscardsLateVideoFrames = true
            recognition.setPreviewFrameHandler { [weak styledPreview = self.styledPreview] buffer, rotation, mirrored in
                styledPreview?.submit(buffer, rotation: rotation, mirrored: mirrored)
            }
            recognitionOutput.setSampleBufferDelegate(recognition, queue: recognition.queue)
            session.addOutput(recognitionOutput)
        } else { recognition.setUnavailable() }
        PhotoResolution.configure(photoOutput, for: device)
        input = candidate
        configureCameraControl(for: device)
        configured = true
        DispatchQueue.main.async { self.hasFlash = device.hasFlash; self.videoAvailable = supportsVideo; self.activeDevice = device }
        resetZoom(for: device)
        queue.async { self.publishFlashModes(for: device) }
    }

    private func publishFlashModes(for device: AVCaptureDevice) {
        let modes = device.hasFlash ? photoOutput.supportedFlashModes : [.off]
        DispatchQueue.main.async { self.availableFlashModes = modes }
    }

    private func configureLowLight(for device: AVCaptureDevice) {
        guard device.isLowLightBoostSupported, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.automaticallyEnablesLowLightBoostWhenAvailable = true
    }

    func setRecognition(qr: Bool, text: Bool) {
        recognition.setEnabled(qr: qr, text: text)
        queue.async {
            self.wantsRecognition = qr || text
            self.applyRecognitionDemand()
        }
    }

    private func applyRecognitionDemand() {
        let needed = wantsRecognition || wantsStyledPreview
        if let connection = recognitionOutput.connection(with: .video), connection.isEnabled != needed {
            connection.isEnabled = needed
        }
    }

    func setStyledPreviewEnabled(_ enabled: Bool) {
        queue.async {
            guard self.wantsStyledPreview != enabled else { return }
            self.wantsStyledPreview = enabled
            self.applyRecognitionDemand()
        }
    }

    func stop() {
        queue.async {
            self.wantsSession = false
            if self.movieOutput.isRecording || self.startingRecording {
                self.stopRequested = true
                if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
                DispatchQueue.main.async { self.isFinishingRecording = true; self.recordingStartedAt = nil }
            } else if self.session.isRunning { self.session.stopRunning() }
        }
        recognition.clear()
        DispatchQueue.main.async { self.ready = false }
    }

    func canStartPhoto() -> Bool {
        guard !isCapturing, !isSwitching, !isRecording, !isFinishingRecording else { return false }
        guard ready else {
            let authorization = AVCaptureDevice.authorizationStatus(for: .video)
            errorMessage = authorization == .denied || authorization == .restricted
                ? "Permita o acesso à câmera nos Ajustes do iPhone."
                : "A câmera não está disponível para fotografar agora. Aguarde um instante e tente novamente."
            return false
        }
        return true
    }

    func capture(snapshot: StampSnapshot?, aspect: PhotoAspect, saveToPhotos: Bool, style: MomentraPhotoStyle = .natural, styleAdjustments: PhotoStyleAdjustments = .init(), profile: CaptureProfileTag? = nil, personalProfileID: UUID? = nil, archivePlan: CloudDeliveryPlan? = nil, businessTarget: BusinessCaptureTarget? = nil, sessionID: UUID? = nil, mirrorFrontPhoto: Bool = false) {
        guard canStartPhoto() else { return }
        isCapturing = true
        let requestedUptime = ProcessInfo.processInfo.systemUptime
        let selectedFlash = flashMode
        let capturedAt = snapshot?.capturedAt ?? Date()
        queue.async {
            guard self.wantsSession, self.session.isRunning, !self.session.isInterrupted else {
                DispatchQueue.main.async {
                    self.isCapturing = false
                    self.errorMessage = "A câmera foi interrompida. Volte ao visor e tente fotografar novamente."
                }
                return
            }
            let photosAuthorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if self.photoOutput.isAutoDeferredPhotoDeliveryEnabled &&
                (!saveToPhotos || aspect != .standard || (photosAuthorization != .authorized && photosAuthorization != .limited)) {
                self.highResolutionFrontUnavailable = true
                guard self.restoreStandardFront() else {
                    DispatchQueue.main.async { self.isCapturing = false }
                    return
                }
            }
            guard let connection = self.photoOutput.connection(with: .video), connection.isActive, connection.isEnabled else {
                self.report("A câmera foi interrompida. Volte ao visor e tente fotografar novamente.")
                DispatchQueue.main.async { self.isCapturing = false }
                return
            }
            let settings = AVCapturePhotoSettings()
            PhotoResolution.prepare(settings, output: self.photoOutput, device: self.input?.device)
#if FRONT_CAMERA_PROBE
            if let device = self.input?.device, device.position == .front {
                let size = settings.maxPhotoDimensions
                self.probeLastCapture = .init(zoom: Double(device.videoZoomFactor), aspect: aspect.rawValue,
                                              requested: "\(size.width)x\(size.height)", resolved: nil)
            }
#endif
            let captureID = UUID()
            let deferred = self.photoOutput.isAutoDeferredPhotoDeliveryEnabled
            if deferred {
                do {
                    guard saveToPhotos, let profile, let personalProfileID else { throw CameraError.configuration }
                    let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                           appropriateFor: nil, create: true)
                    let snapshotHash: String?
                    if let snapshot {
                        try BusinessVideoRecipe(snapshot: snapshot).save(root: root, id: captureID)
                        snapshotHash = try CloudFileFingerprint.read(BusinessVideoRecipe.url(root: root, id: captureID),
                                                                     maximumBytes: 52_000_000).sha256
                    } else { snapshotHash = nil }
                    let recipe = DeferredPhotoRecipe(id: captureID, capturedAt: capturedAt, profile: profile,
                        personalProfileID: personalProfileID, archivePlan: archivePlan, businessTarget: businessTarget,
                        saveToPhotos: saveToPhotos, aspect: aspect.rawValue, style: style.rawValue,
                        tone: styleAdjustments.tone, color: styleAdjustments.color, palette: styleAdjustments.palette,
                        stampSnapshotHash: snapshotHash, sessionID: sessionID)
                    guard recipe.isValid else { throw CameraError.configuration }
                    try DeferredPhotoJournal(root: root).prepare(id: captureID, recipe: JSONEncoder().encode(recipe), capturedAt: capturedAt)
                } catch {
                    self.report("Não foi possível preparar a captura. Confira o armazenamento e tente novamente.")
                    DispatchQueue.main.async { self.isCapturing = false }
                    return
                }
            }
            self.pendingDeferredStored = false
            self.pendingPhoto = PhotoRequest(settingsID: settings.uniqueID, id: captureID, capturedAt: capturedAt,
                                             requestedUptime: requestedUptime, snapshot: snapshot, aspect: aspect, style: style, styleAdjustments: styleAdjustments, saveToPhotos: saveToPhotos,
                                             profile: profile, archivePlan: archivePlan, businessTarget: businessTarget, sessionID: sessionID,
                                             deferredPrepared: deferred)
            self.applyCaptureRotation(to: connection)
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrorFrontPhoto && self.input?.device.position == .front
            }
            if self.input?.device.hasFlash == true,
               self.photoOutput.supportedFlashModes.contains(selectedFlash) {
                settings.flashMode = selectedFlash
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func flipCamera() {
        guard ready, !isCapturing, !isSwitching, !isRecording, !isFinishingRecording else { return }
        isSwitching = true
        queue.async {
            guard self.wantsSession, let previous = self.input else { self.finishCameraTransition(); return }
            let position: AVCaptureDevice.Position = previous.device.position == .back ? .front : .back
            guard let device = self.preferredCamera(position: position),
                  let replacement = try? AVCaptureDeviceInput(device: device) else {
                self.report("A outra câmera não está disponível.")
                self.finishCameraTransition()
                return
            }
            if self.highResolutionFrontActive && self.session.isRunning { self.session.stopRunning() }
            let changed = self.replaceCameraInput(previous, with: replacement)
            if self.wantsSession && !self.session.isRunning { self.session.startRunning() }
            if !changed {
                self.report("Não foi possível trocar de câmera.")
                self.finishCameraTransition()
            } else if position == .front && self.wantsHighResolutionFront {
                self.beginHighResolutionFront()
            } else {
                self.finishCameraTransition()
            }
        }
    }

    func setHighResolutionFrontAllowed(_ allowed: Bool) {
        queue.async {
            if allowed != self.wantsHighResolutionFront { self.highResolutionFrontUnavailable = false }
            self.wantsHighResolutionFront = allowed
            self.reconcileHighResolutionFront()
        }
    }

    private func reconcileHighResolutionFront() {
        guard wantsSession, session.isRunning, input?.device.position == .front,
              pendingPhoto == nil, !movieOutput.isRecording, !startingRecording,
              highResolutionTransition == nil else { return }
        if wantsHighResolutionFront && !highResolutionFrontActive && !highResolutionFrontUnavailable {
            DispatchQueue.main.async { self.isSwitching = true }
            beginHighResolutionFront()
        } else if !wantsHighResolutionFront && highResolutionFrontActive {
            DispatchQueue.main.async { self.isSwitching = true }
            _ = restoreStandardFront()
            finishCameraTransition()
        }
    }

    private func beginHighResolutionFront() {
        guard #available(iOS 26.0, *), wantsHighResolutionFront,
              let candidate = highResolutionFrontCandidate() else {
            highResolutionFrontUnavailable = true
            finishCameraTransition(); return
        }
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if authorization == .notDetermined {
            let token = UUID()
            highResolutionTransition = token
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else { return }
                self.queue.async {
                    guard self.highResolutionTransition == token else { return }
                    self.highResolutionTransition = nil
                    guard self.wantsSession, self.wantsHighResolutionFront,
                          status == .authorized || status == .limited else {
                        self.highResolutionFrontUnavailable = true
                        self.finishCameraTransition(); return
                    }
                    self.activateHighResolutionFront(candidate)
                }
            }
        } else if authorization == .authorized || authorization == .limited {
            activateHighResolutionFront(candidate)
        } else { highResolutionFrontUnavailable = true; finishCameraTransition() }
    }

    @available(iOS 26.0, *)
    private func highResolutionFrontCandidate() -> (AVCaptureDevice, AVCaptureDevice.Format)? {
        guard let device = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .front) else { return nil }
        let baseline = input?.device.activeFormat.supportedMaxPhotoDimensions
            .map { Int64($0.width) * Int64($0.height) }.max() ?? Int64(4032 * 3024)
        let formats = device.formats.filter { format in
            let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return format.supportedMaxPhotoDimensions.contains { photo in
                FrontHighResolutionPolicy.isCandidate(videoWidth: video.width, videoHeight: video.height,
                    supportsStandardAspect: format.supportedDynamicAspectRatios.contains(.ratio4x3),
                    photoWidth: photo.width, photoHeight: photo.height, baselinePixels: baseline)
            }
        }
        guard let best = formats.max(by: { left, right in
            (left.supportedMaxPhotoDimensions.map { Int64($0.width) * Int64($0.height) }.max() ?? 0) <
            (right.supportedMaxPhotoDimensions.map { Int64($0.width) * Int64($0.height) }.max() ?? 0)
        }) else { return nil }
        return (device, best)
    }

    @available(iOS 26.0, *)
    private func activateHighResolutionFront(_ candidate: (AVCaptureDevice, AVCaptureDevice.Format)) {
        guard wantsSession, wantsHighResolutionFront, let previous = input, previous.device.position == .front,
              pendingPhoto == nil, !movieOutput.isRecording, !startingRecording else { finishCameraTransition(); return }
        let old = previous.device
        guard let referenceFOV = FrontCameraComparisonGeometry.fieldOfView(
            uncorrected: Double(old.activeFormat.videoFieldOfView),
            corrected: Double(old.activeFormat.geometricDistortionCorrectedVideoFieldOfView),
            correctionEnabled: old.isGeometricDistortionCorrectionEnabled),
              let replacement = try? AVCaptureDeviceInput(device: candidate.0) else { finishCameraTransition(); return }
        let referenceZoom = Double(old.videoZoomFactor)
        if session.isRunning { session.stopRunning() }
        guard replaceCameraInput(previous, with: replacement) else {
            if wantsSession { session.startRunning() }
            finishCameraTransition(); return
        }
        highResolutionFrontActive = true // Also ensures rollback restores the photo preset.
        let token = UUID()
        highResolutionTransition = token
        var configured = false
        var aspectAlreadyApplied = false
        session.beginConfiguration()
        do {
            try candidate.0.lockForConfiguration()
            defer { candidate.0.unlockForConfiguration() }
            candidate.0.activeFormat = candidate.1
            let fov = Double(candidate.1.videoFieldOfView(for: .ratio4x3,
                geometricDistortionCorrected: candidate.0.isGeometricDistortionCorrectionEnabled))
            guard let matching = FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
                referenceDegrees: referenceFOV, referenceZoom: referenceZoom, candidateDegrees: fov,
                minimum: Double(candidate.0.minAvailableVideoZoomFactor), maximum: Double(candidate.0.maxAvailableVideoZoomFactor)),
                  let closer = FrontHighResolutionPolicy.closerZoom(matched: matching,
                    minimum: Double(candidate.0.minAvailableVideoZoomFactor), maximum: Double(candidate.0.maxAvailableVideoZoomFactor),
                    videoUpscaleLimit: Double(candidate.1.videoZoomFactorUpscaleThreshold)),
                  photoOutput.isAutoDeferredPhotoDeliverySupported else { throw CameraError.configuration }
            candidate.0.videoZoomFactor = CGFloat(closer)
            aspectAlreadyApplied = candidate.0.dynamicAspectRatio == .ratio4x3
            if !aspectAlreadyApplied {
                candidate.0.setDynamicAspectRatio(.ratio4x3) { [weak self] _, error in
                    guard let self else { return }
                    let failed = error != nil
                    self.queue.async { self.completeHighResolutionFront(token: token, device: candidate.0, failed: failed) }
                }
            }
            photoOutput.isAutoDeferredPhotoDeliveryEnabled = true
            PhotoResolution.configure(photoOutput, for: candidate.0)
            configured = true
        } catch { configured = false }
        session.commitConfiguration()
        if configured && wantsSession { session.startRunning() }
        guard configured, session.isRunning else {
            highResolutionTransition = nil
            highResolutionFrontUnavailable = true
            _ = restoreStandardFront()
            finishCameraTransition()
            return
        }
        publishZoom(for: candidate.0)
        if aspectAlreadyApplied {
            completeHighResolutionFront(token: token, device: candidate.0, failed: false)
            return
        }
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.highResolutionTransition == token else { return }
            self.highResolutionTransition = nil
            self.highResolutionFrontUnavailable = true
            _ = self.restoreStandardFront()
            self.finishCameraTransition()
        }
    }

    @available(iOS 26.0, *)
    private func completeHighResolutionFront(token: UUID, device: AVCaptureDevice, failed: Bool) {
        guard highResolutionTransition == token else { return }
        highResolutionTransition = nil
        // A newer camera request may already have replaced this input.
        guard input?.device === device else { finishCameraTransition(); return }
        if failed || !wantsHighResolutionFront || !wantsSession || device.dynamicAspectRatio != .ratio4x3 {
            if wantsHighResolutionFront && wantsSession { highResolutionFrontUnavailable = true }
            _ = restoreStandardFront()
        }
        finishCameraTransition()
    }

    @discardableResult
    private func restoreStandardFront() -> Bool {
        guard let previous = input, previous.device.position == .front,
              let standard = preferredCamera(position: .front),
              let replacement = try? AVCaptureDeviceInput(device: standard) else {
            if session.isRunning { session.stopRunning() }
            report("Não foi possível restaurar a câmera frontal. Tente abrir a câmera novamente.")
            return false
        }
        if session.isRunning { session.stopRunning() }
        let restored = replaceCameraInput(previous, with: replacement)
        guard restored else {
            report("Não foi possível restaurar a câmera frontal. Tente abrir a câmera novamente.")
            return false
        }
        if wantsSession { session.startRunning() }
        return !wantsSession || session.isRunning
    }

    private func finishCameraTransition() {
        applyCaptureRotation(to: recognitionOutput.connection(with: .video))
        applyRecognitionDemand()
        let running = wantsSession && session.isRunning
        DispatchQueue.main.async { self.ready = running; self.isSwitching = false }
    }

    @discardableResult
    private func replaceCameraInput(_ previous: AVCaptureDeviceInput, with replacement: AVCaptureDeviceInput) -> Bool {
        let device = replacement.device
        session.beginConfiguration()
        if highResolutionFrontActive {
            if highResolutionTransition != nil {
                highResolutionTransition = nil
                DispatchQueue.main.async { self.isSwitching = false }
            }
            if photoOutput.isAutoDeferredPhotoDeliveryEnabled { photoOutput.isAutoDeferredPhotoDeliveryEnabled = false }
            if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
            highResolutionFrontActive = false
        }
        session.removeInput(previous)
        guard session.canAddInput(replacement) else {
            if session.canAddInput(previous) {
                session.addInput(previous)
                PhotoResolution.configure(photoOutput, for: previous.device)
            }
            else {
                input = nil
                configured = false
                session.removeOutput(photoOutput)
                if session.outputs.contains(movieOutput) { session.removeOutput(movieOutput) }
                if session.outputs.contains(recognitionOutput) { session.removeOutput(recognitionOutput) }
                if let microphone = microphoneInput { session.removeInput(microphone); microphoneInput = nil }
                DispatchQueue.main.async { self.ready = false; self.activeDevice = nil }
            }
            session.commitConfiguration()
            return false
        }
        session.addInput(replacement)
        PhotoResolution.configure(photoOutput, for: device)
        input = replacement
        configureLowLight(for: device)
        configureCameraControl(for: device)
        session.commitConfiguration()
        applyCaptureRotation(to: recognitionOutput.connection(with: .video))
        applyRecognitionDemand()
        DispatchQueue.main.async { self.hasFlash = device.hasFlash; self.activeDevice = device }
        resetZoom(for: device)
        publishFlashModes(for: device)
        return true
    }

    func updateCaptureRotation(_ angle: CGFloat) {
        queue.async {
            self.captureRotation = angle
            self.applyCaptureRotation(to: self.recognitionOutput.connection(with: .video))
        }
    }

    func focus(at point: CGPoint, device: AVCaptureDevice, completion: @escaping (Bool) -> Void) {
        queue.async {
            let accepted = self.session.isRunning && !self.session.isInterrupted &&
                self.input?.device === device && CameraPointFocus.apply(point: point, to: device)
            DispatchQueue.main.async { completion(accepted) }
        }
    }

    private func applyCaptureRotation(to connection: AVCaptureConnection?) {
        guard let connection, connection.isVideoRotationAngleSupported(captureRotation) else { return }
        connection.videoRotationAngle = captureRotation
    }

    private func preferredCamera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInWideAngleCamera]
        return types.lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: position) }.first
    }

    private func zoomScale(for device: AVCaptureDevice) -> ZoomScale {
        let constituents = device.constituentDevices
        let switches = device.virtualDeviceSwitchOverVideoZoomFactors
        let wideIndex = constituents.firstIndex { $0.deviceType == .builtInWideAngleCamera }
        let wideFactor: CGFloat
        if let index = wideIndex, index > 0, switches.indices.contains(index - 1) {
            wideFactor = CGFloat(truncating: switches[index - 1])
        } else {
            wideFactor = 1
        }
        return ZoomScale(wideFactor: wideFactor, minimum: device.minAvailableVideoZoomFactor, maximum: device.maxAvailableVideoZoomFactor)
    }

    // Called on the session queue inside a configuration transaction. The system
    // controls the device directly; the callback only synchronizes our zoom UI.
    private func configureCameraControl(for device: AVCaptureDevice) {
        guard #available(iOS 18.0, *), session.supportsControls else { return }
        session.setControlsDelegate(self, queue: queue)
        for control in session.controls { session.removeControl(control) }
        let wideFactor = zoomScale(for: device).wideFactor
        let zoom = AVCaptureSystemZoomSlider(device: device) { [weak self, weak device] factor in
            guard let self, let device, self.activeDevice === device else { return }
            self.zoomFactor = factor / wideFactor
        }
        if session.canAddControl(zoom) { session.addControl(zoom) }
    }

    private func resetZoom(for device: AVCaptureDevice) {
        let scale = zoomScale(for: device)
        if let factor = scale.defaultDeviceFactor(frontFacing: device.position == .front) {
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = factor
                device.unlockForConfiguration()
            } catch { report("Não foi possível ajustar o zoom inicial.") }
        }
        publishZoom(for: device)
    }

    private func publishZoom(for device: AVCaptureDevice) {
        let scale = zoomScale(for: device)
        let options = scale.options
        let current = device.videoZoomFactor / scale.wideFactor
        let minimum = scale.minimum / scale.wideFactor
        let maximum = max(minimum, min(scale.maximum / scale.wideFactor, 40))
        DispatchQueue.main.async { self.zoomOptions = options; self.zoomFactor = current; self.zoomRange = minimum...maximum }
    }

    func setZoom(_ factor: CGFloat) {
        guard ready, !isSwitching, !isCapturing, !isFinishingRecording else { return }
        queue.async {
            guard let device = self.input?.device,
                  let deviceFactor = self.zoomScale(for: device).deviceFactor(for: factor) else { return }
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = deviceFactor
                // Zoom targets the centre of the frame; continuous AF keeps tracking it
                // without restarting a focus sweep for every pinch update.
                if let mode = CameraPointFocus.zoomFocusMode(pointSupported: device.isFocusPointOfInterestSupported,
                                                             supports: device.isFocusModeSupported) {
                    let center = CGPoint(x: 0.5, y: 0.5)
                    if device.focusPointOfInterest != center || device.focusMode != mode {
                        device.focusPointOfInterest = center
                        device.focusMode = mode
                    }
                }
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.zoomFactor = factor }
            } catch { self.report("Não foi possível alterar o zoom da câmera.") }
        }
    }

    func startRecording(saveToPhotos: Bool, snapshot: StampSnapshot? = nil, profile: CaptureProfileTag? = nil,
                        businessTarget: BusinessCaptureTarget? = nil) {
        guard ready, videoAvailable, !isCapturing, !isSwitching, !isRecording, !isFinishingRecording else { return }
        // Lock immediately, including while the permission sheet is visible.
        isFinishingRecording = true
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
            guard let self else { return }
            self.queue.async {
                guard allowed, self.wantsSession, self.session.isRunning else {
                    if !allowed { self.report("Permita o acesso ao microfone para gravar vídeos com áudio.") }
                    DispatchQueue.main.async { self.isFinishingRecording = false }
                    return
                }
                do {
                    if self.highResolutionFrontActive && !self.restoreStandardFront() { throw CameraError.configuration }
                    if self.microphoneInput == nil {
                        guard let microphone = AVCaptureDevice.default(for: .audio) else { throw CameraError.microphone }
                        let audio = try AVCaptureDeviceInput(device: microphone)
                        self.session.beginConfiguration()
                        guard self.session.canAddInput(audio) else {
                            self.session.commitConfiguration()
                            throw CameraError.microphone
                        }
                        self.session.addInput(audio)
                        self.microphoneInput = audio
                        self.session.commitConfiguration()
                    }
                    let base = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    let directory = base.appendingPathComponent("Videos", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                    let id = UUID()
                    let file = directory.appendingPathComponent(id.uuidString + ".mov")
                    if let target = businessTarget {
                        guard let profile else { throw CocoaError(.fileWriteInvalidFileName) }
                        BusinessVideoRecordingRegistry.begin(id)
                        do {
                            let date = snapshot?.capturedAt ?? Date()
                            try PhotoProfileIndex.registerReviewed(captureID: id, profile: profile, captureDate: date,
                                root: base, location: snapshot?.location)
                            if let snapshot { try BusinessVideoRecipe(snapshot: snapshot).save(root: base, id: id) }
                            try BusinessArchiveJournal(root: base).prepareVideo(id: id, date: date, target: target,
                                profile: profile, needsStamp: snapshot != nil)
                        } catch {
                            BusinessVideoRecordingRegistry.end(id)
                            throw error
                        }
                    } else if let profile {
                        do { try PhotoProfileIndex.register(captureID: id, profile: profile, captureDate: Date()) }
                        catch { self.report("O vídeo será gravado, mas não foi possível associá-lo ao perfil.") }
                    }
                    self.stopRequested = false
                    self.pendingVideoSnapshot = snapshot
                    self.pendingVideoSaveToPhotos = saveToPhotos
                    self.startingRecording = true
                    self.applyCaptureRotation(to: self.movieOutput.connection(with: .video))
                    self.movieOutput.startRecording(to: file, recordingDelegate: self)
                } catch {
                    if businessTarget != nil {
                        self.report("Não foi possível preparar a gravação da organização. Confira a conta e o espaço disponível no iPhone.")
                    } else { self.report("Não foi possível preparar a gravação. Confira o espaço disponível no iPhone e tente novamente.") }
                    DispatchQueue.main.async { self.isFinishingRecording = false }
                    self.reconcileHighResolutionFront()
                }
            }
        }
    }

    func stopRecording() {
        guard isRecording, !isFinishingRecording else { return }
        isFinishingRecording = true
        recordingStartedAt = nil
        queue.async {
            self.stopRequested = true
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let start = ContinuousClock.now
        queue.async {
            self.startingRecording = false
            if self.stopRequested || !self.wantsSession {
                self.movieOutput.stopRecording()
            } else {
                DispatchQueue.main.async {
                    self.recordingStartedAt = start
                    self.isFinishingRecording = false
                }
            }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            self.startingRecording = false
            self.stopRequested = false
            defer {
                if self.needsRearWideReset { self.startAuthorizedSession() }
                else { self.reconcileHighResolutionFront() }
            }
            if !self.wantsSession && self.session.isRunning { self.session.stopRunning() }
            let completed = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
            let snapshot = self.pendingVideoSnapshot
            let saveToPhotos = self.pendingVideoSaveToPhotos
            self.pendingVideoSnapshot = nil
            let captureID = UUID(uuidString: outputFileURL.deletingPathExtension().lastPathComponent)
            let businessVideo = captureID.map { BusinessVideoRecordingRegistry.contains($0) } ?? false
            DispatchQueue.main.async { self.recordingStartedAt = nil; self.isFinishingRecording = false }
            guard completed, FileManager.default.fileExists(atPath: outputFileURL.path) else {
                if let captureID, businessVideo { BusinessVideoRecordingRegistry.end(captureID) }
                self.report("A gravação não foi concluída. O arquivo disponível permanece no aplicativo.")
                return
            }
            if let captureID, businessVideo {
                let root = outputFileURL.deletingLastPathComponent().deletingLastPathComponent()
                DispatchQueue.main.async { self.processingVideos += 1 }
                Task {
                    defer {
                        BusinessVideoRecordingRegistry.end(captureID)
                        DispatchQueue.main.async { self.processingVideos = max(0, self.processingVideos - 1) }
                    }
                    do {
                        if try await BusinessVideoProcessor.shared.prepare(id: captureID, root: root, allowActiveRecording: true), saveToPhotos {
                            let item = try BusinessArchiveJournal(root: root).read(captureID)
                            self.saveVideoToPhotos(BusinessArchiveJournal(root: root).stampedURL(item), captureID: captureID)
                        }
                        await MainActor.run {
                            CloudBackgroundScheduler.scheduleIfNeeded()
                            NotificationCenter.default.post(name: .momentraCloudCaptureStaged, object: nil)
                        }
                    } catch {
                        if let failure = error as? BusinessVideoProcessor.Failure, case .tooLarge = failure {
                            self.report("O vídeo supera o limite de envio de 5 GB e permanece no Photomark.")
                        } else {
                            self.report("O vídeo está no Photomark, mas ainda não pôde ser preparado para envio. Ele será mantido no aparelho.")
                        }
                        await MainActor.run { CloudBackgroundScheduler.scheduleIfNeeded() }
                    }
                }
                return
            }
            guard let snapshot else {
                if saveToPhotos { self.saveVideoToPhotos(outputFileURL, captureID: UUID(uuidString: outputFileURL.deletingPathExtension().lastPathComponent)) }
                return
            }
            DispatchQueue.main.async { self.processingVideos += 1 }
            StampMap.load(snapshot: snapshot, queue: self.queue) { map in
                StampAddress.load(snapshot: snapshot, queue: self.queue) { address in
                    let root = outputFileURL.deletingLastPathComponent().deletingLastPathComponent()
                    let destination = root.appendingPathComponent("ProcessedVideos", isDirectory: true)
                        .appendingPathComponent(outputFileURL.lastPathComponent)
                    Task {
                        defer { DispatchQueue.main.async { self.processingVideos = max(0, self.processingVideos - 1) } }
                        do {
                            try await VideoStampRenderer.export(source: outputFileURL, destination: destination,
                                                                snapshot: snapshot, map: map, address: address)
                            if saveToPhotos {
                                self.saveVideoToPhotos(destination, captureID: UUID(uuidString: destination.deletingPathExtension().lastPathComponent))
                            }
                            if snapshot.mapEnabled && snapshot.location != nil && map == nil {
                                self.report("O vídeo foi salvo sem mapa porque ele estava indisponível. O original foi preservado.")
                            }
                        } catch {
                            self.report("Não foi possível aplicar o carimbo ao vídeo. O original permanece em Capturas.")
                        }
                    }
                }
            }
        }
    }

    private func saveVideoToPhotos(_ url: URL, captureID: UUID?) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.report("O vídeo permanece no aplicativo; permita o acesso ao Fotos para salvá-lo na biblioteca.")
                return
            }
            var createdAssetID: String?
            PHPhotoLibrary.shared().performChanges({
                let creation = PHAssetCreationRequest.forAsset()
                creation.addResource(with: .video, fileURL: url, options: nil)
                createdAssetID = creation.placeholderForCreatedAsset?.localIdentifier
            }) { success, _ in
                if success, let captureID, let assetID = createdAssetID {
                    try? PhotoProfileIndex.bindLocal(captureID: captureID, assetID: assetID)
                }
                if !success { self.report("Não foi possível salvar o vídeo no Fotos. O arquivo continua no aplicativo.") }
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let settingsID = photo.resolvedSettings.uniqueID
        PhotoResolution.resolved(photo)
#if FRONT_CAMERA_PROBE
        let probeDimensions = photo.resolvedSettings.photoDimensions
#endif
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            guard self.pendingPhoto?.settingsID == settingsID else { return }
#if FRONT_CAMERA_PROBE
            if self.input?.device.position == .front {
                self.probeLastCapture?.resolved = "\(probeDimensions.width)x\(probeDimensions.height)"
            }
#endif
            self.pendingPhotoData = data
            if let request = self.pendingPhoto, let data {
                Self.photoTiming.info("photo_callback_ms=\(Self.milliseconds(since: request.requestedUptime), privacy: .public) captured_bytes=\(data.count, privacy: .public)")
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCapturingDeferredPhotoProxy proxy: AVCaptureDeferredPhotoProxy?, error: Error?) {
        guard error == nil, let proxy, let bytes = proxy.fileDataRepresentation() else { return }
        let settingsID = proxy.resolvedSettings.uniqueID
        let dimensions = proxy.resolvedSettings.photoDimensions
        queue.async {
            guard let request = self.pendingPhoto, request.settingsID == settingsID, request.deferredPrepared else { return }
            do {
                let journal = try DeferredPhotoJournal.documents()
                try journal.storeProxy(id: request.id, bytes: bytes,
                                       expectedWidth: Int(dimensions.width), expectedHeight: Int(dimensions.height))
                self.pendingDeferredStored = true
                DeferredPhotoRecovery.shared.captured(request.id)
            } catch {
                // Keep the received bytes in the normal capture pipeline if
                // the protected journal cannot be committed.
                self.pendingPhotoData = bytes
                self.report("A foto foi recebida em qualidade provisória. O processamento em alta resolução não foi iniciado.")
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async {
            guard let request = self.pendingPhoto, request.settingsID == settings.uniqueID else { return }
            let data = self.pendingPhotoData
            let deferredStored = self.pendingDeferredStored
            self.pendingPhoto = nil
            self.pendingPhotoData = nil
            self.pendingDeferredStored = false
            defer {
                if self.needsRearWideReset { self.startAuthorizedSession() }
                else { self.reconcileHighResolutionFront() }
            }
            if deferredStored {
                DispatchQueue.main.async {
                    self.isCapturing = false
                    PhotoStyleOrder.recordCapture(request.style, at: request.capturedAt)
                    self.capturedPhoto.send(())
                }
                return
            }
            if request.deferredPrepared {
                // This is a normal callback or a failed shutter. Never discard
                // a record that already contains a proxy.
                self.discardUncapturedDeferredPreparation(request.id)
            }
            guard error == nil, let data else {
                self.report("Não foi possível capturar a foto.")
                DispatchQueue.main.async { self.isCapturing = false }
                return
            }
            DispatchQueue.main.async {
                self.beginPhotoWork()
            }
            self.photoStagingQueue.async { self.stagePhoto(data, request: request) }
        }
    }

    private func discardUncapturedDeferredPreparation(_ id: UUID) {
        guard let journal = try? DeferredPhotoJournal.documents(),
              let entry = try? journal.read(id),
              let recipe = try? DeferredPhotoRecipe.decodeValidated(entry.recipe) else { return }
        do {
            try journal.discardUncaptured(id)
            if let expected = recipe.stampSnapshotHash {
                let snapshotURL = BusinessVideoRecipe.url(root: journal.root, id: id)
                if try CloudFileFingerprint.read(snapshotURL, maximumBytes: 52_000_000).sha256 == expected {
                    try FileManager.default.removeItem(at: snapshotURL)
                }
            }
        } catch { /* A partially captured proxy and its recipe remain intact. */ }
    }

    @MainActor private func beginPhotoWork() {
        processingPhotos += 1
        guard photoBackgroundTask == .invalid else { return }
        photoBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Processar capturas do Momentra") { [weak self] in
            DispatchQueue.main.async { self?.endPhotoBackgroundTask() }
        }
    }

    @MainActor private func endPhotoBackgroundTask() {
        guard photoBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(photoBackgroundTask)
        photoBackgroundTask = .invalid
    }

    private func finishPhotoWork() {
        DispatchQueue.main.async {
            self.processingPhotos -= 1
            if self.processingPhotos == 0 { self.endPhotoBackgroundTask() }
        }
    }

    private static func milliseconds(since uptime: TimeInterval) -> Int {
        Int(max(0, ProcessInfo.processInfo.systemUptime - uptime) * 1000)
    }

    private func stagePhoto(_ data: Data, request: PhotoRequest) {
        let base: URL
        let original: URL
        let suffix: String
        do {
            base = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let originals = base.appendingPathComponent("Originals", isDirectory: true)
            try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            let type = source.flatMap { CGImageSourceGetType($0) }.map { $0 as String }.flatMap { UTType($0) }
            suffix = (type?.preferredFilenameExtension ?? "image").lowercased()
            original = originals.appendingPathComponent(request.id.uuidString + "." + suffix)
            try data.write(to: original, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            DispatchQueue.main.async { self.isCapturing = false }
            report("Não foi possível preservar a foto original. Libere espaço e tente novamente.")
            finishPhotoWork()
            return
        }
        DispatchQueue.main.async {
            Self.photoTiming.info("original_saved_and_shutter_ready_ms=\(Self.milliseconds(since: request.requestedUptime), privacy: .public)")
            self.isCapturing = false
            PhotoStyleOrder.recordCapture(request.style, at: request.capturedAt)
            self.capturedPhoto.send(())
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: 160
           ] as CFDictionary) {
            let capture = CapturePreview(image: UIImage(cgImage: preview), file: original, sessionID: request.sessionID)
            DispatchQueue.main.async { self.stagedPhoto.send(capture) }
        }
        var archiveQueued = false
        var businessQueued = false
        if let plan = request.archivePlan, !plan.deliveries.isEmpty {
            do {
                try CloudArchiveJournal(root: base).enqueue(id: request.id, date: request.capturedAt,
                    originalExtension: suffix, plan: plan, profile: request.profile)
                archiveQueued = true
            } catch {
                report("Não foi possível registrar o envio. A captura será mantida no iPhone. Confira o espaço disponível.")
            }
        }
        if let target = request.businessTarget, let profile = request.profile {
            do {
                try BusinessArchiveJournal(root: base).enqueue(id: request.id, date: request.capturedAt,
                    originalExtension: suffix, source: original, target: target, profile: profile)
                businessQueued = true
            } catch {
                report("Não foi possível registrar o envio da equipe. A foto será mantida no iPhone.")
            }
        }
        if let profile = request.profile {
            do { try PhotoProfileIndex.register(captureID: request.id, profile: profile, captureDate: request.capturedAt, location: request.snapshot?.location) }
            catch { report("A foto foi salva, mas não foi possível associá-la ao perfil.") }
        }
        NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
        let staged = StagedPhoto(request: request, original: original, root: base, archiveQueued: archiveQueued, businessQueued: businessQueued)
        photoRenderQueue.async {
            self.stagedPhotos.append(staged)
            self.renderNextPhoto()
        }
    }

    private func renderNextPhoto() {
        guard !renderingPhoto, !stagedPhotos.isEmpty else { return }
        renderingPhoto = true
        let staged = stagedPhotos.removeFirst()
        let snapshot = staged.request.snapshot
        let render: (UIImage?, String?) -> Void = { map, address in
            autoreleasepool { self.renderPhoto(staged, map: map, address: address) }
            self.renderingPhoto = false
            self.photoRenderQueue.async { self.renderNextPhoto() }
        }
        guard let snapshot else { render(nil, nil); return }
        var map: UIImage?
        var address: String?
        let enrichment = DispatchGroup()
        enrichment.enter()
        StampMap.load(snapshot: snapshot, queue: photoRenderQueue) { map = $0; enrichment.leave() }
        enrichment.enter()
        StampAddress.load(snapshot: snapshot, queue: photoRenderQueue) { address = $0; enrichment.leave() }
        enrichment.notify(queue: photoRenderQueue) { render(map, address) }
    }

    private func renderPhoto(_ staged: StagedPhoto, map: UIImage?, address: String?) {
        let request = staged.request
        let snapshot = request.snapshot
        if let snapshot, snapshot.location != nil {
            if snapshot.mapEnabled && map == nil { report("Mapa indisponível. A foto será salva com as demais informações.") }
        }
        guard let data = try? Data(contentsOf: staged.original, options: .mappedIfSafe),
              let rendered = StampRenderer.render(data, aspect: request.aspect, snapshot: snapshot,
                                                   map: map, address: address, style: request.style, adjustments: request.styleAdjustments) else {
            report("Não foi possível compor a foto. O original está disponível em Capturas.")
            finishPhotoWork()
            return
        }
        let processed: URL
        do { processed = try ProcessedFileStore.save(rendered, captureID: request.id, root: staged.root) }
        catch {
            report("Não foi possível preservar a foto processada. O original está disponível em Capturas.")
            finishPhotoWork()
            return
        }
        Self.photoTiming.info("processed_saved_ms=\(Self.milliseconds(since: request.requestedUptime), privacy: .public) processed_bytes=\(rendered.count, privacy: .public)")
        let processedSource = CGImageSourceCreateWithData(rendered as CFData, nil)
        if let processedSource,
           let properties = CGImageSourceCopyPropertiesAtIndex(processedSource, 0, nil) as? [String: Any],
           let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
           let height = properties[kCGImagePropertyPixelHeight as String] as? Int {
            Self.photoTiming.info("processed_dimensions=\(width, privacy: .public)x\(height, privacy: .public)")
        }
        if let source = processedSource,
           let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: 1200
           ] as CFDictionary) {
            let capture = CapturePreview(image: UIImage(cgImage: preview), file: processed, sessionID: request.sessionID)
            DispatchQueue.main.async { self.completedPhoto.send(capture) }
        }
        var archiveReady = false
        if staged.archiveQueued {
            do {
                try CloudArchiveJournal(root: staged.root).markReady(id: request.id)
                archiveReady = true
            } catch { report("O envio ainda não foi preparado. As cópias locais foram preservadas.") }
        }
        var businessReady = false
        if staged.businessQueued {
            do {
                try BusinessArchiveJournal(root: staged.root).markReady(id: request.id, stampedSource: processed)
                businessReady = true
            } catch { report("O envio da equipe ainda não foi preparado. As cópias locais foram preservadas.") }
        }
        if let plan = request.archivePlan, !plan.keepsOriginal, plan.deliveries.isEmpty || archiveReady {
            do {
                try CloudArchiveJournal(root: staged.root).serializeCleanup {
                    if FileManager.default.fileExists(atPath: staged.original.path) {
                        try FileManager.default.removeItem(at: staged.original)
                    }
                }
            } catch { report("A cópia sem carimbo ficou em Capturas porque não foi possível removê-la.") }
        }
        NotificationCenter.default.post(name: .momentraLocalCaptureChanged, object: nil)
        if archiveReady || businessReady {
            CloudBackgroundScheduler.scheduleIfNeeded()
            NotificationCenter.default.post(name: .momentraCloudCaptureStaged, object: nil)
        }
        guard request.saveToPhotos else { finishPhotoWork(); return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.report("Permita salvar fotos nos Ajustes do iPhone. A foto está disponível em Capturas.")
                self.finishPhotoWork()
                return
            }
            var createdAssetID: String?
            PHPhotoLibrary.shared().performChanges({
                let creation = PHAssetCreationRequest.forAsset()
                creation.addResource(with: .photo, fileURL: processed, options: nil)
                createdAssetID = creation.placeholderForCreatedAsset?.localIdentifier
            }) { success, _ in
                if success, let assetID = createdAssetID {
                    try? PhotoProfileIndex.bindLocal(captureID: request.id, assetID: assetID)
                }
                if !success { self.report("Não foi possível salvar no Fotos. A foto está disponível em Capturas.") }
                self.finishPhotoWork()
            }
        }
    }

    func clearError() { errorMessage = nil }

    private func report(_ text: String) { DispatchQueue.main.async { self.errorMessage = text } }

    private enum CameraError: LocalizedError {
        case unavailable, configuration, microphone
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Câmera indisponível neste aparelho."
            case .configuration: return "Não foi possível configurar a câmera."
            case .microphone: return "Microfone indisponível para gravação."
            }
        }
    }
}

@available(iOS 18.0, *)
extension CameraService: AVCaptureSessionControlsDelegate {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}

extension Notification.Name {
    static let momentraCloudCaptureStaged = Notification.Name("MomentraCloudCaptureStaged")
    static let momentraLockedCaptureImported = Notification.Name("MomentraLockedCaptureImported")
    static let momentraLocalCaptureChanged = Notification.Name("MomentraLocalCaptureChanged")
}
