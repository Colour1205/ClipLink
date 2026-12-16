import SwiftUI

/// Me › Device Name: what your other devices call this one (sent in beacons,
/// handshakes and the pairing code). Like the Remote IP, it edits a local
/// draft and publishes it only on the ✓ in the top right, which also goes
/// back; the back button leaves it as it was.
struct MeDeviceNameView: View {
    /// Not watched: only the Me fields are (see MeStore).
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var me = AppModel.shared.me
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @State private var loaded = false
    @FocusState private var fieldFocused: Bool

    private var saved: String { me.value.deviceNameOverride }
    /// The OS default, used while nothing is saved.
    private var defaultName: String {
        me.value.systemDeviceName.isEmpty ? ThisDeviceNoun.current : me.value.systemDeviceName
    }
    /// The draft as it would be stored: trimmed, capped at 64 characters.
    private var cleanedDraft: String { DeviceName.clean(draft) ?? "" }
    private var canSave: Bool { !cleanedDraft.isEmpty && cleanedDraft != saved }

    var body: some View {
        List {
            Section {
                Group {
                    TextField(defaultName, text: $draft)
                        .textInputAutocapitalization(.words)
                        .disableAutocorrection(true)
                        .submitLabel(.done)
                        .focused($fieldFocused)
                        .onSubmit(save)
                        .accessibilityLabel("Device name")

                    if !saved.isEmpty {
                        Button(role: .destructive) {
                            fieldFocused = false
                            draft = ""
                            model.setDeviceName("")
                        } label: {
                            Label("Use default name", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
                .meRow(transparency: settings.cardTransparency)
            }
        }
        .mePage(glow: settings.bottomGlow, accent: settings.accentTheme.color)
        .tint(settings.accentTheme.color)
        .navigationTitle("Device name")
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
        fieldFocused = false
        model.setDeviceName(cleanedDraft)
        dismiss()
    }
}
