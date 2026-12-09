import SwiftUI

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

struct PhotomarkLaunchMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PhotomarkLaunchAppearance.storageKey) private var appearance = PhotomarkLaunchAppearance.dark
    let isWaiting: Bool

    @State private var buttonPressed = false
    @State private var aperture: CGFloat = 1
    @State private var arrowVisible = false
    @State private var flash = 0.0

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()
            VStack(spacing: 14) {
                PhotomarkLaunchCamera(
                    darkFinish: appearance == .dark,
                    pressed: buttonPressed, aperture: aperture,
                    showArrow: arrowVisible || reduceMotion, flash: flash
                )
                Text("Photomark")
                    .font(.system(size: 23, weight: .semibold, design: .rounded))
                    .tracking(0.3)
                    .foregroundStyle(Color(white: 0.10))
                Group {
                    let indicator = Color(white: 0.32)
                    if isWaiting && !reduceMotion {
                        ProgressView().tint(indicator).controlSize(.small)
                    } else {
                        Circle().fill(indicator).frame(width: 5, height: 5)
                            .opacity(isWaiting ? 1 : 0)
                    }
                }
                .frame(height: 16)
            }
        }
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            do { try await Task.sleep(for: .milliseconds(105)) } catch { return }
            withAnimation(.easeIn(duration: 0.13)) {
                buttonPressed = true
                aperture = 0
            }
            do { try await Task.sleep(for: .milliseconds(145)) } catch { return }
            arrowVisible = true
            flash = 0.85
            do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
            withAnimation(.easeOut(duration: 0.26)) {
                buttonPressed = false
                aperture = 1
                flash = 0
            }
        }
    }
}

private struct PhotomarkLaunchCamera: View {
    let darkFinish: Bool
    let pressed: Bool
    let aperture: CGFloat
    let showArrow: Bool
    let flash: Double

    private var pearl: Color { Color(white: darkFinish ? 0.79 : 0.94) }
    private var steel: Color { Color(white: darkFinish ? 0.45 : 0.68) }
    private let amber = Color(red: 1.0, green: 0.73, blue: 0.08)

    var body: some View {
        ZStack {
            // Two physical controls sit behind the chassis, not on a badge.
            RoundedRectangle(cornerRadius: 3)
                .fill(.linearGradient(colors: [pearl, steel], startPoint: .top, endPoint: .bottom))
                .frame(width: 27, height: 11)
                .offset(x: 48, y: pressed ? -35 : -41)
            RoundedRectangle(cornerRadius: 3)
                .fill(.linearGradient(colors: [pearl, steel], startPoint: .top, endPoint: .bottom))
                .frame(width: 33, height: 16)
                .offset(x: -20, y: -43)
            let body = RoundedRectangle(cornerRadius: 15, style: .continuous)
            body.fill(.linearGradient(colors: [pearl, steel, pearl], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { body.strokeBorder(Color(white: 0.14).opacity(0.58), lineWidth: 1) }
                .frame(width: 159, height: 83)
                .shadow(color: .black.opacity(0.22), radius: 9, x: 0, y: 5)
            let face = RoundedRectangle(cornerRadius: 10, style: .continuous)
            face.fill(.linearGradient(colors: [Color(white: darkFinish ? 0.21 : 0.34), Color(white: darkFinish ? 0.08 : 0.17)],
                                      startPoint: .top, endPoint: .bottom))
                .overlay { face.strokeBorder(.white.opacity(0.22), lineWidth: 0.8) }
                .frame(width: 152, height: 59)
                .offset(y: 8)
            VStack(spacing: 3) {
                ForEach(0..<8, id: \.self) { _ in
                    Capsule().fill(.white.opacity(0.12)).frame(width: 18, height: 0.8)
                }
            }.offset(x: -56, y: 10)
            RoundedRectangle(cornerRadius: 3)
                .fill(.linearGradient(colors: [Color(white: 0.98), Color(white: 0.34)], startPoint: .top, endPoint: .bottom))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.55), lineWidth: 0.8) }
                .overlay { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(flash)) }
                .shadow(color: amber.opacity(flash * 0.70), radius: 9)
                .frame(width: 22, height: 12)
                .offset(x: 54, y: -22)
            Circle()
                .fill(amber.opacity(0.92))
                .frame(width: 3.8, height: 3.8)
                .offset(x: -59, y: -25)
            lens.offset(x: 4, y: 4)
        }
        .frame(width: 184, height: 120)
    }

    private var lens: some View {
        ZStack {
            Circle()
                .fill(.linearGradient(colors: [pearl, .black, steel], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(.black.opacity(0.52), lineWidth: 1) }
                .frame(width: 78, height: 78)
            Circle()
                .strokeBorder(.white.opacity(0.50), style: StrokeStyle(lineWidth: 1.2, dash: [0.65, 2.1]))
                .frame(width: 73, height: 73)
            Circle().fill(Color(white: 0.10)).frame(width: 65, height: 65)
            Circle().strokeBorder(amber.opacity(0.95), lineWidth: 1.35).frame(width: 61, height: 61)
            ZStack {
                Circle().fill(.radialGradient(colors: [Color(red: 0.26, green: 0.28, blue: 0.30), Color(white: 0.03)],
                                              center: .topLeading, startRadius: 1, endRadius: 51))
                if showArrow {
                    Circle().fill(.linearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.37), amber],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 39, height: 39)
                    Image(systemName: "location.fill")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(Color(white: 0.09))
                }
            }
            .frame(width: 54, height: 54)
            .mask { Circle().frame(width: 54 * aperture, height: 54 * aperture) }
            PhotomarkShutter(aperture: aperture)
                .fill(Color(white: 0.12), style: FillStyle(eoFill: true))
                .frame(width: 54, height: 54)
                .clipShape(Circle())
            Circle().strokeBorder(.white.opacity(flash * 0.80), lineWidth: 2).frame(width: 63, height: 63)
        }
        .frame(width: 78, height: 78)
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
