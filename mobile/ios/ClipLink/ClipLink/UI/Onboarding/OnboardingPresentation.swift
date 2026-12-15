import SwiftUI

extension View {
    /// The first-launch sheet over the app until the privacy policy is
    /// agreed to and Start is tapped.
    func onboardingSheet(_ onboarding: OnboardingModel) -> some View {
        modifier(OnboardingPresenter(onboarding: onboarding))
    }
}

/// Raises the sheet a moment after the app appears (so it rises over the
/// tabs rather than appearing with them), as on HarmonyOS and Android.
private struct OnboardingPresenter: ViewModifier {
    @ObservedObject var onboarding: OnboardingModel
    @EnvironmentObject private var settings: AppSettings

    private static let openDelay: TimeInterval = 0.35

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard onboarding.needed, !onboarding.presented else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.openDelay) {
                    onboarding.presented = true
                }
            }
            .sheet(isPresented: $onboarding.presented) {
                OnboardingSheetContainer(onboarding: onboarding)
                    .environmentObject(settings)
                    .accentColor(settings.accentTheme.color)
            }
    }
}

/// The sheet's page: only Start closes it (no swipe down). On an iPhone it is
/// as tall as the step where the system can do that (iOS 16 and later); on
/// an iPad it is the centred form sheet, the step in its middle.
private struct OnboardingSheetContainer: View {
    @ObservedObject var onboarding: OnboardingModel
    @State private var contentHeight: CGFloat = 0

    /// About the width of the other platforms' centred sheet.
    private static let maxContentWidth: CGFloat = 460

    var body: some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                OnboardingSheet(onboarding: onboarding)
                    .background(GeometryReader { inner in
                        Color.clear.preference(key: OnboardingHeightKey.self, value: inner.size.height)
                    })
                    .frame(maxWidth: Self.maxContentWidth)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .background(Theme.page.ignoresSafeArea())
        .onPreferenceChange(OnboardingHeightKey.self) { contentHeight = $0 }
        .modifier(OnboardingSheetHeight(height: contentHeight))
        .interactiveDismissDisabled()
    }
}

/// The step's own height, measured before the sheet stretches it.
private struct OnboardingHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Fits the sheet to the step on iOS 16+ (iPhone; an iPad's form sheet
/// ignores detents). Full height until the first measurement, and on iOS 15.
private struct OnboardingSheetHeight: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 16.0, *) {
                content
                    .presentationDetents(detents)
                    .presentationDragIndicator(.hidden)
            } else {
                content
            }
        }
    }

    @available(iOS 16.0, *)
    private var detents: Set<PresentationDetent> {
        height > 0 ? [.height(height)] : [.large]
    }
}
