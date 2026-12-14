import SwiftUI

struct CameraProfileBadge: View {
    static let circleDiameter: CGFloat = 54
    static let capsuleHeight: CGFloat = 24
    // Leave five points clear above the outside edge of the 2 pt ring.
    // Anchor to the ring, independently of the badge text and hit area.
    static let ringGap: CGFloat = 5
    static func anchor(in controlHeight: CGFloat) -> CGFloat {
        (controlHeight - circleDiameter) / 2 - 1 - ringGap
    }

    let name: String
    let organization: Bool
    let automatic: Bool
    var waiting = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: waiting ? "location.slash" : organization ? "building.2.fill" : "person.fill")
                .frame(width: 12)
                .accessibilityHidden(true)
            Text(verbatim: name)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
                .layoutPriority(1)
            Image(systemName: "location.fill")
                .frame(width: 10)
                .foregroundStyle(.yellow)
                .opacity(automatic ? 1 : 0)
                .accessibilityHidden(true)
        }
        .font(.caption2.weight(.semibold))
        // A fixed view must never draw letters outside the capsule at accessibility sizes.
        // VoiceOver and the profile menu continue to expose the full name.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .frame(height: Self.capsuleHeight)
        .modifier(GalleryControlSurface(rounded: true, tint: .white, interactive: false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(waiting ? "Aguardando confirmação da localização" : automatic ? "Selecionado por localização" : "")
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
