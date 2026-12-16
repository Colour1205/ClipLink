import SwiftUI
import UIKit

/// A UIKit tap laid over a SwiftUI control, for controls a second finger must
/// reach while the first is still on the screen (scrolling the list, say).
/// Before iOS 18 SwiftUI ignores a new finger in its views until every finger
/// has lifted; a UIKit recognizer takes it at once, and is allowed to
/// recognize alongside the list's own scrolling. The control underneath
/// stays what VoiceOver sees and activates: this layer is hidden from it.
struct SimultaneousTap: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.action = action
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
        }

        @objc func tapped() { action() }

        // The list scrolling under another finger must not keep this tap
        // from being recognized.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
