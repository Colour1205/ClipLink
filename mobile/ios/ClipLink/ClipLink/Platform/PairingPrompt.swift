import UIKit

/// The prompt for a pairing request: a system alert, shown over whatever is
/// on screen - a tab, the pairing sheet, the QR scanner, Quick Look. UIKit's
/// alert is the OS-level modal for this; it needs no page of its own, and
/// (unlike a SwiftUI `.alert` on the root view) can be raised over a sheet.
///
/// Fed the current list of requests whenever it changes; it keeps exactly
/// one alert up, for the oldest, and takes it down again when that request
/// goes away (the other device gave up, or it was answered elsewhere).
@MainActor
final class PairingPromptPresenter {
    var onTrust: ((PairingRequest) -> Void)?
    var onIgnore: ((PairingRequest) -> Void)?
    var nameFor: (String) -> String = { DeviceLabel.short($0) }

    private var shownID: String?
    private weak var alert: UIAlertController?

    /// `active` is false while ClipLink isn't on screen: nothing can be shown
    /// then (a notification asks instead).
    func update(_ requests: [PairingRequest], active: Bool) {
        guard active, let request = requests.first else {
            dismiss()
            return
        }
        // Already up for this one.
        if shownID == request.id, alert != nil { return }
        dismiss()
        present(request)
    }

    private func present(_ request: PairingRequest) {
        let (title, message) = Self.text(for: request, name: nameFor(request.deviceId))
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        // Ignore is the bold default: the safe answer is the easy one.
        let ignore = UIAlertAction(title: String(localized: "Ignore"), style: .cancel) { [weak self] _ in
            self?.finish(request)
            self?.onIgnore?(request)
        }
        let trust = UIAlertAction(title: String(localized: "Trust"), style: .default) { [weak self] _ in
            self?.finish(request)
            self?.onTrust?(request)
        }
        alert.addAction(trust)
        alert.addAction(ignore)
        self.alert = alert
        shownID = request.id
        SyncedPresenter.present(alert)
    }

    private func finish(_ request: PairingRequest) {
        guard shownID == request.id else { return }
        shownID = nil
        alert = nil
    }

    private func dismiss() {
        shownID = nil
        guard let alert else { return }
        self.alert = nil
        if alert.presentingViewController != nil { alert.dismiss(animated: true) }
    }

    /// The name is whatever the other device chose, so its fingerprint goes
    /// with it - a copied name can't pass for a device you know. The
    /// fingerprint is the one in Me on that device.
    static func text(for request: PairingRequest, name: String) -> (title: String, message: String) {
        (String(localized: "Pair with \(name)?"), PairingRequestCopy.body(deviceId: request.deviceId))
    }
}

/// The pairing request's body, the same in the alert and the notification.
enum PairingRequestCopy {
    static func body(deviceId: String) -> String {
        String(localized: "Only trust it if you're pairing it now.\nFingerprint: \(DeviceLabel.fingerprint(deviceId))")
    }
}
