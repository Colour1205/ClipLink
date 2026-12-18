import SwiftUI
import UIKit

/// The pairing sheet's Nearby page: the whole page is the devices heard
/// nearby that are neither paired nor blocked, each with Pair. Pull to look
/// again. With none, a quiet symbol and nothing else.
struct PairingNearbyPage: View {
    /// What the list shows; it redraws only when that changes (see DevicesStore).
    @ObservedObject private var store = AppModel.shared.devices
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// For the actions only, not watched.
    private var model: AppModel { AppModel.shared }
    private var actions: DeviceActions { DeviceActions(model: model, haptics: settings.haptics) }
    private var nearby: [DeviceRow] { store.value.devices.filter { !$0.trusted && !$0.blocked } }

    var body: some View {
        List {
            if store.value.network.localNetwork == .denied {
                Section {
                    LocalNetworkOffNotice()
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .cardBackground(transparency: settings.cardTransparency)
                        .devicesCardRow()
                }
            }
            if nearby.isEmpty {
                Section {
                    PairingNearbyEmpty()
                        .listRowBackground(Color.clear)
                        .meTableClear()
                }
            } else {
                Section {
                    ForEach(nearby) { row in
                        PairingNearbyRow(row: row, name: actions.name(row)) { actions.trust(row) }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .cardBackground(transparency: settings.cardTransparency)
                            .devicesCardRow()
                    }
                }
            }
        }
        .mePage(glow: settings.bottomGlow, accent: settings.accentTheme.color)
        .refreshable {
            await DevicesRefresh.run(model)
        }
        // A device trusted here leaves with a spring (it moves to Paired on
        // the Devices tab); one heard for the first time comes in the same way.
        .animation(
            reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.86),
            value: nearby.map(\.deviceId)
        )
    }
}

/// One device nearby: a dot that pings while it is being heard, its name and
/// address, and Pair.
private struct PairingNearbyRow: View {
    let row: DeviceRow
    let name: String
    let onPair: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            PairingPingDot(active: row.nearby)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                if let address = row.addresses.first {
                    Text(address)
                        .font(.footnote.monospacedDigit())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(action: onPair) {
                // Not a Label: in a List row its icon takes the accent tint,
                // the button's own colour, and vanishes.
                HStack(spacing: 6) {
                    Image(systemName: "link")
                    Text("Pair")
                }
                .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityLabel("Pair with \(name)")
        }
    }
}

/// A small green dot with a ring going out from it, over and over, while the
/// device is being heard; grey and still once it has gone quiet.
private struct PairingPingDot: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if active && !reduceMotion { PairingPingRing() }
            Circle()
                .fill(active ? Theme.connected : Color(UIColor.systemGray3))
                .frame(width: 9, height: 9)
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// The ring, a view of its own so it starts again each time it comes back.
private struct PairingPingRing: View {
    @State private var out = false

    var body: some View {
        Circle()
            .stroke(Theme.connected, lineWidth: 1.5)
            .frame(width: 9, height: 9)
            .scaleEffect(out ? 2.6 : 1)
            .opacity(out ? 0 : 0.7)
            .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: out)
            // After the row is in place: started in the same update, the
            // repeating animation would carry the row's own appearance with it.
            .onAppear { DispatchQueue.main.async { out = true } }
    }
}

/// Nobody nearby: a quiet symbol and nothing else.
private struct PairingNearbyEmpty: View {
    var body: some View {
        Image(systemName: "dot.radiowaves.left.and.right")
            .font(.system(size: 34, weight: .regular))
            .foregroundStyle(.secondary)
            .frame(width: 72, height: 72)
            .background(Circle().fill(Color(UIColor.tertiarySystemFill)))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 72)
            .accessibilityElement()
            .accessibilityLabel("No devices nearby")
    }
}
