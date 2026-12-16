import SwiftUI

/// The ✓ in the top right of a page or sheet that edits something: Apple's
/// Done. iOS 26 draws it itself (role .confirm: a checkmark in the tinted
/// glass); before that it is a bold checkmark in the accent colour.
struct ToolbarDoneButton: View {
    var enabled = true
    /// Shown in its place while the change is being made.
    var busy = false
    let action: () -> Void

    var body: some View {
        if busy {
            ProgressView()
                .accessibilityLabel("Saving")
        } else if #available(iOS 26, *) {
            Button(role: .confirm, action: action)
                .disabled(!enabled)
                .accessibilityLabel("Done")
        } else {
            Button(action: action) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
            }
            .disabled(!enabled)
            .accessibilityLabel("Done")
        }
    }
}

/// The ✕ in the top left that leaves without keeping the change.
struct ToolbarCancelButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            Button(role: .cancel, action: action)
                .accessibilityLabel("Cancel")
        } else {
            Button(action: action) {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Cancel")
        }
    }
}
