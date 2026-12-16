import SwiftUI

struct PhotoAspectPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: String
    let close: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 4) { panel }
            } else {
                panel
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 16) {
            ZStack {
                Text("PROPORÇÃO").font(.subheadline.weight(.medium)).tracking(1.2)
                HStack {
                    Button(action: { FotomarcoHaptics.play(.buttons); close() }) {
                        Image(systemName: "chevron.left").font(PhotomarkControlMetrics.backSymbolFont)
                            .frame(width: PhotomarkControlMetrics.controlHeight, height: PhotomarkControlMetrics.controlHeight)
                            .modifier(GalleryControlSurface(rounded: true))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar proporções")
                    Spacer()
                }
            }
            Text(selection).font(.system(size: 32, weight: .regular))
                .contentTransition(.numericText())
            HStack(spacing: 0) {
                ForEach(PhotoAspect.allCases, id: \.rawValue) { aspect in
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { selection = aspect.rawValue }
                    } label: {
                        ZStack {
                            Image(systemName: "viewfinder").font(.system(size: 30, weight: .medium))
                            Text(aspect.rawValue).font(.system(size: 10, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .contentShape(Capsule())
                        .modifier(GalleryControlSurface(rounded: true, tint: selection == aspect.rawValue ? .yellow : .white))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Proporção \(aspect.rawValue)")
                    .accessibilityAddTraits(selection == aspect.rawValue ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 24)
        .modifier(AspectPanelSurface())
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 8).padding(.bottom, 6)
    }
}

private struct AspectPanelSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content.background(Color(white: 0.09), in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}
