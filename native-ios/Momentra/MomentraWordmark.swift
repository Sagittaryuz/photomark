import SwiftUI
import AudioToolbox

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
    let isWaiting: Bool

    @State private var aligned = false
    @State private var flash: Double = 0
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
                    Circle()
                        .fill(.white.opacity(flash * 0.32))
                        .overlay { Circle().strokeBorder(.white.opacity(flash * 0.86), lineWidth: 1.5) }
                        .shadow(color: .white.opacity(flash * 0.38), radius: 13)
                        .frame(width: size, height: size)
                }
                Text("Photomark")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Group {
                    if isWaiting && !reduceMotion {
                        ProgressView().tint(gold).controlSize(.small)
                    } else {
                        Circle().fill(gold).frame(width: 5, height: 5)
                            .opacity(isWaiting ? 1 : 0)
                    }
                }
                .frame(height: 16)
            }
        }
        .accessibilityHidden(true)
        .task {
            if !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                withAnimation(.easeOut(duration: 0.38)) { aligned = true }
                do { try await Task.sleep(for: .milliseconds(380)) } catch { return }
                revealed = true
                flash = 1
                PhotomarkLaunchShutter.play()
                do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
                withAnimation(.easeOut(duration: 0.22)) { flash = 0 }
            } else {
                do { try await Task.sleep(for: .milliseconds(470)) } catch { return }
                PhotomarkLaunchShutter.play()
            }
        }
    }
}

private enum PhotomarkLaunchShutter {
    // System-sound playback uses the device's sound settings and leaves capture audio alone.
    private static let sound: SystemSoundID? = {
        guard let clip = Bundle.main.url(forResource: "PhotomarkLaunchShutter", withExtension: "wav") else { return nil }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(clip as CFURL, &id) == 0 else { return nil }
        return id
    }()

    static func play() {
        if let sound { AudioServicesPlaySystemSound(sound) }
    }
}
