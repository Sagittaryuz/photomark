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

    @State private var aligned = false
    @State private var flash: Double = 0
    @State private var revealed = false
    private let size: CGFloat = 100
    private let gold = Color(red: 1, green: 0.8, blue: 0.13)

    var body: some View {
        ZStack {
            (appearance == .dark ? Color.black : Color.white).ignoresSafeArea()
            VStack(spacing: 16) {
                let border = RoundedRectangle(cornerRadius: 23, style: .continuous)
                ZStack {
                    Image("IconPreviewOriginal")
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .clipShape(border)
                        .environment(\.colorScheme, appearance.scheme)
                        .opacity(revealed || reduceMotion ? 1 : 0.45)
                    Image(systemName: "location.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(gold)
                        .rotationEffect(.degrees(aligned ? 0 : -24))
                        .scaleEffect(aligned ? 0.82 : 0.72)
                        .offset(x: aligned ? 0 : -38, y: aligned ? 2 : 35)
                        .opacity(revealed || reduceMotion ? 0 : 1)
                    border
                        .fill(.white.opacity(flash * 0.32))
                        .overlay { border.strokeBorder(.white.opacity(flash * 0.86), lineWidth: 1.5) }
                        .shadow(color: .white.opacity(flash * 0.38), radius: 13)
                        .frame(width: size, height: size)
                }
                Text("Photomark")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(appearance == .dark ? Color.white : Color.black)
                Group {
                    let indicator = appearance == .dark ? gold : Color(white: 0.28)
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
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            withAnimation(.easeOut(duration: 0.38)) { aligned = true }
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            revealed = true
            flash = 1
            do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
            withAnimation(.easeOut(duration: 0.22)) { flash = 0 }
        }
    }
}
