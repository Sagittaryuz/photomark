import SwiftUI

/// Shared measurements for equivalent camera, gallery and editor controls.
enum PhotomarkControlMetrics {
    static let controlHeight: CGFloat = 44
    static let headerSpacing: CGFloat = 8
    static let navigationRowHeight: CGFloat = 50
    static let compactTrayHeight: CGFloat = 260
    static let backSymbolFont: Font = .body.weight(.semibold)
    static let headerActionFont: Font = .body.weight(.semibold)

    static var compactTray: PresentationDetent { .height(compactTrayHeight) }
}

struct GalleryControlSurface: ViewModifier {
    var rounded = false
    var tint: Color = .primary
    var interactive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: rounded ? 999 : 15, style: .continuous)
        if reduceTransparency || contrast == .increased {
            let background = tint == .white || tint == .yellow ? Color(white: 0.13) : Color(uiColor: .secondarySystemBackground)
            content.foregroundStyle(tint)
                .background(background, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(tint.opacity(0.72), lineWidth: 1).allowsHitTesting(false)
                    }
                }
        } else if #available(iOS 26, *) {
            content.foregroundStyle(tint)
                .glassEffect(.regular.interactive(interactive && enabled && !reduceMotion), in: shape)
        } else {
            content.foregroundStyle(tint).background(.regularMaterial, in: shape)
        }
    }
}
