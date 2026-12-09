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


struct PhotomarkLaunchMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var aligned = false
    @State private var revealed = false
    private let size: CGFloat = 80
    private let gold = Color(red: 1, green: 0.8, blue: 0.13)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    Circle().strokeBorder(gold.opacity(revealed || reduceMotion ? 0 : 0.6), lineWidth: 1.4)
                        .frame(width: size, height: size)
                    Image(systemName: "location.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(gold)
                        .rotationEffect(.degrees(aligned ? 0 : -24))
                        .scaleEffect(aligned ? 1 : 0.72)
                        .offset(x: aligned ? 0 : -28, y: aligned ? 0 : 25)
                        .opacity(revealed || reduceMotion ? 0 : 1)
                    Image("IconPreviewOriginal")
                        .resizable()
                        .frame(width: size * 1024 / 356, height: size * 1024 / 356)
                        .offset(x: size * 5 / 356, y: -size * 18 / 356)
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                        .environment(\.colorScheme, .dark)
                        .opacity(revealed || reduceMotion ? 1 : 0)
                }
                Text("Photomark")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            withAnimation(.easeOut(duration: 0.38)) { aligned = true }
            do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
            withAnimation(.easeInOut(duration: 0.18)) { revealed = true }
        }
    }
}
