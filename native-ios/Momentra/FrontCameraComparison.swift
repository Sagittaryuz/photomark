#if FRONT_CAMERA_PROBE
import AVFoundation
import ImageIO
import SwiftUI
import UIKit

// The reference contains capability numbers only, never an image or identity.
struct FrontCameraComparisonReference {
    let token: UUID
    let zoom: Double
    let fieldOfView: Double
    let distortionCorrected: Bool
    let rotation: CGFloat
    let videoWidth: Int32
    let videoHeight: Int32
    let photoWidth: Int32
    let photoHeight: Int32
}

private struct ComparisonFrame {
    let thumbnail: UIImage
    let requested: String
    let resolved: String
    let width: Int
    let height: Int
    let zoom: Double
    let fieldOfView: Double
    let distortionCorrected: Bool
    let preset: String
    let videoFormat: String
}

private enum ComparisonError: LocalizedError {
    case unsupported, deferredUnsupported, cameraUnavailable, configuration, zoom, capture, timeout

    var errorDescription: String? {
        switch self {
        case .unsupported: return "O modo frontal de alta resolução não está disponível nesta configuração."
        case .deferredUnsupported: return "A entrega diferida não está disponível nesta configuração."
        case .cameraUnavailable: return "A câmera frontal não está disponível."
        case .configuration: return "Não foi possível preparar a câmera de teste."
        case .zoom: return "Não foi possível propor um zoom equivalente com este formato."
        case .capture: return "Não foi possível obter a foto de teste."
        case .timeout: return "A câmera não concluiu o teste no tempo esperado."
        }
    }
}

