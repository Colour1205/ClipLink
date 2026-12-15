import SwiftUI

/// Step 1: the icon, the name, what it does, the kinds of device it links,
/// and the website, where the other devices get ClipLink.
struct WelcomeStep: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onNext: () -> Void
    @State private var shown = false

    /// Phone, tablet, laptop, desktop - every kind ClipLink runs on.
    private static let deviceSymbols = ["iphone", "ipad", "laptopcomputer", "desktopcomputer"]

    var body: some View {
        VStack(spacing: 0) {
            Image("OnboardingIcon")
                .resizable()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 14, y: 10)
                .scaleEffect(shown || reduceMotion ? 1 : 0.7)
                .onboardingEnter(0, shown: shown)
                .accessibilityHidden(true)
            Text("ClipLink")
                .font(.largeTitle.weight(.bold))
                .padding(.top, 18)
                .onboardingEnter(1, shown: shown)
                .accessibilityAddTraits(.isHeader)
            Text("Copy on one device, paste on another")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
                .onboardingEnter(2, shown: shown)
            deviceRow
                .padding(.top, 22)
            websiteLink
                .padding(.top, 14)
                .onboardingEnter(4, shown: shown)
            OnboardingFillButton(title: "Next", systemImage: "arrow.right", trailing: true, action: onNext)
                .padding(.top, 14)
                .onboardingEnter(5, shown: shown)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .onAppear { shown = true }
    }

    private var deviceRow: some View {
        HStack(spacing: 20) {
            ForEach(Array(Self.deviceSymbols.enumerated()), id: \.offset) { index, symbol in
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundColor(settings.accentTheme.color)
                    .frame(width: 34, height: 34)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                    .offset(y: shown || reduceMotion ? 0 : 10)
                    .opacity(shown || reduceMotion ? 1 : 0)
                    .animation(reduceMotion ? nil : OnboardingStyle.pop.delay(0.24 + Double(index) * 0.08), value: shown)
            }
        }
        .accessibilityHidden(true)
    }

    /// Quiet, between the device icons and Next: where to get ClipLink for
    /// the other devices, just before moving on.
    private var websiteLink: some View {
        Link(destination: ClipLinkWebsite.url) {
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Text(ClipLinkWebsite.host)
                    .font(.subheadline.weight(.medium))
            }
            .foregroundColor(settings.accentTheme.color)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
    }
}
