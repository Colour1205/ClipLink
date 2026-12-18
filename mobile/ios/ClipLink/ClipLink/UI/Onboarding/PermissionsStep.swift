import SwiftUI

/// Step 3: what ClipLink can ask for, each with its own Allow, and Start into
/// the app. Both can be left off; Me has the same switches. (Local Network
/// has no row: iOS asks for it on its own as sync starts at Agree, and
/// offers no way to ask again or to read the answer.)
struct PermissionsStep: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var onboarding: OnboardingModel
    @State private var shown = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                OnboardingTitle(text: "Permissions")
                Text("You can change these in Me at any time")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onboardingEnter(0, shown: shown)
            VStack(spacing: 0) {
                row(
                    systemImage: "arrow.up.doc.fill", title: "Send clipboard on open", subtitle: "Clipboard",
                    allowed: settings.autoCapture, allow: { onboarding.allowClipboard() }
                )
                OnboardingDivider()
                row(
                    systemImage: "bell.badge.fill", title: "New item notifications", subtitle: "Notifications",
                    allowed: settings.notifyBackgroundItems && onboarding.notificationsAuthorized,
                    allow: { onboarding.allowNotifications() }
                )
            }
            .onboardingCard()
            .padding(.top, 18)
            .onboardingEnter(1, shown: shown)
            OnboardingFillButton(title: "Start", systemImage: "checkmark", action: { onboarding.finish() })
                .padding(.top, 18)
                .onboardingEnter(2, shown: shown)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            shown = true
            onboarding.refreshNotifications()
        }
    }

    private func row(systemImage: String, title: LocalizedStringKey, subtitle: LocalizedStringKey, allowed: Bool, allow: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            OnboardingRowLead(systemImage: systemImage, title: title, subtitle: subtitle)
            AllowPill(allowed: allowed, allow: allow)
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }
}

/// Allow, turning into a plain "Allowed" that pops in once it is.
private struct AllowPill: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let allowed: Bool
    let allow: () -> Void

    var body: some View {
        ZStack {
            if allowed {
                Label("Allowed", systemImage: "checkmark")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.secondary)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.85).combined(with: .opacity))
            } else {
                Button {
                    Haptics.tap(settings.haptics)
                    allow()
                } label: {
                    Text("Allow")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(settings.accentTheme.color)
                        .padding(.horizontal, 14)
                        .frame(minWidth: 64, minHeight: 32)
                        .background(Capsule().fill(settings.accentTheme.color.opacity(0.14)))
                        .contentShape(Capsule())
                }
                .buttonStyle(OnboardingPressStyle())
                .transition(.opacity)
            }
        }
        .frame(minWidth: 64)
        // Never squeezed by a long row title: the title wraps instead.
        .fixedSize()
        .animation(reduceMotion ? nil : OnboardingStyle.pop, value: allowed)
    }
}
