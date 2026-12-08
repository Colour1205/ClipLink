import SwiftUI

/// Me › Tailscale IP. Edits a local draft and publishes it only on Save, so
/// half-typed text never reaches the pairing code or beacons (the HarmonyOS
/// quirk this avoids).
struct MeTailscaleView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    @State private var draft = ""
    @State private var loaded = false
    @State private var detected: String?
    @FocusState private var fieldFocused: Bool

    private var saved: String { model.snapshot.tailscaleIP }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            if let detected, detected != saved {
                Section {
                    Button {
                        draft = detected
                        Haptics.tap(settings.haptics)
                    } label: {
                        HStack(spacing: 12) {
                            MeRowLabel(title: "Use detected", systemImage: "wand.and.stars", tint: .indigo, titleColor: .accentColor)
                            Spacer(minLength: 8)
                            Text(detected)
                                .font(.body.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                    .accessibilityLabel("Use detected address \(detected)")
                    .meRow(transparency: settings.cardTransparency)
                }
            }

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
            detected = model.detectedTailscaleIP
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
