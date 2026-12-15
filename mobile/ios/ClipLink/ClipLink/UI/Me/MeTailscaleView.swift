import SwiftUI

/// Me › Tailscale IP. Edits a local draft and publishes it only on Save, so
/// half-typed text never reaches the pairing code or beacons (the HarmonyOS
/// quirk this avoids).
struct MeTailscaleView: View {
    /// Not watched: only the Me fields are (see MeStore).
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var me = AppModel.shared.me
    @EnvironmentObject private var settings: AppSettings

    @State private var draft = ""
    @State private var loaded = false
    @FocusState private var fieldFocused: Bool

    private var saved: String { me.value.tailscaleIP }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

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
                        .accessibilityLabel("Tailscale IP")

                    Button(action: save) {
                        Label("Save", systemImage: "checkmark")
                    }
                    .disabled(trimmedDraft.isEmpty || trimmedDraft == saved)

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
        .navigationTitle("Tailscale IP")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = saved
        }
    }

    private func save() {
        guard !trimmedDraft.isEmpty, trimmedDraft != saved else { return }
        fieldFocused = false
        model.saveTailscaleIP(trimmedDraft)
    }
}
