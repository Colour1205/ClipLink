import SwiftUI

/// Three tabs - Synced, Devices, Me - as on Android and HarmonyOS, in the
/// standard iOS tab bar, each tab with its own navigation stack.
struct RootView: View {
    /// Not watched (see RootStore): only the startup error and the pairing
    /// sheet's state are, so a snapshot no longer re-runs the tab view.
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var root = AppModel.shared.root
    @EnvironmentObject private var settings: AppSettings

    enum Tab: Hashable { case synced, devices, me }

    @State private var tab: Tab = RootView.initialTab
    /// Bumped for a tab when it is left, or tapped again while it shows: the
    /// tab goes back to its first screen, as on HarmonyOS (see TabReturn).
    @State private var returns: [Tab: TabReturn] = [:]
    /// The first-launch sheet; until its Agree nothing syncs (AppModel).
    @StateObject private var onboarding = OnboardingModel(app: AppModel.shared)

    private static var initialTab: Tab {
        #if DEBUG
        // Test hook (Debug builds only): `-ClipLinkDebugTab devices|me`.
        switch UserDefaults.standard.string(forKey: "ClipLinkDebugTab") {
        case "devices": return .devices
        case "me": return .me
        default: return .synced
        }
        #else
        return .synced
        #endif
    }

    var body: some View {
        Group {
            if let error = root.value.startupError {
                StartupErrorView(message: error) { model.retryStartup() }
            } else {
                TabView(selection: tabSelection) {
                    SyncedView()
                        .environment(\.tabReturn, returns[.synced] ?? TabReturn())
                        .tabItem { Label("Synced", systemImage: "doc.on.clipboard") }
                        .tag(Tab.synced)
                    DevicesView()
                        .environment(\.tabReturn, returns[.devices] ?? TabReturn())
                        .tabItem { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
                        .tag(Tab.devices)
                    MeView()
                        .environment(\.tabReturn, returns[.me] ?? TabReturn())
                        .tabItem { Label("Me", systemImage: "person.crop.circle") }
                        .tag(Tab.me)
                }
            }
        }
        .accentColor(settings.accentTheme.color)
        .onboardingSheet(onboarding)
        // Toasts get a window of their own, above this sheet and anything
        // else presented over the app.
        .background(ToastWindowHost(model: model))
        .sheet(isPresented: pairingPresented) {
            PairingView()
                .environmentObject(model)
                .environmentObject(settings)
                .accentColor(settings.accentTheme.color)
        }
    }

    /// The tab left goes back to its first screen, unseen; the tab tapped
    /// again while it shows goes back with the usual slide.
    private var tabSelection: Binding<Tab> {
        Binding(
            get: { tab },
            set: { next in
                returns[tab, default: TabReturn()].bump(animated: next == tab)
                tab = next
            }
        )
    }

    /// Read from the root store, written through the model (whose setter
    /// does what opening and closing the sheet means).
    private var pairingPresented: Binding<Bool> {
        Binding(get: { root.value.pairingPresented }, set: { model.pairingPresented = $0 })
    }
}

/// Shown when the identity couldn't be loaded - usually a Keychain that
/// isn't available yet (before the first unlock after a restart), which a
/// retry fixes without quitting the app.
private struct StartupErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            EmptyStateView(systemImage: "exclamationmark.lock", title: "ClipLink can't start", message: message)
            Button(action: retry) {
                Label("Try again", systemImage: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Tells a tab to go back to its first screen (pop whatever it pushed): its
/// count changes each time. Animated when the tab is on screen (tapped
/// again), not when it is being left.
struct TabReturn: Equatable {
    private(set) var count = 0
    private(set) var animated = false

    mutating func bump(animated: Bool) {
        count += 1
        self.animated = animated
    }

    /// Runs `pop` with the animation this return asks for.
    func perform(_ pop: () -> Void) {
        if animated {
            pop()
        } else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still, pop)
        }
    }
}

private struct TabReturnKey: EnvironmentKey {
    static let defaultValue = TabReturn()
}

extension EnvironmentValues {
    var tabReturn: TabReturn {
        get { self[TabReturnKey.self] }
        set { self[TabReturnKey.self] = newValue }
    }
}
