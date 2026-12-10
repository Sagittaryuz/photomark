import SwiftUI

struct CameraProfileBadge: View {
    static let circleDiameter: CGFloat = 54
    // Match the Personal badge: its bottom stays 1 pt inside the ring's top,
    // regardless of name height, icon, or the surrounding hit area.
    static func anchor(in controlHeight: CGFloat) -> CGFloat {
        (controlHeight - circleDiameter) / 2 + 1
    }

    let name: String
    let organization: Bool
    let automatic: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: organization ? "building.2.fill" : "person.fill")
                .accessibilityHidden(true)
            Text(verbatim: name)
                .multilineTextAlignment(.center)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if automatic {
                Image(systemName: "location.fill")
                    .accessibilityLabel("Selecionado por localização")
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .modifier(GalleryControlSurface(rounded: true, interactive: false))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("camera.profile.name")
    }
}

struct ProfileLayoutIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 1.7)
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    Image(systemName: "person.crop.circle").resizable().scaledToFit()
                    RoundedRectangle(cornerRadius: 1.5).stroke(.white, lineWidth: 1.2)
                }
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5).stroke(.white, lineWidth: 1.2)
                    RoundedRectangle(cornerRadius: 1.5).stroke(.white, lineWidth: 1.2)
                }
            }.padding(4)
        }.foregroundStyle(.white)
    }
}