// This is a separate, explicitly opened diagnostic session. Camera data stays
// in memory: it does not touch Photos, the capture journal, or a cloud provider.
private final class FrontCameraComparisonRunner: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    @Published private(set) var status = "Abra a câmera frontal em 4:3 e prepare a comparação."
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var previewSession: AVCaptureSession?
    @Published private(set) var previewDevice: AVCaptureDevice?
    @Published private(set) var referenceImage: UIImage?
    @Published private(set) var alternativeImage: UIImage?
    @Published private(set) var automaticImage: UIImage?
    @Published private(set) var report: String?

    private enum Step { case reference, alternative, automatic, deferred }
    private let camera: CameraService
    private let aspect: String
    private let queue = DispatchQueue(label: "br.com.momentra.front-comparison")
    // Accessed on the main queue; prevents a delayed acquisition from reviving
    // a dismissed or superseded comparison.
    private var requestID = UUID()
    private var reference: FrontCameraComparisonReference?
    private var session: AVCaptureSession?
    private var output: AVCapturePhotoOutput?
    private var step: Step = .reference
    private var frame: ComparisonFrame?
    private var referenceFrame: ComparisonFrame?
    private var alternativeFrame: ComparisonFrame?
    private var automaticFrame: ComparisonFrame?
    private var deferredReport: FrontCameraDeferredReport?
    private var requested = "—"
    private var activeZoom = 1.0
    private var activeFieldOfView = 0.0
    private var activeDistortionCorrected = false
    private var activePreset = "—"
    private var activeVideoFormat = "—"
    private var captureID: Int64?
    private var generation = 0
    private var activeRequestID: UUID?

    init(camera: CameraService, aspect: String) {
        self.camera = camera
        self.aspect = aspect
    }

    func prepare() {
        guard !busy else { return }
        let currentRequest = UUID()
        requestID = currentRequest
        busy = true
        ready = false
        referenceImage = nil
        alternativeImage = nil
        automaticImage = nil
        report = nil
        status = "Preparando a câmera de referência…"
        camera.suspendForFrontComparison(aspect: aspect) { [self] reference in
            guard let reference else {
                if requestID == currentRequest {
                    busy = false
                    status = "Selecione a câmera frontal em 4:3 e tente novamente."
                }
                return
            }
            guard requestID == currentRequest else {
                camera.resumeAfterFrontComparison(token: reference.token)
                return
            }
            queue.async {
                self.activeRequestID = currentRequest
                self.reference = reference
                self.generation += 1
                self.referenceFrame = nil
                self.alternativeFrame = nil
                self.automaticFrame = nil
                self.deferredReport = nil
                do { try self.configure(.reference) }
                catch { self.finish(error: error) }
            }
        }
    }

    func compare() {
        guard ready else { return }
        ready = false
        status = "Capturando a referência…"
        queue.async { self.capture() }
    }

    func cancel() {
        requestID = UUID()
        busy = false
        ready = false
        status = "Teste cancelado."
        referenceImage = nil
        alternativeImage = nil
        automaticImage = nil
        report = nil
        previewSession = nil
        previewDevice = nil
        queue.async {
            self.generation += 1
            self.stopSession()
            self.releaseCamera()
            self.frame = nil
            self.referenceFrame = nil
            self.alternativeFrame = nil
            self.automaticFrame = nil
            self.deferredReport = nil
        }
    }

    private func configure(_ next: Step) throws {
        guard let reference else { throw ComparisonError.configuration }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw ComparisonError.cameraUnavailable }
        step = next
        let type: AVCaptureDevice.DeviceType = next == .reference ? .builtInWideAngleCamera : .builtInUltraWideCamera
        guard let device = AVCaptureDevice.default(type, for: .video, position: .front) else { throw ComparisonError.unsupported }
        let input = try AVCaptureDeviceInput(device: device)
        let nextSession = AVCaptureSession()
        let nextOutput = AVCapturePhotoOutput()
        nextSession.beginConfiguration()
        guard nextSession.canSetSessionPreset(.photo), nextSession.canAddInput(input), nextSession.canAddOutput(nextOutput) else {
            nextSession.commitConfiguration()
            throw ComparisonError.configuration
        }
        nextSession.sessionPreset = .photo
        nextSession.addInput(input)
        nextSession.addOutput(nextOutput)
        // In this stage, let the photo preset select the device format first.
        // The other experimental stages deliberately choose a format manually.
        if next == .automatic {
            nextSession.commitConfiguration()
            nextSession.beginConfiguration()
        }
        do {
            try device.lockForConfiguration()
            do {
                defer { device.unlockForConfiguration() }
                if next == .reference {
                    let video = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                    let corrected = device.isGeometricDistortionCorrectionEnabled
                    guard let fov = FrontCameraComparisonGeometry.fieldOfView(
                        uncorrected: Double(device.activeFormat.videoFieldOfView),
                        corrected: Double(device.activeFormat.geometricDistortionCorrectedVideoFieldOfView),
                        correctionEnabled: corrected),
                        video.width == reference.videoWidth, video.height == reference.videoHeight,
                        corrected == reference.distortionCorrected, abs(fov - reference.fieldOfView) < 0.01 else {
                        throw ComparisonError.configuration
                    }
                    guard reference.zoom >= Double(device.minAvailableVideoZoomFactor),
                          reference.zoom <= Double(device.maxAvailableVideoZoomFactor) else { throw ComparisonError.zoom }
                    device.videoZoomFactor = CGFloat(reference.zoom)
                    activeZoom = reference.zoom
                    activeFieldOfView = fov
                    activeDistortionCorrected = corrected
                } else {
                    guard #available(iOS 26.0, *) else { throw ComparisonError.unsupported }
                    if next != .automatic {
                        let candidates = device.formats.filter { format in
                            let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                            let largePhoto = format.supportedMaxPhotoDimensions.contains {
                                Int64($0.width) * Int64($0.height) > 16_000_000
                            }
                            return video.width == video.height && largePhoto && format.supportedDynamicAspectRatios.contains(.ratio4x3)
                        }
                        guard let format = candidates.max(by: { a, b in
                            let left = a.supportedMaxPhotoDimensions.map { Int64($0.width) * Int64($0.height) }.max() ?? 0
                            let right = b.supportedMaxPhotoDimensions.map { Int64($0.width) * Int64($0.height) }.max() ?? 0
                            return left < right
                        }) else { throw ComparisonError.unsupported }
                        device.activeFormat = format
                    }
                    let format = device.activeFormat
                    let corrected = device.isGeometricDistortionCorrectionEnabled
                    let fov: Double
                    if format.supportedDynamicAspectRatios.contains(.ratio4x3) {
                        device.setDynamicAspectRatio(.ratio4x3, completionHandler: nil)
                        fov = Double(format.videoFieldOfView(for: .ratio4x3, geometricDistortionCorrected: corrected))
                    } else {
                        guard next == .automatic, let value = FrontCameraComparisonGeometry.fieldOfView(
                            uncorrected: Double(format.videoFieldOfView),
                            corrected: Double(format.geometricDistortionCorrectedVideoFieldOfView),
                            correctionEnabled: corrected) else { throw ComparisonError.unsupported }
                        fov = value
                    }
                    guard let zoom = FrontCameraComparisonGeometry.zoomMatchingHorizontalField(
                        referenceDegrees: reference.fieldOfView, referenceZoom: reference.zoom,
                        candidateDegrees: fov, minimum: Double(device.minAvailableVideoZoomFactor),
                        maximum: Double(device.maxAvailableVideoZoomFactor)) else { throw ComparisonError.zoom }
                    device.videoZoomFactor = CGFloat(zoom)
                    activeZoom = zoom
                    activeFieldOfView = fov
                    activeDistortionCorrected = corrected
                }
            }
            nextOutput.maxPhotoQualityPrioritization = .quality
            if nextOutput.isAutoDeferredPhotoDeliverySupported {
                nextOutput.isAutoDeferredPhotoDeliveryEnabled = next == .deferred
            } else if next == .deferred {
                throw ComparisonError.deferredUnsupported
            }
            guard let maximum = PhotoResolution.largest(device.activeFormat.supportedMaxPhotoDimensions,
                    dimensions: { ($0.width, $0.height) }) else { throw ComparisonError.unsupported }
            if next == .reference && (maximum.width != reference.photoWidth || maximum.height != reference.photoHeight) {
                throw ComparisonError.configuration
            }
            nextOutput.maxPhotoDimensions = maximum
            requested = "\(maximum.width)x\(maximum.height)"
        } catch {
            nextSession.commitConfiguration()
            throw error
        }
        nextSession.commitConfiguration()
        session = nextSession
        output = nextOutput
        activePreset = nextSession.sessionPreset == .photo ? "foto" :
            (nextSession.sessionPreset == .inputPriority ? "formato manual" : "outro")
        let activeVideo = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        activeVideoFormat = "\(activeVideo.width)x\(activeVideo.height)"
        frame = nil
        nextSession.startRunning()
        guard nextSession.isRunning else { throw ComparisonError.cameraUnavailable }
        let expected = generation
        let currentRequest = activeRequestID
        DispatchQueue.main.async {
            guard self.requestID == currentRequest else { return }
            self.previewSession = nextSession
            self.previewDevice = device
            self.status = next == .reference ? "Posicione o iPhone e mantenha-o imóvel. Depois toque em Comparar." : "Comparando os modos da câmera…"
            self.ready = next == .reference
        }
        if next != .reference {
            queue.asyncAfter(deadline: .now() + 1.5) {
                guard self.generation == expected else { return }
                if #available(iOS 26.0, *), device.activeFormat.supportedDynamicAspectRatios.contains(.ratio4x3),
                   device.dynamicAspectRatio != .ratio4x3 {
                    self.finish(error: ComparisonError.configuration)
                    return
                }
                self.capture()
            }
        }
    }

    private func capture() {
        guard let output, let session, session.isRunning,
              let connection = output.connection(with: .video), connection.isActive, connection.isEnabled,
              let reference else { finish(error: ComparisonError.configuration); return }
        if connection.isVideoRotationAngleSupported(reference.rotation) { connection.videoRotationAngle = reference.rotation }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .quality
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        captureID = settings.uniqueID
        let expected = generation
        output.capturePhoto(with: settings, delegate: self)
        queue.asyncAfter(deadline: .now() + 20) {
            guard self.generation == expected, self.captureID == settings.uniqueID else { return }
            self.finish(error: ComparisonError.timeout)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let dimensions = photo.resolvedSettings.photoDimensions
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            guard self.captureID == id, let data,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1200
                  ] as CFDictionary) else { return }
            let portrait = self.step == .alternative
                ? (self.referenceFrame.map { $0.thumbnail.size.height > $0.thumbnail.size.width } ?? true)
                : thumbnail.height >= thumbnail.width
            guard let cropped = Self.standardCrop(thumbnail, portrait: portrait) else { return }
            self.frame = ComparisonFrame(thumbnail: UIImage(cgImage: cropped), requested: self.requested,
                resolved: "\(dimensions.width)x\(dimensions.height)", width: width, height: height,
                zoom: self.activeZoom, fieldOfView: self.activeFieldOfView,
                distortionCorrected: self.activeDistortionCorrected, preset: self.activePreset,
                videoFormat: self.activeVideoFormat)
            if self.step == .deferred {
                self.deferredReport = .direct(file: FrontCameraProbeDimensions(width: width, height: height))
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCapturingDeferredPhotoProxy proxy: AVCaptureDeferredPhotoProxy?, error: Error?) {
        guard error == nil, let proxy else { return }
        let settings = proxy.resolvedSettings
        let id = settings.uniqueID
        let expected = settings.photoDimensions
        let preview = settings.deferredPhotoProxyDimensions
        // Read dimensions only. Do not serialize, save or send the proxy.
        queue.async {
            guard self.captureID == id, self.step == .deferred else { return }
            self.deferredReport = .proxy(
                expected: FrontCameraProbeDimensions(width: Int(expected.width), height: Int(expected.height)),
                preview: FrontCameraProbeDimensions(width: Int(preview.width), height: Int(preview.height)))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async {
            guard self.captureID == settings.uniqueID else { return }
            self.captureID = nil
            guard error == nil else { self.finish(error: ComparisonError.capture); return }
            self.stopSession()
            switch self.step {
            case .reference:
                guard let frame = self.frame else { self.finish(error: ComparisonError.capture); return }
                self.referenceFrame = frame
                let currentRequest = self.activeRequestID
                DispatchQueue.main.async {
                    guard self.requestID == currentRequest else { return }
                    self.referenceImage = frame.thumbnail
                }
                do { try self.configure(.alternative) }
                catch { self.finish(error: error) }
            case .alternative:
                guard let frame = self.frame, self.referenceFrame != nil else {
                    self.finish(error: ComparisonError.capture); return
                }
                self.alternativeFrame = frame
                let currentRequest = self.activeRequestID
                DispatchQueue.main.async {
                    guard self.requestID == currentRequest else { return }
                    self.alternativeImage = frame.thumbnail
                }
                do { try self.configure(.automatic) }
                catch { self.finish(error: error) }
            case .automatic:
                guard let frame = self.frame else { self.finish(error: ComparisonError.capture); return }
                self.automaticFrame = frame
                let currentRequest = self.activeRequestID
                DispatchQueue.main.async {
                    guard self.requestID == currentRequest else { return }
                    self.automaticImage = frame.thumbnail
                }
                self.beginDeferred()
            case .deferred:
                self.complete(deferred: self.deferredReport ?? .failed)
            }
        }
    }

    private func beginDeferred() {
        do { try configure(.deferred) }
        catch ComparisonError.deferredUnsupported { complete(deferred: .unsupported) }
        catch { complete(deferred: .failed) }
    }

    private func complete(deferred: FrontCameraDeferredReport) {
        guard let original = referenceFrame, let alternative = alternativeFrame else {
            finish(error: ComparisonError.capture); return
        }
        let description = Self.describe(reference: original, alternative: alternative,
                                        automatic: automaticFrame, deferred: deferred)
        let currentRequest = activeRequestID
        DispatchQueue.main.async {
            guard self.requestID == currentRequest else { return }
            self.report = description
        }
        finish(error: nil)
    }

    private static func standardCrop(_ image: CGImage, portrait: Bool) -> CGImage? {
        guard let rect = FrontCameraComparisonGeometry.crop4x3(width: image.width, height: image.height,
                                                                 portrait: portrait) else { return nil }
        return image.cropping(to: rect)
    }

    private static func describe(reference: ComparisonFrame, alternative: ComparisonFrame,
                                 automatic: ComparisonFrame?, deferred: FrontCameraDeferredReport) -> String {
        func line(_ label: String, _ frame: ComparisonFrame) -> String {
            let short = min(frame.width, frame.height), long = max(frame.width, frame.height)
            let cropLong = min(long, short * 4 / 3)
            let cropShort = min(short, long * 3 / 4)
            let mp = Double(cropLong * cropShort) / 1_000_000
            return String(format: "%@: pedida=%@; recebida=%@; arquivo=%dx%d; recorte 4:3 calculado=%dx%d (%.2f MP); zoom=%.3f; fov=%.3f; correção=%@; preset=%@; vídeo=%@",
                          locale: Locale(identifier: "en_US_POSIX"), label, frame.requested, frame.resolved,
                          frame.width, frame.height, cropLong, cropShort, mp, frame.zoom, frame.fieldOfView,
                          frame.distortionCorrected ? "sim" : "não", frame.preset, frame.videoFormat)
        }
        let automaticLine = automatic.map { line("Preset foto automático", $0) } ?? "Preset foto automático: indisponível"
        return ["Photomark: comparação frontal sem salvar foto", line("Atual", reference),
                line("Alternativa", alternative), automaticLine, deferred.text,
                "Enquadramento: comparar visualmente as imagens disponíveis."].joined(separator: "\n")
    }

    private func stopSession() {
        captureID = nil
        if let session, session.isRunning { session.stopRunning() }
        session = nil
        output = nil
        let currentRequest = activeRequestID
        DispatchQueue.main.async {
            guard self.requestID == currentRequest else { return }
            self.previewSession = nil
            self.previewDevice = nil
        }
    }

    private func releaseCamera() {
        guard let token = reference?.token else { return }
        reference = nil
        camera.resumeAfterFrontComparison(token: token)
    }

    private func finish(error: Error?) {
        if error != nil, step == .automatic, referenceFrame != nil, alternativeFrame != nil {
            stopSession()
            automaticFrame = nil
            beginDeferred()
            return
        }
        if error != nil, step == .deferred, referenceFrame != nil, alternativeFrame != nil {
            stopSession()
            complete(deferred: .failed)
            return
        }
        let currentRequest = activeRequestID
        generation += 1
        stopSession()
        releaseCamera()
        frame = nil
        referenceFrame = nil
        alternativeFrame = nil
        automaticFrame = nil
        deferredReport = nil
        DispatchQueue.main.async {
            guard self.requestID == currentRequest else { return }
            self.busy = false
            self.ready = false
            self.status = error?.localizedDescription ?? "Compare as imagens e confira os quatro lados do enquadramento."
        }
    }
}

