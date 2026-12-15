import SwiftUI
import UIKit

/// Welcome, then the privacy consent, then the permissions: one sheet whose
/// steps slide across, with the dots at the top following along. What the
/// buttons do is OnboardingModel's.
struct OnboardingSheet: View {
    @ObservedObject var onboarding: OnboardingModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            OnboardingDots(current: onboarding.step.rawValue, count: OnboardingModel.Step.allCases.count)
            ZStack(alignment: .top) {
                // A new identity per step, so each one comes and goes as a
                // whole, with the transition.
                step
                    .id(onboarding.step)
                    .transition(stepTransition)
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 22)
        // Reduce Motion: the steps cross-fade instead of sliding.
        .animation(reduceMotion ? Animation.easeInOut(duration: 0.2) : OnboardingStyle.ease(duration: 0.45), value: onboarding.step)
        .clipped()
    }

    @ViewBuilder
    private var step: some View {
        switch onboarding.step {
        case .welcome:
            WelcomeStep(onNext: { onboarding.next() })
        case .consent:
            ConsentStep(onAgree: { onboarding.agree() }, onDisagree: { onboarding.disagree() })
        case .permissions:
            PermissionsStep(onboarding: onboarding)
        }
    }

    /// A new step comes in from the right while the old one leaves to the
    /// left - mirrored when going back.
    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let shift: CGFloat = onboarding.forward ? 140 : -140
        return .asymmetric(
            insertion: .offset(x: shift).combined(with: .opacity),
            removal: .offset(x: -shift).combined(with: .opacity)
        )
    }
}

/// Where the sheet is: the current step's dot stretches into a bar.
private struct OnboardingDots: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let current: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? settings.accentTheme.color : Color(UIColor.systemFill))
                    .frame(width: index == current ? 18 : 6, height: 6)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.75), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(current + 1)/\(count)")
    }
}
