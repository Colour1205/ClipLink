import Combine
import Foundation
import UserNotifications

/// The first-launch sheet's state: whether it is up, which step shows, and
/// what its buttons do. The real work (saving the consent, starting sync,
/// asking for permissions) stays in AppModel, so the sheet and Me never
/// disagree.
@MainActor
final class OnboardingModel: ObservableObject {
    enum Step: Int, CaseIterable { case welcome, consent, permissions }

    /// Up until Start. Begins down: RootView raises it a moment after the
    /// tabs appear, so it rises over them rather than appearing with them.
    @Published var presented = false
    @Published private(set) var step: Step = .welcome
    /// Which way the latest step change went - Disagree slides back.
    @Published private(set) var forward = true
    /// The system's answer for notifications; with the setting it decides
    /// whether the row says Allowed.
    @Published private(set) var notificationsAuthorized = false

    private let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    /// Shown until the privacy policy is agreed to - installs from before
    /// the onboarding included, once.
    var needed: Bool { !app.settings.privacyAgreed }

    func next() { go(to: .consent, forward: true) }

    /// Agree: AppModel keeps it and starts syncing; the sheet moves on to
    /// the permissions, which may already be allowed on an upgrade.
    func agree() {
        app.agreeToPrivacy()
        refreshNotifications()
        go(to: .permissions, forward: true)
    }

    /// Disagree. An iOS app may not quit itself (App Review), so the sheet
    /// stays, back on the welcome step, and nothing starts until Agree.
    func disagree() { go(to: .welcome, forward: false) }

    /// The same as Me › "Send clipboard on open". iOS has no clipboard
    /// permission to request: it asks "Allow Paste?" when the app reads.
    func allowClipboard() { app.settings.autoCapture = true }

    /// The same as turning on Me › "New item notifications": the system's
    /// prompt, and the setting on only if it said yes.
    func allowNotifications() {
        app.setNotifyBackgroundItems(true) { [weak self] granted in
            self?.notificationsAuthorized = granted
        }
    }

    func finish() { presented = false }

    func refreshNotifications() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let authorized = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            DispatchQueue.main.async { [weak self] in self?.notificationsAuthorized = authorized }
        }
    }

    /// The direction is published first, in an update of its own: a step
    /// that leaves slides out with the transition it had in its last update,
    /// so it must already know which way to go. (The sheet animates `step`.)
    private func go(to step: Step, forward: Bool) {
        guard step != self.step else { return }
        self.forward = forward
        DispatchQueue.main.async { [weak self] in self?.step = step }
    }
}
