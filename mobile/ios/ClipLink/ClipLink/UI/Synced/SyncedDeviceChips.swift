import SwiftUI
import UIKit

/// The device chips under the Synced title: All, this device, then each other
/// device (see DeviceSources), capsules in a sideways scrolling row. The one
/// picked is filled with the accent colour. The tab owns the choice; the row
/// is the list's pinned header (see SyncedView).
struct SyncedDeviceChips: View {
    let choices: [DeviceChoice]
    @Binding var selection: String
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if #available(iOS 26, *) {
                // One container, so the glass chips blend as the choice moves.
                GlassEffectContainer(spacing: 6) { row }
            } else {
                row
            }
        }
        .modifier(SyncedChipsRowBacking())
        .padding(.bottom, 2)
    }

    private var row: some View {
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
}

/// A chip's capsule. On iOS 26 Liquid Glass, tinted with the accent when
/// picked; before that a plain fill, the accent when picked.
private struct SyncedChipFill: ViewModifier {
    let selected: Bool
    let accent: Color

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(selected ? .regular.tint(accent).interactive() : .regular.interactive(), in: Capsule())
        } else {
            content.background(Capsule().fill(selected ? accent : Color(UIColor.tertiarySystemFill)))
        }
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
            .modifier(SyncedChipFill(selected: selected, accent: settings.accentTheme.color))
            // A 44 pt tall touch area around the 32 pt chip.
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A second finger can pick a chip while the first scrolls the list.
        .overlay(SimultaneousTap(action: action))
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

/// What is behind the row. On iOS 26 nothing: the glass chips float over the
/// list as it scrolls under them, and their shadows are not cut off at the
/// row's edge. Before that the page's own colour, so the cards scrolling
/// under the pinned row don't show between the chips.
private struct SyncedChipsRowBacking: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollClipDisabled()
        } else {
            content.background(Theme.page)
        }
    }
}
