import SwiftUI
import UIKit

/// Uses UIKit's control tracking for taps and cancels that tap when a hold wins.
struct CameraTouchTarget: UIViewRepresentable {
    let value: String
    let tap: () -> Void
    let hold: () -> Void
    var label = "Abrir capturas"
    var hint = "Toque para abrir a galeria ou mantenha pressionado para compartilhar."
    var holdActionName = "Compartilhar fotos"
    var holdDuration = 0.3
    var identifier: String? = nil
    var enabled = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.backgroundColor = .clear
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        let gesture = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        gesture.minimumPressDuration = holdDuration
        gesture.cancelsTouchesInView = true
        button.addGestureRecognizer(gesture)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.tap = tap
        context.coordinator.hold = hold
        button.isEnabled = enabled
        button.accessibilityLabel = label
        button.accessibilityHint = hint
        button.accessibilityValue = value
        button.accessibilityIdentifier = identifier
        button.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: holdActionName, target: context.coordinator,
                                        selector: #selector(Coordinator.holdFromAccessibility))
        ]
        button.gestureRecognizers?.compactMap { $0 as? UILongPressGestureRecognizer }
            .first?.minimumPressDuration = holdDuration
    }

    final class Coordinator: NSObject {
        var tap: () -> Void = {}
        var hold: () -> Void = {}
        @objc func tapped() { tap() }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { hold() }
        }
        @objc func holdFromAccessibility() -> Bool {
            hold()
            return true
        }
    }
}
