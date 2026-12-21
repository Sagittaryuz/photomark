import SwiftUI

/// Shared camera controls keep the normal and locked camera visually aligned.
struct CameraOptionsControlLabel: View {
    let active: Bool

    var body: some View {
        Image(systemName: "circle.grid.3x3.fill").font(.title2)
            .frame(width: 54, height: 54)
            .modifier(GalleryControlSurface(rounded: true, tint: .white))
            .overlay(Circle().stroke(active ? Color.yellow : Color.white, lineWidth: 2))
    }
}

struct CameraProfileControlLabel: View {
    var body: some View {
        ProfileLayoutIcon()
            .frame(width: 29, height: 29)
            .frame(width: CameraProfileBadge.circleDiameter, height: CameraProfileBadge.circleDiameter)
            .modifier(GalleryControlSurface(rounded: true, tint: .white))
            .overlay(Circle().stroke(Color.yellow, lineWidth: 2))
    }
}

struct CameraGalleryPlaceholder: View {
    var body: some View {
        Image(systemName: "photo.on.rectangle").font(.title2)
            .frame(width: 52, height: 52)
            .background(.white.opacity(0.16), in: Circle())
    }
}

struct CameraGrid: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                for index in 1...2 {
                    let x = geometry.size.width * CGFloat(index) / 3
                    let y = geometry.size.height * CGFloat(index) / 3
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: geometry.size.height))
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                }
            }.stroke(.white.opacity(0.5), lineWidth: 0.5)
        }
    }
}

struct CameraOptionLabel: View {
    let title: String
    let symbol: String
    var active = false
    var showActiveRing = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(active ? Color.yellow : Color.white)
                .frame(width: 66, height: 66)
                .background(.black.opacity(0.5), in: Circle())
                .overlay { if showActiveRing && active { Circle().stroke(.yellow, lineWidth: 2) } }
            Text(title.uppercased()).font(.caption.weight(.medium))
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 105)
        .contentShape(Rectangle())
    }
}
