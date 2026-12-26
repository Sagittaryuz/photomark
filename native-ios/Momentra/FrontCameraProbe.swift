#if FRONT_CAMERA_PROBE
import Foundation

// Compiled only in the isolated hardware-diagnostics candidate. It intentionally
// accepts camera capability numbers only; it never reads an image or EXIF.
struct FrontCameraProbeReport {
    struct Active {
        let zoom: Double
        let aspect: String
        let output: String
        let quality: String
        let format: String
    }
    struct Alternative {
        enum Kind: String { case wide = "frontal angular", ultraWide = "frontal ultra-angular" }
        let kind: Kind
        let formats: [String]
    }
    struct Capture {
        let zoom: Double
        let aspect: String
        let requested: String
        var resolved: String?
    }

    let active: Active?
    let alternatives: [Alternative]
    var capture: Capture? = nil

    var text: String {
        guard let active else { return "Selecione a câmera frontal e abra novamente o diagnóstico." }
        let zoom = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), active.zoom)
        var lines = ["Photomark: diagnóstico da câmera frontal",
                     "zoom=\(zoom); proporção=\(active.aspect); saída=\(active.output); prioridade=\(active.quality)",
                     "formato ativo: \(active.format)"]
        if let capture {
            let zoom = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), capture.zoom)
            lines.append("última captura: zoom=\(zoom); proporção=\(capture.aspect); solicitada=\(capture.requested); recebida=\(capture.resolved ?? "pendente")")
        }
        for alternative in alternatives {
            lines.append("\(alternative.kind.rawValue):")
            lines.append(contentsOf: alternative.formats.isEmpty ? ["indisponível"] : alternative.formats)
        }
        return lines.joined(separator: "\n")
    }
}

#if os(iOS) && canImport(AVFoundation)
import AVFoundation

extension FrontCameraProbeReport {
    // Reads format metadata only. Does not create a session, capture or change
    // a device, and is called on CameraService's session queue.
    static func read(input: AVCaptureDeviceInput?, output: AVCapturePhotoOutput,
                     aspect: String, capture: Capture?) -> FrontCameraProbeReport {
        guard let device = input?.device, device.position == .front else {
            return .init(active: nil, alternatives: [])
        }
        let current = Active(zoom: Double(device.videoZoomFactor), aspect: aspect,
                             output: dimensions(output.maxPhotoDimensions), quality: quality(output.maxPhotoQualityPrioritization),
                             format: describe(device.activeFormat))
        let types: [(AVCaptureDevice.DeviceType, Alternative.Kind)] = [
            (.builtInWideAngleCamera, .wide), (.builtInUltraWideCamera, .ultraWide)
        ]
        let choices = types.map { type, kind -> Alternative in
            guard let camera = AVCaptureDevice.default(type, for: .video, position: .front) else {
                return Alternative(kind: kind, formats: [])
            }
            // Keep only numeric properties, deduplicate repeated formats and sort
            // deterministically so the report can be compared across runs.
            return Alternative(kind: kind, formats: Array(Set(camera.formats.map(describe))).sorted())
        }
        return .init(active: current, alternatives: choices, capture: capture)
    }

    private static func dimensions(_ value: CMVideoDimensions) -> String {
        "\(value.width)x\(value.height)"
    }

    private static func quality(_ value: AVCapturePhotoOutput.QualityPrioritization) -> String {
        switch value {
        case .speed: return "velocidade"
        case .balanced: return "equilibrada"
        case .quality: return "qualidade"
        @unknown default: return "desconhecida"
        }
    }

    private static func describe(_ format: AVCaptureDevice.Format) -> String {
        let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let photos = format.supportedMaxPhotoDimensions.map(dimensions).sorted().joined(separator: ",")
        let fov = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(format.videoFieldOfView))
        let threshold = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(format.videoZoomFactorUpscaleThreshold))
        return "vídeo=\(dimensions(video)); fov=\(fov); zoom-limite-vídeo=\(threshold); fotos=\(photos)"
    }
}
#endif
#endif
