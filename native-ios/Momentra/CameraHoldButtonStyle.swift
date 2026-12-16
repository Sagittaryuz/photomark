import SwiftUI

/// A short press and a hold are mutually exclusive. Press feedback never fires the action.
struct CameraHoldButtonStyle: PrimitiveButtonStyle {
    let duration: Double
    let hold: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pressed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(enabled && pressed ? 0.72 : 1)
            .scaleEffect(enabled && pressed && !reduceMotion ? 0.97 : 1)
            .animation(pressed || reduceMotion ? nil : .spring(duration: 0.22, bounce: 0), value: pressed)
            .gesture(LongPressGesture(minimumDuration: duration)
                .updating($pressed) { value, state, _ in state = value }
                .exclusively(before: TapGesture())
                .onEnded { result in
                    guard enabled else { return }
                    switch result {
                    case .first: hold()
                    case .second: configuration.trigger()
                    }
                })
            .accessibilityAction { if enabled { configuration.trigger() } }
    }
}
