import SwiftUI

/// Me › Passcode: passcode auto-trust (the HarmonyOS flow). Devices with the
/// same passcode trust each other without a QR code. It can be set, changed
/// or cleared at any time; the next beacon and handshake use the new state.
struct MePasscodeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    @State private var passcode = ""
    @State private var changing = false
    @State private var confirmingClear = false
    @FocusState private var fieldFocused: Bool

    private var isSet: Bool { model.snapshot.hasPassphrase }
    private var showsStatus: Bool { isSet && !changing }
    /// The only rule, the same on every platform: not blank once trimmed
    /// (the engine derives the key from the trimmed passcode).
    private var isEntered: Bool { !passcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSubmit: Bool { isEntered && !model.passcodeBusy }

    var body: some View {
        List {
            if showsStatus {
                statusSection
            } else {
                entrySection
            }
        }
        .mePage(glow: settings.bottomGlow, accent: settings.accentTheme.color)
        .tint(settings.accentTheme.color)
        .navigationTitle("Passcode")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.default, value: showsStatus)
        .onDisappear {
            changing = false
            passcode = ""
        }
    }

    // MARK: - Passcode set

    private var statusSection: some View {
        Section {
            Group {
                Label {
                    Text("Passcode on")
                        .foregroundColor(Theme.connected)
                } icon: {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(Theme.connected)
                }

                Button {
                    passcode = ""
                    changing = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { fieldFocused = true }
                } label: {
                    Label("Change passcode", systemImage: "pencil")
                }
                // Both wait out a set that's still deriving (the user left
                // and came back): it would land after a clear and undo it.
                .disabled(model.passcodeBusy)

                Button(role: .destructive) {
                    confirmingClear = true
                } label: {
                    Label("Clear passcode", systemImage: "trash")
                }
                .disabled(model.passcodeBusy)
                .alert("Clear passcode?", isPresented: $confirmingClear) {
                    Button("Cancel", role: .cancel) {}
                    Button("Clear", role: .destructive) {
                        model.clearPassphrase()
                    }
                }
            }
            .meRow(transparency: settings.cardTransparency)
        }
    }

    // MARK: - Entering a passcode

    private var entrySection: some View {
        Section {
            Group {
                SecureField(isSet ? "New passcode" : "Shared passcode", text: $passcode)
                    .focused($fieldFocused)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .disabled(model.passcodeBusy)
                    .accessibilityLabel("Passcode")

                Button(action: submit) {
                    HStack(spacing: 8) {
                        Label("Set passcode", systemImage: "checkmark")
                        Spacer(minLength: 8)
                        // Deriving the key can take a moment.
                        if model.passcodeBusy { DelayedReveal() }
                    }
                }
                .disabled(!canSubmit)
                .accessibilityHint(isEntered ? "" : "Enter a passcode first.")

                if changing {
                    Button {
                        passcode = ""
                        fieldFocused = false
                        changing = false
                    } label: {
                        Label("Cancel", systemImage: "xmark")
                    }
                    .disabled(model.passcodeBusy)
                }
            }
            .meRow(transparency: settings.cardTransparency)
        }
    }

    private func submit() {
        guard canSubmit else { return }
        fieldFocused = false
        model.setPassphrase(passcode) { ok in
            guard ok else { return }
            passcode = ""
            changing = false
            Haptics.success(settings.haptics)
        }
    }
}
