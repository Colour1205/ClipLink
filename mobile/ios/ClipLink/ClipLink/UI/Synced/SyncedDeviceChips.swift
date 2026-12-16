import SwiftUI
import UIKit

/// The device chips under the Synced title: All, this device, then each other
/// device (see DeviceSources), capsules in a sideways scrolling row. The one
/// picked is filled with the accent colour. The tab owns the choice.
struct SyncedDeviceChips: View {
    let choices: [DeviceChoice]
    @Binding var selection: String
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(choices) { choice in
                    SyncedDeviceChip(choice: choice, selected: choice.id == selection) {
                        guard choice.id != selection else { return }
                        Haptics.tap(settings.haptics)
                        withAnimation(.easeInOut(duration: 0.2)) { selection = choice.id }
                    }
                }
            }
            .padding(.horizontal, Theme.pagePadding)
        }
        // The row scrolls from screen edge to screen edge.
        .padding(.horizontal, -Theme.pagePadding)
        .padding(.top, 6)
    }
}

/// One chip: a small symbol, the name and, for another device, a dot that says
/// whether it is online. One font weight either way, so a chip never changes width.
private struct SyncedDeviceChip: View {
    let choice: DeviceChoice
    let selected: Bool
    let action: () -> Void
    @EnvironmentObject private var settings: AppSettings

    static let height: CGFloat = 32

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if choice.kind == .peer {
                    Circle()
                        .fill(choice.online ? Theme.connected : Color(UIColor.systemGray3))
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundColor(selected ? .white : .primary)
            .padding(.horizontal, 13)
            .frame(height: Self.height)
            .background(Capsule().fill(selected ? settings.accentTheme.color : Color(UIColor.tertiarySystemFill)))
            // A 44 pt tall touch area around the 32 pt chip.
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var title: String {
        switch choice.kind {
        case .all: return String(localized: "All")
        case .own: return String(localized: "This \(ThisDeviceNoun.current)")
        case .peer: return choice.label
        }
    }

    private var accessibilityTitle: String {
        guard choice.kind == .peer else { return title }
        return choice.online ? "\(title), online" : title
    }

    private var symbol: String {
        switch choice.kind {
        case .all: return "square.grid.2x2"
        case .own: return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        case .peer: return "desktopcomputer"
        }
    }
}
