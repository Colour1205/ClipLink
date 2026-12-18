import SwiftUI
import UIKit

// What the first-launch sheet's steps share: the card rows, the two button
// styles and the staggered fade-up each step plays as it comes in - the
// same sizes and timings as the HarmonyOS and Android sheets.

enum OnboardingStyle {
    static let cardRadius: CGFloat = 22
    static let buttonHeight: CGFloat = 50
    static let rowIcon: CGFloat = 22
    /// cubic-bezier(0.3, 0.7, 0.2, 1), the curve the other platforms use.
    static func ease(duration: Double) -> Animation {
        .timingCurve(0.3, 0.7, 0.2, 1, duration: duration)
    }
    static let pop = Animation.spring(response: 0.42, dampingFraction: 0.72)
    static let card = Color(Theme.card)
}

/// The fade-up of a step's children: child `index` starts a little after the
/// one above it. With Reduce Motion everything is simply there.
private struct EnterEffect: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .animation(reduceMotion ? nil : OnboardingStyle.ease(duration: 0.42).delay(0.09 + Double(index) * 0.045), value: shown)
    }
}

extension View {
    func onboardingEnter(_ index: Int, shown: Bool) -> some View {
        modifier(EnterEffect(index: index, shown: shown))
    }

    /// A step's grouped rows: one rounded card, as in the app's lists.
    func onboardingCard() -> some View {
        background(OnboardingStyle.card)
            .clipShape(RoundedRectangle(cornerRadius: OnboardingStyle.cardRadius, style: .continuous))
    }
}

struct OnboardingTitle: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.title.weight(.bold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The icon and text of a card row, filling the width; the caller puts it
/// in an HStack with whatever goes on the right.
struct OnboardingRowLead: View {
    @EnvironmentObject private var settings: AppSettings
    let systemImage: String
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(settings.accentTheme.color)
                .frame(width: OnboardingStyle.rowIcon, height: OnboardingStyle.rowIcon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct OnboardingDivider: View {
    var body: some View {
        Divider().padding(.leading, 52)
    }
}

/// The filled accent button. The symbol sits before the label, or after it
/// when `trailing` (Next's arrow points on to the next step).
struct OnboardingFillButton: View {
    @EnvironmentObject private var settings: AppSettings
    let title: LocalizedStringKey
    let systemImage: String
    var trailing = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap(settings.haptics)
            action()
        } label: {
            HStack(spacing: 7) {
                if !trailing { symbol }
                Text(title)
                if trailing { symbol }
            }
            .font(.callout.weight(.semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
            .background(Capsule().fill(settings.accentTheme.fill))
            .shadow(color: .black.opacity(0.16), radius: 9, y: 6)
            .contentShape(Capsule())
        }
        .buttonStyle(OnboardingPressStyle())
    }

    private var symbol: some View {
        Image(systemName: systemImage)
            .font(.callout.weight(.semibold))
            .accessibilityHidden(true)
    }
}

/// The quiet grey button (Disagree).
struct OnboardingTintButton: View {
    @EnvironmentObject private var settings: AppSettings
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap(settings.haptics)
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.callout.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
            }
            .font(.callout.weight(.semibold))
            .foregroundColor(.primary)
            .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
            .background(Capsule().fill(Color(UIColor.tertiarySystemFill)))
            .contentShape(Capsule())
        }
        .buttonStyle(OnboardingPressStyle())
    }
}

/// A light press: the button dims a little while held, without moving
/// (so nothing animates under Reduce Motion).
struct OnboardingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
