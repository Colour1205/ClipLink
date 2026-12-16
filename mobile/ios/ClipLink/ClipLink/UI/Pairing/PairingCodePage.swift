import SwiftUI
import UIKit

/// The pairing sheet's This device page: this device's name, its pairing QR
/// code, its fingerprint (what the other device's prompt shows), its
/// addresses, and Copy / Share for the pairing info.
struct PairingCodePage: View {
    /// Not watched: only the stores below are (see MeState.swift).
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var pairing = AppModel.shared.pairing
    @ObservedObject private var me = AppModel.shared.me
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var payload: String { pairing.value.payload }
    private var deviceName: String {
        me.value.deviceName.isEmpty ? "This \(ThisDeviceNoun.current)" : me.value.deviceName
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(deviceName)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                // A link to the website's /pair page with the pairing info in it:
                // the system camera opens ClipLink, or the website when it is
                // not installed (see PairingLink). Copy still gives the bare info.
                PairingQRCodeView(payload: payload.isEmpty ? "" : PairingLink.wrap(payload))
                fingerprint
                ownAddresses
                actions
                    .disabled(payload.isEmpty)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .cardBackground(transparency: settings.cardTransparency)
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .pageBackground(glow: settings.bottomGlow, accent: settings.accentTheme.color)
    }

    @ViewBuilder
    private var fingerprint: some View {
        let ownId = me.value.ownDeviceId
        if !ownId.isEmpty {
            Label {
                Text(DeviceLabel.fingerprint(ownId))
                    .font(.system(.subheadline, design: .monospaced))
            } icon: {
                Image(systemName: "touchid")
            }
            .foregroundColor(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Fingerprint \(DeviceLabel.fingerprint(ownId))")
        }
    }

    /// This device's addresses in full: a device without a camera (Windows)
    /// pairs by typing one of them.
    @ViewBuilder
    private var ownAddresses: some View {
        let rows: [(title: String, value: String)] = [
            ("Wi-Fi", pairing.value.lanAddress ?? ""),
            (String(localized: "Remote"), pairing.value.tailscaleIP),
        ].filter { !$0.value.isEmpty }
        if !rows.isEmpty {
            VStack(spacing: 6) {
                ForEach(rows, id: \.title) { row in
                    HStack {
                        Text(row.title)
                            .foregroundColor(.secondary)
                        Spacer(minLength: 12)
                        Text(row.value)
                            .font(.subheadline.monospacedDigit())
                            .textSelection(.enabled)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        let copy = Button {
            Haptics.tap(settings.haptics)
            model.copyPairingInfo()
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        .accessibilityLabel("Copy pairing info")
        let share = Button {
            PairingShare.present([payload])
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .accessibilityLabel("Share pairing info")

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) {
                copy
                share
            }
            .buttonStyle(.bordered)
        } else {
            HStack(spacing: 10) {
                copy
                share
            }
            .buttonStyle(.bordered)
        }
    }
}
