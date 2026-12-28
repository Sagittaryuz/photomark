import AVFoundation
import BackgroundTasks
import CoreLocation
import Photos
import SwiftUI
import UIKit


final class LockedCameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "br.com.momentra.locked-camera")
    private let output = AVCapturePhotoOutput()
    private let processing = DispatchQueue(label: "br.com.momentra.locked-camera.photos", qos: .utility)
    private var device: AVCaptureDevice?
    private var scale: ZoomScale?
    private var destination: URL?
    private var stampContext: MomentraCaptureContext?
    private var capturedLocation: CLLocation?
    private var capturedHeading: CLHeading?
    private var capturedAt = Date()
    private var captureAspect: PhotoAspect = .standard
    private var captureRotation: CGFloat = 0
    private var sessionGeneration = UUID()
    private var capturedGeneration = UUID()
    @Published var activeDevice: AVCaptureDevice?
    @Published var zoomOptions: [CGFloat] = []
    @Published var selectedZoom: CGFloat = 1
    @Published var ready = false
    @Published var capturing = false
    @Published var error: String?
    @Published private(set) var sessionThumbnail: UIImage?

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.configure() }
                else { DispatchQueue.main.async { self?.error = "Permita o acesso à câmera para fotografar." } }
            }
        default: error = "Permita o acesso à câmera nos Ajustes do iPhone."
        }
    }

    private func configure() {
        queue.async {
            if self.session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                    let input = try? AVCaptureDeviceInput(device: device),
                    self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                    DispatchQueue.main.async { self.error = "Não foi possível iniciar a câmera." }
                    return
                }
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                self.session.addInput(input)
                self.session.addOutput(self.output)
                PhotoResolution.configure(self.output, for: device)
                if #available(iOS 18.0, *), self.session.supportsControls {
                    self.session.setControlsDelegate(self, queue: self.queue)
                    let zoom = AVCaptureSystemZoomSlider(device: device)
                    if self.session.canAddControl(zoom) { self.session.addControl(zoom) }
                }
                self.session.commitConfiguration()
                self.device = device
                let switches = device.virtualDeviceSwitchOverVideoZoomFactors
                let wideIndex = device.constituentDevices.firstIndex { $0.deviceType == .builtInWideAngleCamera }
                let wide: CGFloat
                if let index = wideIndex, index > 0, switches.indices.contains(index - 1) {
                    wide = CGFloat(truncating: switches[index - 1])
                } else { wide = 1 }
                self.scale = ZoomScale(wideFactor: wide, minimum: device.minAvailableVideoZoomFactor, maximum: device.maxAvailableVideoZoomFactor)
                if let factor = self.scale?.deviceFactor(for: 1), (try? device.lockForConfiguration()) != nil {
                    device.videoZoomFactor = factor
                    device.unlockForConfiguration()
                }
            }
            self.session.startRunning()
            DispatchQueue.main.async {
                self.activeDevice = self.device
                self.zoomOptions = self.scale?.options ?? []
                self.ready = self.session.isRunning
            }
        }
    }

    func stop() {
        ready = false
        sessionGeneration = UUID()
        sessionThumbnail = nil
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func flipCamera() {
        guard ready, !capturing else { return }
        ready = false
        queue.async {
            defer { DispatchQueue.main.async { self.ready = self.session.isRunning } }
            let next: AVCaptureDevice.Position = self.device?.position == .front ? .back : .front
            let candidate = (next == .back ? AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) : nil)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: next)
            guard let candidate, let input = try? AVCaptureDeviceInput(device: candidate),
                  let previous = self.session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first else { return }
            self.session.beginConfiguration()
            self.session.removeInput(previous)
            guard self.session.canAddInput(input) else {
                if self.session.canAddInput(previous) {
                    self.session.addInput(previous)
                    PhotoResolution.configure(self.output, for: previous.device)
                }
                self.session.commitConfiguration()
                return
            }
            self.session.addInput(input)
            PhotoResolution.configure(self.output, for: candidate)
            if #available(iOS 18.0, *), self.session.supportsControls {
                for control in self.session.controls { self.session.removeControl(control) }
                let zoom = AVCaptureSystemZoomSlider(device: candidate)
                if self.session.canAddControl(zoom) { self.session.addControl(zoom) }
            }
            self.session.commitConfiguration()
            self.device = candidate
            let switches = candidate.virtualDeviceSwitchOverVideoZoomFactors
            let wideIndex = candidate.constituentDevices.firstIndex { $0.deviceType == .builtInWideAngleCamera }
            let wide = wideIndex.flatMap { $0 > 0 && switches.indices.contains($0 - 1)
                ? CGFloat(truncating: switches[$0 - 1]) : nil } ?? 1
            self.scale = ZoomScale(wideFactor: wide, minimum: candidate.minAvailableVideoZoomFactor,
                                   maximum: candidate.maxAvailableVideoZoomFactor)
            if let factor = self.scale?.defaultDeviceFactor(frontFacing: candidate.position == .front),
               (try? candidate.lockForConfiguration()) != nil {
                candidate.videoZoomFactor = factor
                candidate.unlockForConfiguration()
            }
            let options = self.scale?.options ?? []
            let actualZoom = candidate.videoZoomFactor / wide
            DispatchQueue.main.async {
                self.activeDevice = candidate
                self.zoomOptions = options
                self.selectedZoom = actualZoom
            }
        }
    }

    func updateCaptureRotation(_ angle: CGFloat) { queue.async { self.captureRotation = angle } }

    func focus(at point: CGPoint, device: AVCaptureDevice, completion: @escaping (Bool) -> Void) {
        queue.async {
            let accepted = self.session.isRunning && !self.session.isInterrupted &&
                self.device === device && CameraPointFocus.apply(point: point, to: device)
            DispatchQueue.main.async { completion(accepted) }
        }
    }

    func setZoom(_ value: CGFloat) {
        queue.async {
            guard let device = self.device, let factor = self.scale?.deviceFactor(for: value) else { return }
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = factor
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.selectedZoom = value }
            }
            catch { DispatchQueue.main.async { self.error = "Não foi possível ajustar o zoom." } }
        }
    }

    func capture(directory: URL, context: MomentraCaptureContext?, location: CLLocation?, gpsEnabled: Bool, heading: CLHeading?,
                 aspect: PhotoAspect, flash: AVCaptureDevice.FlashMode, mirrorFrontPhoto: Bool) {
        guard ready, !capturing else { return }
        capturing = true
        let requestedAt = Date()
        let captureLocation = CapturePhotoLocation.selected(location, gpsEnabled: gpsEnabled, at: requestedAt)
        let generation = sessionGeneration
        queue.async {
            self.destination = directory
            self.stampContext = context
            self.capturedLocation = captureLocation
            self.capturedHeading = heading
            self.capturedAt = requestedAt
            self.capturedGeneration = generation
            self.captureAspect = aspect
            if let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(self.captureRotation) {
                connection.videoRotationAngle = self.captureRotation
            }
            if let connection = self.output.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = LockedCameraCapturePolicy.shouldMirrorPhoto(
                    frontFacing: self.device?.position == .front, enabled: mirrorFrontPhoto)
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            if self.output.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            PhotoResolution.prepare(settings, output: self.output, device: self.device)
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        PhotoResolution.resolved(photo)
        queue.async {
            guard error == nil, let directory = self.destination else {
                DispatchQueue.main.async {
                    self.capturing = false
                    self.error = "Não foi possível capturar a foto."
                }
                return
            }
            let context = self.stampContext
            let location = self.capturedLocation
            let heading = self.capturedHeading
            let date = self.capturedAt
            let generation = self.capturedGeneration
            let aspect = self.captureAspect
            DispatchQueue.main.async { self.capturing = false }
            self.processing.async {
                guard let jpeg = photo.fileDataRepresentation() else {
                    DispatchQueue.main.async { self.error = "Não foi possível ler a foto capturada." }
                    return
                }
                self.processPhoto(jpeg, in: directory, context: context, location: location,
                                  heading: heading, capturedAt: date, aspect: aspect, generation: generation)
            }
        }
    }

    private func processPhoto(_ jpeg: Data, in directory: URL, context: MomentraCaptureContext?,
                              location: CLLocation?, heading: CLHeading?, capturedAt: Date, aspect: PhotoAspect,
                              generation: UUID) {
        let captureID = UUID()
        let id = captureID.uuidString
        do { try jpeg.write(to: directory.appendingPathComponent(id).appendingPathExtension("jpg"), options: .atomic) }
        catch { DispatchQueue.main.async { self.error = "Não foi possível guardar a foto." }; return }
        var canScheduleCloud = false
        do {
            let metadataDir = directory.appendingPathComponent("Metadata", isDirectory: true)
            try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
            let pendingLocation: LockedCaptureMetadata.Location? = {
                guard let location, location.horizontalAccuracy >= 0,
                      CLLocationCoordinate2DIsValid(location.coordinate),
                      abs(location.timestamp.timeIntervalSince(capturedAt)) <= 60 else { return nil }
                return .init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                             accuracy: location.horizontalAccuracy, timestamp: location.timestamp)
            }()
            let metadata = LockedCaptureMetadata(captureID: captureID, capturedAt: capturedAt,
                profileID: context?.profileID, profileName: context?.profileName,
                cloudOwnerHash: context?.cloudOwnerHash, archivePlan: context?.archivePlan,
                profileScope: context?.profileScope, profileReviewRequired: context == nil ? true : nil,
                captureAspect: context == nil ? aspect.rawValue : nil, location: pendingLocation)
            guard metadata.isValid(for: captureID) else { throw CocoaError(.fileWriteInvalidFileName) }
            try JSONEncoder().encode(metadata).write(to: metadataDir.appendingPathComponent(id).appendingPathExtension("json"), options: .atomic)
            canScheduleCloud = metadata.archivePlan?.deliveries.isEmpty == false
        } catch {
            DispatchQueue.main.async {
                self.error = "A foto foi preservada, mas seu perfil e envio à nuvem não puderam ser preparados."
            }
        }
        let snapshot: StampSnapshot?
        if let context, context.stampEnabled {
            let layout = context.layoutData.flatMap { data in
                data.count <= 2000 ? try? JSONDecoder().decode(StampLayout.self, from: data) : nil
            } ?? StampLayout()
            snapshot = StampSnapshot(capturedAt: capturedAt, gpsEnabled: context.gpsEnabled, title: "",
                note: context.note, compact: context.compact, position: context.position, horizontal: context.horizontal,
                longDate: context.longDate, fontStyle: context.fontStyle, location: location, heading: heading,
                layout: layout)
        } else { snapshot = nil }
        guard let stamped = StampRenderer.render(jpeg, aspect: aspect, snapshot: snapshot,
                                                 metadataLocation: .capture(location)) else {
            DispatchQueue.main.async { self.error = "A foto original foi salva, mas não foi possível aplicar o carimbo." }; return
        }
        do {
            let processed = directory.appendingPathComponent("Processed", isDirectory: true)
            try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
            try stamped.write(to: processed.appendingPathComponent(id).appendingPathExtension("jpg"), options: .atomic)
        } catch {
            DispatchQueue.main.async { self.error = "A foto original foi salva, mas não foi possível guardar a cópia processada." }
            return
        }
        if let thumbnail = LockedCaptureThumbnail.make(from: stamped) {
            DispatchQueue.main.async {
                if self.sessionGeneration == generation { self.sessionThumbnail = thumbnail }
            }
        }
        if canScheduleCloud {
            let request = BGProcessingTaskRequest(identifier: LockedCaptureMetadata.cloudTaskIdentifier)
            request.requiresNetworkConnectivity = true
            request.requiresExternalPower = false
            request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
            try? BGTaskScheduler.shared.submit(request)
        }
        guard context?.saveToPhotos == true else { return }
        let authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            DispatchQueue.main.async { self.error = "A foto está em Capturas. Abra o Photomark e permita salvar no Fotos para usar essa opção." }
            return
        }
        PHPhotoLibrary.shared().performChanges({
            let creation = PHAssetCreationRequest.forAsset()
            creation.location = location
            creation.addResource(with: .photo, data: stamped, options: nil)
        }) { success, _ in
            if !success { DispatchQueue.main.async { self.error = "A foto está em Capturas, mas não foi possível salvá-la no Fotos." } }
        }
    }
}

@available(iOS 18.0, *)
extension LockedCameraModel: AVCaptureSessionControlsDelegate {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}
