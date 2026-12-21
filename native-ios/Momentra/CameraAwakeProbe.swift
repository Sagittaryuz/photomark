import SwiftUI
import UIKit

/// A debug-only accessibility probe reads UIKit's actual idle-timer setting in UI tests.
struct CameraAwakeProbe: ViewModifier {
    let identifier: String

    @ViewBuilder func body(content: Content) -> some View {
        #if DEBUG
        content.overlay(alignment: .topLeading) {
            AwakeProbeView(identifier: identifier).frame(width: 1, height: 1).allowsHitTesting(false)
        }
        #else
        content
        #endif
    }
}

#if DEBUG
private struct AwakeProbeView: UIViewRepresentable {
    let identifier: String

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = identifier
        view.accessibilityLabel = "Estado de tela ativa"
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        override var accessibilityValue: String? {
            get { UIApplication.shared.isIdleTimerDisabled ? "Ativa" : "Normal" }
            set {}
        }
    }
}
#endif
