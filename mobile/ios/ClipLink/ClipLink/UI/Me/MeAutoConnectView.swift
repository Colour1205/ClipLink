import SwiftUI

/// Me › Auto connect (also the pairing sheet's Auto connect button): devices
/// with the same passcode trust each other on sight, without a QR code. The
/// switch on top turns it on or off; off keeps the passcode, so on again needs
/// no retyping. Below it the passcode can be set, changed or cleared at any
/// time; the next beacon and handshake use the new state.
struct MeAutoConnectView: View {
    /// Not watched: only the stores below are (see MeState.swift).
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var me = AppModel.shared.me
    @ObservedObject private var progress = AppModel.shared.progress
    @EnvironmentObject private var settings: AppSettings

    @State private var passcode = ""
    @State private var changing = false
    @State private var confirmingClear = false
    /// Switched on with no passcode stored: the switch shows on while one is
    /// entered, and goes back off if the screen is left without one.
    @State private var wantsOn = false
    /// The value just tapped, shown until the engine's snapshot catches up
    /// (it publishes a moment later), so the switch doesn't bounce back.
    @State private var pendingOn: Bool?
    @FocusState private var fieldFocused: Bool

    private var isSet: Bool { me.value.hasPassphrase }
    private var isOn: Bool { me.value.autoConnect }
    private var showsStatus: Bool { isSet && !changing }
    /// The only rule, the same on every platform: not blank once trimmed
    /// (the engine derives the key from the trimmed passcode).
    private var isEntered: Bool { !passcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSubmit: Bool { isEntered && !progress.value.passcodeBusy }

    var body: some View {
        List {
            toggleSection
            if showsStatus {
                statusSection
            } else {
                entrySection
            }
        }
        .mePage(glow: settings.bottomGlow, accent: settings.accentTheme.color)
        .tint(settings.accentTheme.color)
        .navigationTitle("Auto connect")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.default, value: showsStatus)
        .onChange(of: isOn) { on in
            if on { wantsOn = false }
            pendingOn = nil
        }
        .onDisappear {
            changing = false
            passcode = ""
            wantsOn = false
            pendingOn = nil
        }
    }

    // MARK: - The switch

    private var toggleSection: some View {
        Section {
            Toggle(isOn: autoConnectBinding) {
                MeRowLabel(title: "Auto connect", systemImage: "bolt.horizontal.circle.fill", tint: .green)
            }
            .disabled(progress.value.passcodeBusy)
            .meRow(transparency: settings.cardTransparency)
        }
    }

    private var autoConnectBinding: Binding<Bool> {
        Binding(
            get: { pendingOn ?? (isOn || wantsOn) },
            set: { on in
                Haptics.tap(settings.haptics)
                if !on {
                    wantsOn = false
                    fieldFocused = false
                    pendingOn = false
                    model.setAutoConnect(false)
                } else if isSet {
                    pendingOn = true
                    model.setAutoConnect(true)
                } else {
                    // A passcode first: setting one turns it on (see submit).
                    pendingOn = nil
                    wantsOn = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { fieldFocused = true }
                }
            }
        )
    }

    // MARK: - Passcode set

    private var statusSection: some View {
        Section {
            Group {
                Button {
                    passcode = ""
                    changing = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { fieldFocused = true }
                } label: {
                    Label("Change passcode", systemImage: "pencil")
                }
                // Both wait out a set that's still deriving (the user left
                // and came back): it would land after a clear and undo it.
                .disabled(progress.value.passcodeBusy)

                Button(role: .destructive) {
                    confirmingClear = true
                } label: {
                    Label("Clear passcode", systemImage: "trash")
                }
                .disabled(progress.value.passcodeBusy)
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
                    .disabled(progress.value.passcodeBusy)
                    .accessibilityLabel("Passcode")

                Button(action: submit) {
                    HStack(spacing: 8) {
                        Label("Set passcode", systemImage: "checkmark")
                        Spacer(minLength: 8)
                        // Deriving the key can take a moment.
                        if progress.value.passcodeBusy { DelayedReveal() }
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
                    .disabled(progress.value.passcodeBusy)
                }
            }
            .meRow(transparency: settings.cardTransparency)
        }
    }

    /// The engine turns Auto connect on with the first passcode stored; a
    /// changed one leaves the switch as it is.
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
