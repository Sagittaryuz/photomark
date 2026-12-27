#if FRONT_CAMERA_PROBE
import Foundation

// A proxy reports what the system intends to render, not a delivered image.
struct FrontCameraProbeDimensions: Equatable {
    let width: Int
    let height: Int

    init?(width: Int, height: Int) {
        guard width > 0, height > 0 else { return nil }
        self.width = width
        self.height = height
    }

    var label: String { "\(width)x\(height)" }
}

enum FrontCameraDeferredReport: Equatable {
    case proxy(expected: FrontCameraProbeDimensions?, preview: FrontCameraProbeDimensions?)
    case direct(file: FrontCameraProbeDimensions?)
    case unsupported
    case failed

    var text: String {
        switch self {
        case .proxy(let expected, let preview):
            return "Diferida: proxy recebido; final previsto=\(expected?.label ?? "indisponível"); proxy=\(preview?.label ?? "indisponível"); arquivo final não recebido nem salvo"
        case .direct(let file):
            return "Diferida: sistema entregou foto direta; arquivo=\(file?.label ?? "indisponível"); sem proxy"
        case .unsupported:
            return "Diferida: não disponível nesta configuração"
        case .failed:
            return "Diferida: não foi possível concluir a medição"
        }
    }
}
#endif
