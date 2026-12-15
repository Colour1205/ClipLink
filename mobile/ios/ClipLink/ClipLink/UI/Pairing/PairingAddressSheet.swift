import SwiftUI
import UIKit

/// Pair by address: a small sheet with one field (an address, or the pairing
/// info another device copied), Paste beside it, and Connect. On iOS 15,
/// which has no sheet heights, it is a plain sheet.
struct PairingAddressSheet: View {
    /// Not watched: only the stores below are (see MeState.swift).
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var progress = AppModel.shared.progress
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @FocusState private var focused: Bool

    private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    TextField("Address or pairing info", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .submitLabel(.go)
                        .onSubmit(connect)
                        .focused($focused)
                        .disabled(progress.value.pairInProgress)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                                .fill(Color(UIColor.tertiarySystemFill))
                        )
                        .accessibilityLabel("Address or pairing info")
                    pasteButton
                        .disabled(progress.value.pairInProgress)
                }
                Button(action: connect) {
                    HStack(spacing: 8) {
                        Label(progress.value.pairInProgress ? "Connecting…" : "Connect", systemImage: "link")
                        if progress.value.pairInProgress { DelayedReveal() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(trimmed.isEmpty || progress.value.pairInProgress)
                if let status = progress.value.pairStatus, !progress.value.pairInProgress {
                    Text(status)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .animation(.easeInOut(duration: 0.2), value: progress.value.pairStatus)
            .padding(Theme.pagePadding)
            .navigationTitle("Enter address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .navigationViewStyle(.stack)
        .modifier(PairingSmallSheet())
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
        }
    }

    @ViewBuilder
    private var pasteButton: some View {
        if #available(iOS 16.0, *) {
            // The system Paste button reads the pasteboard without iOS 16's
            // "Allow Paste" prompt.
            PasteButton(payloadType: String.self) { strings in
                let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                Task { @MainActor in
                    if !text.isEmpty { address = text }
                }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.roundedRectangle)
        } else {
            Button {
                if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    address = text
                } else {
                    model.showToast("Nothing to paste.")
                }
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
                    .labelStyle(.iconOnly)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Paste")
        }
    }

    private func connect() {
        let text = trimmed
        guard !text.isEmpty, !progress.value.pairInProgress else { return }
        focused = false
        Haptics.tap(settings.haptics)
        model.pair(with: text)
    }
}

/// A sheet only as tall as its few controls, where the system can do that
/// (iOS 16 and later).
private struct PairingSmallSheet: ViewModifier {
    func body(content: Content) -> some View {
        Group {
            if #available(iOS 16.0, *) {
                content.presentationDetents([.height(260), .medium])
            } else {
                content
            }
        }
    }
}
