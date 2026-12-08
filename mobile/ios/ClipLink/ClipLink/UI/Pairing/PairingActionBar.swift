import SwiftUI
import UIKit

/// The pairing sheet's floating bar, bottom centre: scan the other device's
/// code, pair by address, and Auto connect. A material capsule like the
/// Synced tab's dock; each button a symbol with a short name under it.
struct PairingActionBar: View {
    /// A pairing is under way: nothing new starts until it ends.
    let busy: Bool
    let onScan: () -> Void
    let onAddress: () -> Void
    let onAutoConnect: () -> Void

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 4) {
            item("Scan", systemImage: "qrcode.viewfinder", accessibility: "Scan QR code", enabled: !busy, action: onScan)
            item("Address", systemImage: "keyboard", accessibility: "Enter address", enabled: !busy, action: onAddress)
            item("Auto connect", systemImage: "bolt.horizontal.circle", accessibility: "Auto connect", action: onAutoConnect)
        }
        .padding(6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
        .frame(maxWidth: .infinity)
    }

    private func item(_ title: String, systemImage: String, accessibility: String, enabled: Bool = true,
                      action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap(settings.haptics)
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                Text(title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundColor(settings.accentTheme.color)
            .frame(minWidth: 84, minHeight: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
        .accessibilityAddTraits(.isButton)
    }
}

/// How the pairing that was started is going, just above the bar.
struct PairingStatusBanner: View {
    let status: String
    let inProgress: Bool

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if inProgress {
                DelayedReveal()
            } else {
                Image(systemName: "info.circle.fill")
                    .foregroundColor(settings.accentTheme.color)
                    .accessibilityHidden(true)
            }
            Text(status)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
