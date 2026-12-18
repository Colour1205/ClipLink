import SwiftUI
import UIKit

/// The pairing sheet (shown while `AppModel.pairingPresented`): a switch on
/// top between the devices nearby and this device's code, and a bar at the
/// bottom to scan the other device's code, pair by address, or open Auto
/// connect.
struct PairingView: View {
    /// Not watched: only this device's code and addresses (PairingStore) and
    /// the dial's progress (ProgressStore) are.
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var pairing = AppModel.shared.pairing
    @ObservedObject private var progress = AppModel.shared.progress
    @EnvironmentObject private var settings: AppSettings

    @State private var page: PairingPage = .nearby
    @State private var scanning = false
    @State private var enteringAddress = false
    @State private var autoConnectOpen = false

    var body: some View {
        NavigationView {
            pageContent
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .navigationTitle("Pair a device")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) { pagePicker }
                    ToolbarItem(placement: .confirmationAction) {
                        Button { model.pairingPresented = false } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Close")
                    }
                }
                .background(
                    NavigationLink(destination: MeAutoConnectView(), isActive: $autoConnectOpen) { EmptyView() }
                )
                .onChange(of: progress.value.pairStatus) { status in
                    guard let status, !progress.value.pairInProgress else { return }
                    UIAccessibility.post(notification: .announcement, argument: status)
                }
        }
        .navigationViewStyle(.stack)
        .fullScreenCover(isPresented: $scanning) {
            PairingScannerView(onCode: scanned, onCancel: { scanning = false })
        }
        .sheet(isPresented: $enteringAddress) {
            PairingAddressSheet()
                .environmentObject(model)
                .environmentObject(settings)
                .accentColor(settings.accentTheme.color)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .nearby: PairingNearbyPage()
        case .thisDevice: PairingCodePage()
        }
    }

    private var pagePicker: some View {
        Picker("Pairing page", selection: $page) {
            Text("Nearby").tag(PairingPage.nearby)
            Text("This device").tag(PairingPage.thisDevice)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 280)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            // Not while the address sheet is up: it shows the same line.
            if let status = progress.value.pairStatus, !enteringAddress {
                PairingStatusBanner(status: status, inProgress: progress.value.pairInProgress)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            PairingActionBar(
                busy: progress.value.pairInProgress,
                onScan: scan,
                onAddress: { enteringAddress = true },
                onAutoConnect: { autoConnectOpen = true }
            )
        }
        .animation(.easeInOut(duration: 0.2), value: progress.value.pairStatus)
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: - Actions

    private func scan() {
        scanning = true
    }

    private func scanned(_ code: String) {
        Haptics.success(settings.haptics)
        scanning = false
        model.pair(with: code)
    }
}

/// The two pages the switch on top picks between.
enum PairingPage: Hashable {
    case nearby
    case thisDevice
}

/// This device in user-facing copy: "iPad" or "iPhone", by idiom (the app
/// runs on both, and UIDevice.model can read "iPod touch").
enum ThisDeviceNoun {
    static var current: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
}

/// Presents the system share sheet from the top-most view controller - a
/// SwiftUI sheet can't size UIActivityViewController properly on iOS 15.
@MainActor
enum PairingShare {
    static func present(_ items: [Any]) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}
