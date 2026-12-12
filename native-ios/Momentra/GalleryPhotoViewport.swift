import SwiftUI

struct GalleryPhotoViewport<Placeholder: View>: View {
    let active: Bool
    @Binding var controlsHidden: Bool
    @Binding var zoomed: Bool
    let image: UIImage?
    let failed: Bool
    let retry: () -> Void
    @ViewBuilder let placeholder: () -> Placeholder
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var entire = false
    @State private var pinchStart: CGFloat?
    @State private var offset: CGSize = .zero
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let rendered = GalleryFraming.size(image: image?.size ?? size, viewport: size, entire: entire, scale: scale)
            ZStack {
                Color.black
                if active, let image {
                    Image(uiImage: image).resizable()
                        .frame(width: rendered.width, height: rendered.height)
                        .offset(GalleryFraming.bounded(CGSize(width: offset.width + drag.width, height: offset.height + drag.height),
                                                       rendered: rendered, viewport: size))
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .gesture(taps(size: size, image: image.size))
                        .simultaneousGesture(pinch(size: size, image: image.size))
                        .highPriorityGesture(pan(size: size, rendered: rendered), including: scale > 1 ? .all : .subviews)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Foto")
                        .accessibilityIdentifier("gallery-photo-viewport")
                        .accessibilityValue(scale > 1 ? "Ampliada" : (entire ? "Foto inteira" : "Preencher tela"))
                        .accessibilityAction(named: controlsHidden ? "Mostrar controles" : "Ocultar controles") { toggleControls() }
                        .accessibilityAction(named: entire ? "Preencher tela" : "Mostrar foto inteira") { reset(entire: !entire) }
                        .accessibilityAction(named: "Ampliar foto") { enlarge(at: CGPoint(x: size.width/2, y: size.height/2), size: size) }
                } else if active {
                    placeholder().frame(width: size.width, height: size.height).clipped().allowsHitTesting(false)
                    if failed {
                        Button("Tentar abrir novamente", action: retry)
                            .padding(12).modifier(GalleryControlSurface(rounded: true))
                    } else { ProgressView().padding(14).background(.thinMaterial, in: Circle()) }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .onChange(of: size) { _, _ in reset(entire: entire) }
        }
        .onChange(of: active) { _, visible in
            if !visible { scale = 1; entire = false; offset = .zero; pinchStart = nil }
        }
    }

    private func reset(entire: Bool) {
        scale = 1
        self.entire = entire
        offset = .zero
        zoomed = false
        pinchStart = nil
    }

    private func enlarge(at point: CGPoint, size: CGSize) {
        scale = 2.6
        offset = CGSize(width: (size.width/2 - point.x) * (scale - 1),
                        height: (size.height/2 - point.y) * (scale - 1))
        zoomed = true
    }

    private func taps(size: CGSize, image: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
            .onEnded { value in
                switch value {
                case .first(let tap):
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        controlsHidden = true
                        if scale > 1 { reset(entire: true) }
                        else if !entire && abs(image.width/image.height - size.width/max(1,size.height)) > 0.001 {
                            reset(entire: true)
                        } else { enlarge(at: tap.location, size: size) }
                    }
                case .second: toggleControls()
                }
            }
    }

    private func toggleControls() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            controlsHidden.toggle()
            if !controlsHidden { reset(entire: false) }
        }
    }

    private func pinch(size: CGSize, image: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil {
                    let fit = GalleryFraming.size(image: image, viewport: size, entire: true, scale: 1)
                    let fill = GalleryFraming.size(image: image, viewport: size, entire: false, scale: 1)
                    pinchStart = entire ? scale : scale * fill.width/max(1,fit.width)
                    entire = true
                }
                scale = min(12, max(1, (pinchStart ?? 1) * value.magnification))
                zoomed = scale > 1
            }
            .onEnded { _ in
                pinchStart = nil
                if scale <= 1.02 { reset(entire: true) }
            }
    }

    private func pan(size: CGSize, rendered: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, state, _ in if scale > 1 { state = value.translation } }
            .onEnded { value in
                guard scale > 1 else { return }
                offset = GalleryFraming.bounded(CGSize(width: offset.width + value.translation.width,
                    height: offset.height + value.translation.height), rendered: rendered, viewport: size)
            }
    }
}