private struct FrontComparisonPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?

    func makeUIView(context: Context) -> PreviewView { PreviewView(frame: .zero) }
    func updateUIView(_ view: PreviewView, context: Context) {
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.update(device: device, onCaptureRotation: { _ in })
    }
}

struct FrontCameraComparisonView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var runner: FrontCameraComparisonRunner
    @State private var selectedImage = 0

    init(camera: CameraService, aspect: String) {
        _runner = StateObject(wrappedValue: FrontCameraComparisonRunner(camera: camera, aspect: aspect))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("Use uma cena sem dados pessoais, com referências nos quatro cantos. Apoie o iPhone e não o mova durante a comparação.")
                        .font(.subheadline)
                    Text("O Photomark não salva nem envia as imagens do teste. O iOS pode criar dados temporários de processamento, que são descartados pelo sistema.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let session = runner.previewSession {
                        FrontComparisonPreview(session: session, device: runner.previewDevice)
                            .aspectRatio(3 / 4, contentMode: .fit).frame(maxHeight: 430).background(.black)
                    } else if let original = runner.referenceImage, let alternative = runner.alternativeImage {
                        let image = selectedImage == 1 ? alternative : (selectedImage == 2 ? runner.automaticImage ?? original : original)
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxHeight: 430).background(.black)
                        Picker("Imagem de teste", selection: $selectedImage) {
                            Text("Atual").tag(0)
                            Text("Alternativa").tag(1)
                            if runner.automaticImage != nil { Text("Automático").tag(2) }
                        }.pickerStyle(.segmented)
                    }
                    Text(runner.status).font(.subheadline)
                    if runner.ready {
                        Button("Comparar agora") { runner.compare() }.buttonStyle(.borderedProminent)
                    } else if !runner.busy {
                        Button("Preparar comparação") { selectedImage = 0; runner.prepare() }.buttonStyle(.borderedProminent)
                    } else {
                        ProgressView()
                    }
                    if let report = runner.report {
                        Button("Copiar resultado técnico") { UIPasteboard.general.string = report }
                        Text(report).font(.caption.monospaced()).textSelection(.enabled)
                        Text("Compare o enquadramento nas imagens. A dimensão prevista da foto diferida não confirma que um arquivo final foi produzido.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.padding()
            }
            .navigationTitle("Teste da câmera frontal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Concluído") { dismiss() } }
        }
        .onDisappear { runner.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { runner.cancel() } }
    }
}
#endif
