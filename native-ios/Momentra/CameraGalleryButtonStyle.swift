import SwiftUI
import UIKit

/// Uses UIKit's control tracking for taps and cancels that tap when a hold wins.
struct CameraGalleryButtonStyle: PrimitiveButtonStyle {
    let value: String
    let hold: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .accessibilityHidden(true)
            .overlay {
                CameraGalleryTouchTarget(value: value, tap: configuration.trigger, hold: hold)
            }
    }
}

private struct CameraGalleryTouchTarget: UIViewRepresentable {
    let value: String
    let tap: () -> Void
    let hold: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.backgroundColor = .clear
        button.accessibilityLabel = "Abrir capturas"
        button.accessibilityHint = "Toque para abrir a galeria ou mantenha pressionado para compartilhar."
        button.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Compartilhar fotos", target: context.coordinator,
                                        selector: #selector(Coordinator.shareFromAccessibility))
        ]
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        let gesture = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        gesture.minimumPressDuration = 0.3
        gesture.cancelsTouchesInView = true
        button.addGestureRecognizer(gesture)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.tap = tap
        context.coordinator.hold = hold
        button.accessibilityValue = value
    }

    final class Coordinator: NSObject {
        var tap: () -> Void = {}
        var hold: () -> Void = {}
        @objc func tapped() { tap() }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { hold() }
        }
        @objc func shareFromAccessibility() -> Bool {
            hold()
            return true
        }
    }
}
