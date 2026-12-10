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

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: rounded ? 999 : 15, style: .continuous)
        if #available(iOS 26, *) {
            content.foregroundStyle(tint)
                .glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content.foregroundStyle(tint).background(.regularMaterial, in: shape)
        }
    }
}
