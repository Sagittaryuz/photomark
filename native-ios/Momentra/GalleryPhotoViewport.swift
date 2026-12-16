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
    @State private var entire = true
    @GestureState private var magnification: MagnifyGesture.Value?
    @State private var offset: CGSize = .zero
    @GestureState(resetTransaction: Transaction(animation: .interactiveSpring(response: 0.30, dampingFraction: 1)))
    private var drag = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let frame = framing(for: magnification, image: image?.size ?? size, size: size)
            let rendered = frame.rendered
            ZStack {
                Color.black
                if active, let image {
                    Image(uiImage: image).resizable()
                        .frame(width: rendered.width, height: rendered.height)
                        .offset(GalleryFraming.pan(
                            CGSize(width: frame.offset.width + drag.width, height: frame.offset.height + drag.height),
                            rendered: rendered, viewport: size, resisting: !reduceMotion && drag != .zero))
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
                        .accessibilityAction(named: "Ampliar foto") { enlarge(at: CGPoint(x: size.width/2, y: size.height/2), size: size, image: image.size) }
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
            .onChange(of: size) { oldSize, newSize in
                // Showing or hiding the toolbars changes the viewport after the double tap.
                guard active, let image, scale > 1, oldSize.width > 0, oldSize.height > 0,
                      newSize.width > 0, newSize.height > 0 else { return }
                let old = GalleryFraming.size(image: image.size, viewport: oldSize, entire: entire, scale: scale)
                let next = GalleryFraming.size(image: image.size, viewport: newSize, entire: entire, scale: scale)
                let factor = next.width / max(1, old.width)
                offset = GalleryFraming.bounded(CGSize(width: offset.width * factor, height: offset.height * factor),
                                                rendered: next, viewport: newSize)
            }
            .onChange(of: magnification != nil) { _, pinching in
                if active { zoomed = pinching || scale > 1 }
            }
        }
        .onChange(of: active) { _, visible in
            if !visible { scale = 1; entire = true; offset = .zero }
        }
    }

    private func reset(entire: Bool) {
        scale = 1
        self.entire = entire
        offset = .zero
        zoomed = false
    }

    private func enlarge(at point: CGPoint, size: CGSize, image: CGSize) {
        let next: CGFloat = 2.6
        let rendered = GalleryFraming.size(image: image, viewport: size, entire: entire, scale: next)
        offset = GalleryFraming.anchored(offset, factor: next / scale, at: point, rendered: rendered, viewport: size)
        scale = next
        zoomed = true
    }

    private func taps(size: CGSize, image: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
            .onEnded { value in
                switch value {
                case .first(let tap):
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.30, bounce: 0)) {
                        controlsHidden = true
                        if scale > 1 { reset(entire: true) }
                        else if !entire && abs(image.width/image.height - size.width/max(1,size.height)) > 0.001 {
                            reset(entire: true)
                        } else { enlarge(at: tap.location, size: size, image: image) }
                    }
                case .second: toggleControls()
                }
            }
    }

    private func toggleControls() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            controlsHidden.toggle()
            if !controlsHidden { reset(entire: true) }
        }
    }

    private func framing(for value: MagnifyGesture.Value?, image: CGSize, size: CGSize)
        -> (rendered: CGSize, offset: CGSize, scale: CGFloat) {
        let initial = GalleryFraming.size(image: image, viewport: size, entire: entire, scale: scale)
        guard let value, initial.width > 0 else { return (initial, offset, scale) }
        let fit = GalleryFraming.size(image: image, viewport: size, entire: true, scale: 1)
        let next = min(12, max(1, initial.width / max(1, fit.width) * value.magnification))
        let rendered = GalleryFraming.size(image: image, viewport: size, entire: true, scale: next)
        let point = CGPoint(x: value.startAnchor.x * size.width, y: value.startAnchor.y * size.height)
        let position = GalleryFraming.anchored(offset, factor: rendered.width / initial.width,
                                              at: point, rendered: rendered, viewport: size)
        return (rendered, position, next)
    }

    private func pinch(size: CGSize, image: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($magnification) { value, state, _ in state = value }
            .onEnded { value in
                guard active else { return }
                let result = framing(for: value, image: image, size: size)
                if result.scale <= 1.02 { reset(entire: true); return }
                entire = true
                scale = result.scale
                offset = result.offset
                zoomed = true
            }
    }

    private func pan(size: CGSize, rendered: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, state, _ in if scale > 1 && magnification == nil { state = value.translation } }
            .onEnded { value in
                guard scale > 1, magnification == nil else { return }
                offset = GalleryFraming.bounded(CGSize(width: offset.width + value.translation.width,
                    height: offset.height + value.translation.height), rendered: rendered, viewport: size)
            }
    }
}
