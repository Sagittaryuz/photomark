import SwiftUI
import UIKit

struct MomentraWordmark: View {
    private let symbolSize: CGFloat = 22

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Text("Phot").fixedSize().frame(width: 65, alignment: .trailing)
            // The mark is clipped from the original icon, preserving its exact arrow and gradient.
            Image("IconPreviewOriginal")
                .resizable()
                .frame(width: symbolSize * 1024 / 356, height: symbolSize * 1024 / 356)
                .offset(x: symbolSize * 5 / 356, y: -symbolSize * 18 / 356)
                .frame(width: symbolSize, height: symbolSize)
                .clipShape(Circle())
                .environment(\.colorScheme, .dark)
            Text("mark").fixedSize().frame(width: 65, alignment: .leading)
        }
        .font(.system(size: 23, weight: .bold, design: .rounded))
        .foregroundStyle(.white)
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photomark")
    }
}

enum PhotomarkLaunchAppearance: String, CaseIterable {
    static let storageKey = "native.launch.appearance"
    case light, dark

    var title: String { self == .light ? "Claro" : "Escuro" }
    var scheme: ColorScheme { self == .light ? .light : .dark }
}

struct PhotomarkCameraWordmark: View {
    // Use the exact lettering of the approved image, adapting the dark ink for the camera's dark toolbar.
    private static let titleArt: UIImage? = {
        guard let source = UIImage(named: "PhotomarkLoadingReference")?.cgImage else { return nil }
        let canvas = CGRect(x: 49, y: 881, width: 614, height: 176)
        guard let cropped = source.cropping(to: canvas) else { return nil }
        let w = cropped.width, h = cropped.height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: colorSpace, bitmapInfo: info),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        for offset in stride(from: 0, to: w * h * 4, by: 4) {
            let r = Int(bytes[offset]), g = Int(bytes[offset + 1]), b = Int(bytes[offset + 2])
            let spread = max(r, g, b) - min(r, g, b)
            if spread < 25 {
                let opacity = max(0, min(255, (246 - max(r, g, b)) * 255 / 220))
                let a = UInt8(opacity)
                bytes[offset] = a; bytes[offset + 1] = a; bytes[offset + 2] = a; bytes[offset + 3] = a
            } else {
                // Unmatte the yellow antialiasing without bringing the white background with it.
                let a = min(255, max(0, (253 - b) * 255 / 228))
                bytes[offset] = UInt8(max(0, min(a, r - 255 + a)))
                bytes[offset + 1] = UInt8(max(0, min(a, g - 255 + a)))
                bytes[offset + 2] = UInt8(max(0, min(a, b - 255 + a)))
                bytes[offset + 3] = UInt8(a)
            }
        }
        return context.makeImage().map { UIImage(cgImage: $0) }
    }()

    var body: some View {
        Group {
            if let art = Self.titleArt {
                Image(uiImage: art).resizable().scaledToFit()
            } else {
                HStack(spacing: 0) { Text("Photo").foregroundStyle(.white); Text("mark").foregroundStyle(.yellow) }
            }
        }
        .font(.system(size: 21, weight: .bold).italic())
        .frame(width: 122, height: 35)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photomark")
    }
}

struct PhotomarkLaunchMark: View {
    let showsProgress: Bool
    @AppStorage(PhotomarkLaunchAppearance.storageKey) private var appearance = PhotomarkLaunchAppearance.dark

    var body: some View {
        Group {
            switch appearance {
            case .light: PhotomarkLightLaunch(showsProgress: showsProgress)
            case .dark: PhotomarkTitaniumLaunch(showsProgress: showsProgress)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsProgress ? "Carregando" : "Photomark")
        .accessibilityIdentifier("camera.launch")
    }
}

private struct PhotomarkTitaniumLaunch: View {
    let showsProgress: Bool

    private static let artwork = Bundle.main.url(forResource: "Titanium", withExtension: "png", subdirectory: "LaunchArt")
        .flatMap { UIImage(contentsOfFile: $0.path) }

    var body: some View {
        GeometryReader { geo in
            // Only the outer background extends beyond portrait iPhone screens.
            if let artwork = Self.artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            if showsProgress {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.yellow)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.84)
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
    }
}

private struct PhotomarkLightLaunch: View {
    let showsProgress: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var aperture: CGFloat = 1
    @State private var flash = 0.0
    @State private var moving = false

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 708, geo.size.height / 1536)
            let w = 708 * scale, h = 1536 * scale
            ZStack(alignment: .topLeading) {
                Image("PhotomarkLoadingReference")
                    .resizable()
                    .frame(width: w, height: h)
                if aperture < 1 || flash > 0 {
                    PhotomarkShutter(aperture: aperture)
                        .fill(Color(white: 0.27), style: FillStyle(eoFill: true))
                        .overlay { Circle().fill(.white.opacity(flash)) }
                        .clipShape(Circle())
                        .frame(width: 312 * scale, height: 312 * scale)
                        .position(x: 354 * scale, y: 625 * scale)
                }
                // Animate the bar in the supplied artwork, without reporting a fictitious completion percentage.
                ZStack {
                    Color.white
                    if showsProgress {
                        Capsule().fill(Color(white: 0.85))
                        .overlay(alignment: .leading) {
                            Capsule().fill(
                                LinearGradient(colors: [.yellow, Color(red: 1, green: 0.71, blue: 0)],
                                               startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: 146 * scale)
                            .offset(x: reduceMotion ? 0 : (moving ? 304 : 0) * scale)
                        }
                        .clipShape(Capsule())
                        .frame(width: 450 * scale, height: 24 * scale)
                    }
                }
                .frame(width: 464 * scale, height: 34 * scale)
                .position(x: 355 * scale, y: 1177 * scale)
            }
            .frame(width: w, height: h)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .background(Color.white)
        .ignoresSafeArea()
        .task(id: showsProgress) {
            guard showsProgress, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) { moving = true }
        }
        .task {
            guard !reduceMotion else { return }
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            withAnimation(.easeIn(duration: 0.13)) { aperture = 0 }
            do { try await Task.sleep(for: .milliseconds(135)) } catch { return }
            flash = 0.35
            withAnimation(.easeOut(duration: 0.24)) { aperture = 1; flash = 0 }
        }
    }
}

private struct PhotomarkShutter: Shape {
    var aperture: CGFloat
    var animatableData: CGFloat {
        get { aperture }
        set { aperture = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        // A seven-sided iris, rounded out of sight at its full-open radius.
        let radius = min(rect.width, rect.height) * 0.57 * aperture
        let phase = Double(1 - aperture) * 0.72 - Double.pi / 2
        for i in 0..<7 {
            let a = Double(i) * 2 * Double.pi / 7 + phase
            let point = CGPoint(x: rect.midX + radius * CGFloat(cos(a)),
                                y: rect.midY + radius * CGFloat(sin(a)))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
