import SwiftUI
import UIKit

/// Step 2: what ClipLink does with your data, the policy, and Agree or
/// Disagree. Nothing is read, asked for or sent before Agree.
struct ConsentStep: View {
    let onAgree: () -> Void
    let onDisagree: () -> Void
    @State private var shown = false

    static let policyURL = URL(string: "https://cliplink.uaena.io/privacy.html")!

    private struct Point: Identifiable {
        let systemImage: String
        let text: LocalizedStringKey
        var id: String { systemImage }
    }

    private static let points = [
        Point(systemImage: "lock.fill", text: "Items go straight between your devices, encrypted, never through a server"),
        Point(systemImage: "person.crop.circle.badge.xmark", text: "No account, no ads, no data collection"),
        Point(systemImage: "doc.on.clipboard", text: "Your clipboard is read only after you allow it"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            OnboardingTitle(text: "Privacy")
                .onboardingEnter(0, shown: shown)
            card
                .padding(.top, 18)
                .onboardingEnter(1, shown: shown)
            Text("By tapping Agree you accept the Privacy policy")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .onboardingEnter(2, shown: shown)
            HStack(spacing: 12) {
                OnboardingTintButton(title: "Disagree", systemImage: "xmark", action: onDisagree)
                OnboardingFillButton(title: "Agree", systemImage: "checkmark", action: onAgree)
            }
            .padding(.top, 18)
            .onboardingEnter(3, shown: shown)
        }
        .frame(maxWidth: .infinity)
        .onAppear { shown = true }
    }

    private var card: some View {
        VStack(spacing: 0) {
            ForEach(Self.points) { point in
                OnboardingRowLead(systemImage: point.systemImage, title: point.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                OnboardingDivider()
            }
            policyRow
        }
        .onboardingCard()
    }

    /// The policy in the browser.
    private var policyRow: some View {
        Link(destination: Self.policyURL) {
            HStack(spacing: 14) {
                OnboardingRowLead(systemImage: "doc.text", title: "Privacy policy")
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Color(UIColor.tertiaryLabel))
                    .accessibilityHidden(true)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.vertical, 13)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
    }
}
