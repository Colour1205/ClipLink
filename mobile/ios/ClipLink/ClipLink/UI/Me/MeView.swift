import Combine
import SwiftUI
import UIKit
import UserNotifications

/// The Me tab: this iPhone's identity, every setting, pairing extras,
/// network status, support screens and data - Settings-app style.
struct MeView: View {
    /// Not observed: the Me list redraws for the few fields in `me` (and for
    /// settings), not for every engine update - see MeState.swift.
    private var model: AppModel { AppModel.shared }
    @ObservedObject private var me = AppModel.shared.me
    @EnvironmentObject private var settings: AppSettings

    @State private var refreshStatus: UIBackgroundRefreshStatus = .available
    @State private var lowPowerMode = false
    @State private var notificationsDenied = false
    /// "New item notifications" was switched on here, so a denial (which
    /// snaps the switch back off) can still point the way to Settings.
    @State private var notifyRequested = false
    @State private var confirmingClear = false

    var body: some View {
        NavigationView {
            List {
                thisIPhoneSection
                syncSection
                backgroundSection
                appearanceSection
                pairingSection
                networkSection
                supportSection
                dataSection
                aboutSection
            }
            .mePage(glow: settings.bottomGlow, accent: settings.accentTheme.color)
            .tint(settings.accentTheme.color)
            .navigationTitle("Me")
            .navigationBarTitleDisplayMode(.large)
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: refreshSystemStatus)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshSystemStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.backgroundRefreshStatusDidChangeNotification)) { _ in
            refreshSystemStatus()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: DispatchQueue.main)
        ) { _ in
            refreshSystemStatus()
        }
    }

    private var ownId: String { me.value.ownDeviceId }
    private var network: NetworkStatus { me.value.network }
    /// Icon tiles carry white glyphs, so they use the accent's fill shade.
    private var accentFill: Color { settings.accentTheme.fill }
    private var transparency: Double { settings.cardTransparency }

    // MARK: - This iPhone

    private var thisIPhoneSection: some View {
        Section {
            Group {
                HStack(spacing: 14) {
                    MeIconTile(systemImage: "iphone", color: accentFill, baseSize: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This iPhone")
                            .font(.title3.weight(.semibold))
                        Text(ownId.isEmpty ? "Generating identity…" : DeviceLabel.short(ownId))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)

                NavigationLink(destination: MeDeviceNameView()) {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Device name", systemImage: "textformat", tint: .orange)
                        Spacer(minLength: 8)
                        Text(me.value.deviceName.isEmpty ? "Not set" : me.value.deviceName)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }

                // The id's first characters are the same for every device;
                // this hash of it is what other devices' pairing prompts show.
                HStack(spacing: 12) {
                    MeRowLabel(title: "Fingerprint", systemImage: "touchid", tint: .green)
                    Spacer(minLength: 8)
                    Text(ownId.isEmpty ? "…" : DeviceLabel.fingerprint(ownId))
                        .font(.system(.body, design: .monospaced))
                        .foregroundColor(.secondary)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Device ID")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text(ownId.isEmpty ? "Generating identity…" : ownId)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityLabel("Device ID")
                        .accessibilityValue(ownId.isEmpty ? "Generating identity" : ownId)
                    if !me.value.localAddresses.isEmpty {
                        Text(me.value.localAddresses.joined(separator: "  •  "))
                            .font(.footnote.monospacedDigit())
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                            .padding(.top, 2)
                            .accessibilityLabel("Local addresses: \(me.value.localAddresses.joined(separator: ", "))")
                    }
                }
                .padding(.vertical, 4)

                Button {
                    model.copyDeviceID()
                    Haptics.tap(settings.haptics)
                } label: {
                    Label("Copy device ID", systemImage: "doc.on.doc")
                }
                .disabled(ownId.isEmpty)
            }
            .meRow(transparency: transparency)
        }
    }

    // MARK: - Sync

    private var syncSection: some View {
        Section {
            Group {
                Toggle(isOn: $settings.autoApply) {
                    MeRowLabel(title: "Copy received items", systemImage: "arrow.down.doc.fill", tint: .blue)
                }
                Toggle(isOn: $settings.autoCapture) {
                    MeRowLabel(title: "Send clipboard on open", systemImage: "arrow.up.doc.fill", tint: .green)
                }
                if settings.autoCapture, Self.pasteAsksPermission {
                    MeSettingsNoticeRow(
                        message: "Allow Paste from Other Apps in Settings.",
                        systemImage: "info.circle.fill",
                        tint: .blue
                    )
                }
                Toggle(isOn: noticeNewCopiesBinding) {
                    MeRowLabel(title: "Highlight new copies", systemImage: "app.badge.fill", tint: .orange)
                }
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Sync")
        }
    }

    /// The iOS 16+ paste-permission prompt (iOS 15 only shows a banner).
    private static var pasteAsksPermission: Bool {
        if #available(iOS 16, *) { return true }
        return false
    }

    private var noticeNewCopiesBinding: Binding<Bool> {
        Binding(
            get: { settings.noticeNewCopies },
            set: { newValue in
                settings.noticeNewCopies = newValue
                model.refreshClipboardHint()
            }
        )
    }

    // MARK: - Background (iOS only)

    private var backgroundSection: some View {
        Section {
            Group {
                Toggle(isOn: backgroundRefreshBinding) {
                    MeRowLabel(title: "Sync in background", systemImage: "arrow.triangle.2.circlepath", tint: .teal)
                }
                if let notice = backgroundRefreshNotice {
                    MeSettingsNoticeRow(message: notice.message, showsButton: notice.canFixInSettings)
                }
                Toggle(isOn: notifyBinding) {
                    MeRowLabel(title: "New item notifications", systemImage: "bell.badge.fill", tint: .red)
                }
                .disabled(!settings.backgroundRefresh)
                if settings.backgroundRefresh, notificationsDenied, settings.notifyBackgroundItems || notifyRequested {
                    MeSettingsNoticeRow(message: "Allow notifications in Settings.")
                }
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Background")
        }
    }

    private var backgroundRefreshBinding: Binding<Bool> {
        Binding(
            get: { settings.backgroundRefresh },
            set: { model.setBackgroundRefresh($0) }
        )
    }

    private var notifyBinding: Binding<Bool> {
        Binding(
            get: { settings.notifyBackgroundItems },
            // Turning it on asks for notification permission first; the
            // switch follows once the answer is in.
            set: { enabled in
                notifyRequested = enabled
                model.setNotifyBackgroundItems(enabled)
            }
        )
    }

    private var backgroundRefreshNotice: (message: String, canFixInSettings: Bool)? {
        guard settings.backgroundRefresh else { return nil }
        if lowPowerMode {
            return ("Turn off Low Power Mode to sync.", false)
        }
        switch refreshStatus {
        case .available:
            return nil
        case .restricted:
            return ("Background App Refresh is restricted.", false)
        default:
            return ("Turn on Background App Refresh in Settings.", true)
        }
    }

    private func refreshSystemStatus() {
        refreshStatus = UIApplication.shared.backgroundRefreshStatus
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        Task { @MainActor in
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notificationsDenied = status == .denied
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        Section {
            Group {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Theme", systemImage: "paintpalette.fill", tint: accentFill)
                        Spacer(minLength: 8)
                        Text(settings.accentTheme.name)
                            .foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    HStack(spacing: 0) {
                        ForEach(AccentTheme.allCases) { theme in
                            MeThemeSwatch(theme: theme, isSelected: theme == settings.accentTheme) {
                                select(theme)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.vertical, 6)

                Toggle(isOn: $settings.bottomGlow) {
                    MeRowLabel(title: "Bottom glow", systemImage: "rectangle.bottomthird.inset.filled", tint: .purple)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Card transparency", systemImage: "square.on.square.dashed", tint: .cyan)
                        Spacer(minLength: 8)
                        Text("\(Int(settings.cardTransparency.rounded()))%")
                            .font(.body.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    .accessibilityHidden(true)
                    Slider(value: $settings.cardTransparency, in: 0...100, step: 5) {
                        Text("Card transparency")
                    }
                    .accessibilityValue("\(Int(settings.cardTransparency.rounded())) percent")
                }
                .padding(.vertical, 4)

                Toggle(isOn: hapticsBinding) {
                    MeRowLabel(title: "Haptics", systemImage: "hand.tap.fill", tint: .pink)
                }
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Appearance")
        }
    }

    private func select(_ theme: AccentTheme) {
        guard theme != settings.accentTheme else { return }
        Haptics.tap(settings.haptics)
        withAnimation(.easeInOut(duration: 0.25)) {
            settings.accentTheme = theme
        }
    }

    private var hapticsBinding: Binding<Bool> {
        Binding(
            get: { settings.haptics },
            set: { newValue in
                settings.haptics = newValue
                Haptics.tap(newValue)
            }
        )
    }

    // MARK: - Pairing

    private var pairingSection: some View {
        Section {
            Group {
                Button {
                    model.pairingPresented = true
                } label: {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Pair a device", systemImage: "qrcode.viewfinder", tint: .blue, titleColor: .primary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Color(UIColor.tertiaryLabel))
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityHint("Opens the pairing screen.")

                NavigationLink(destination: MePasscodeView()) {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Passcode", systemImage: "ellipsis.rectangle.fill", tint: .green)
                        Spacer(minLength: 8)
                        Text(me.value.hasPassphrase ? "On" : "Off")
                            .foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Pairing")
        }
    }

    // MARK: - Network

    private var networkSection: some View {
        Section {
            Group {
                MeValueRow(
                    title: "Local network",
                    systemImage: "network",
                    tint: .blue,
                    value: localNetworkValue,
                    valueColor: network.localNetwork == .denied ? .orange : .secondary
                )
                if network.localNetwork == .denied {
                    MeSettingsNoticeRow(message: "Allow Local Network in Settings.")
                }
                MeValueRow(title: "Discovery", systemImage: "dot.radiowaves.left.and.right", tint: .green, value: discoveryValue)
                MeValueRow(
                    title: "Listening",
                    systemImage: "antenna.radiowaves.left.and.right",
                    tint: .orange,
                    value: network.listening ? "Port \(Wire.port)" : "Not listening"
                )
                MeValueRow(title: "Wi-Fi address", systemImage: "wifi", tint: .blue, value: network.lanAddress ?? "Not on Wi-Fi")
                NavigationLink(destination: MeTailscaleView()) {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Tailscale IP", systemImage: "globe", tint: .indigo)
                        Spacer(minLength: 8)
                        Text(me.value.tailscaleIP.isEmpty ? "Not set" : me.value.tailscaleIP)
                            .font(.body.monospacedDigit())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                // Progress shows in the row itself - no toast - and only once
                // the sweep has run for a moment.
                Button {
                    model.refreshNetwork()
                    Haptics.tap(settings.haptics)
                } label: {
                    HStack {
                        MeRowLabel(
                            title: "Find devices",
                            systemImage: "magnifyingglass",
                            tint: accentFill,
                            titleColor: .accentColor
                        )
                        Spacer(minLength: 8)
                        if me.value.sweeping { DelayedReveal() }
                    }
                }
                .disabled(me.value.sweeping)
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Network")
        } footer: {
            networkFooter
        }
    }

    @ViewBuilder
    private var networkFooter: some View {
        if let error = network.lastError {
            Text(error)
                .foregroundColor(.orange)
        }
    }

    private var localNetworkValue: String {
        switch network.localNetwork {
        case .allowed: return "Allowed"
        case .denied: return "Off"
        case .unknown: return "Checking…"
        }
    }

    private var discoveryValue: String {
        switch network.broadcast {
        case .available: return "Broadcast"
        case .unavailable: return "Direct"
        case .unknown: return "Starting…"
        }
    }

    // MARK: - Support

    private var supportSection: some View {
        Section {
            Group {
                NavigationLink(destination: MeDiagnosticsView()) {
                    MeRowLabel(title: "Diagnostics", systemImage: "waveform.path.ecg", tint: Color(UIColor.systemGray))
                }
                NavigationLink(destination: MeActivityLogView()) {
                    HStack(spacing: 12) {
                        MeRowLabel(title: "Activity log", systemImage: "list.bullet.rectangle.fill", tint: Color(UIColor.systemGray))
                        Spacer(minLength: 8)
                        MeLogCountBadge()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Support")
        }
    }

    // MARK: - Data

    private var dataSection: some View {
        Section {
            Button(role: .destructive) {
                confirmingClear = true
            } label: {
                MeRowLabel(title: "Clear synced history", systemImage: "trash.fill", tint: .red, titleColor: .red)
            }
            .disabled(!me.value.hasItems)
            .alert("Clear synced history?", isPresented: $confirmingClear) {
                Button("Cancel", role: .cancel) {}
                Button("Clear all", role: .destructive) {
                    model.clearHistory()
                    Haptics.success(settings.haptics)
                }
            } message: {
                Text("Removes it here and on your paired devices. This can't be undone.")
            }
            .meRow(transparency: transparency)
        } header: {
            Text("Data")
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            MeValueRow(
                title: "Version",
                systemImage: "info.circle.fill",
                tint: Color(UIColor.systemGray),
                value: MeFormat.appVersion
            )
            .meRow(transparency: transparency)
        } header: {
            Text("About")
        }
    }
}

/// One accent-theme swatch: a filled circle; the selected one gets a ring in
/// its own colour and a white checkmark. The whole cell is the tap target.
struct MeThemeSwatch: View {
    let theme: AccentTheme
    let isSelected: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 30

    var body: some View {
        let size = min(diameter, 40)
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(theme.fill)
                    .frame(width: size, height: size)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundColor(.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(4)
            .overlay(
                Circle()
                    .strokeBorder(theme.color, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
            )
            // Fills its sixth of the row and is at least 44pt tall, so the
            // gaps between swatches hit too (a fixed 44pt width wouldn't fit
            // six across a 320pt screen).
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        // Borderless: each swatch is its own tap target inside the row.
        .buttonStyle(.borderless)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}


/// The activity log's length - the one thing in the Me list that changes with
/// every engine event, so it redraws by itself.
private struct MeLogCountBadge: View {
    @ObservedObject private var counter = AppModel.shared.logCount

    var body: some View {
        Text("\(counter.count)")
            .font(.body.monospacedDigit())
            .foregroundColor(.secondary)
    }
}
