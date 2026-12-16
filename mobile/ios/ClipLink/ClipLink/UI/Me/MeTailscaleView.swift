import SwiftUI

/// Me › Remote IP (an address paired devices reach this one at off the
/// LAN, such as a Tailscale IP). Edits a local draft and publishes it only
/// on the ✓ in the top right, which also goes back, so half-typed text never
/// reaches the pairing code or beacons (the HarmonyOS quirk this avoids).
/// The back button leaves it as it was.
struct MeTailscaleView: View {
    /// Not watched: only the Me fields are (see MeStore).
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var me = AppModel.shared.me
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @State private var loaded = false
    @FocusState private var fieldFocused: Bool

    private var saved: String { me.value.tailscaleIP }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedDraft.isEmpty && trimmedDraft != saved }

    var body: some View {
        List {
            Section {
                Group {
                    TextField("100.x.y.z", text: $draft)
                        .font(.body.monospacedDigit())
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .submitLabel(.done)
                        .focused($fieldFocused)
                        .onSubmit(save)
                        .accessibilityLabel("Remote IP")

                    if !saved.isEmpty {
                        Button(role: .destructive) {
                            fieldFocused = false
                            draft = ""
                            model.saveTailscaleIP("")
                        } label: {
                            Label("Clear", systemImage: "xmark.circle")
                        }
                    }
                }
                .meRow(transparency: settings.cardTransparency)
            }
        }
        .mePage(glow: settings.bottomGlow, accent: settings.accentTheme.color)
        .tint(settings.accentTheme.color)
        .navigationTitle("Remote IP")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                ToolbarDoneButton(enabled: canSave, action: save)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = saved
        }
    }

    private func save() {
        guard canSave else { return }
        guard model.saveTailscaleIP(trimmedDraft) else { return }
        fieldFocused = false
        dismiss()
    }
}
