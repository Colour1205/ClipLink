import Foundation

// Auto connect: whether the stored passcode is used. On (with a passcode),
// beacons carry its proof, the handshake sends it and devices proving the same
// passcode are trusted on sight. Off, the engine behaves exactly as if no
// passcode were set, but keeps it, so turning Auto connect on again needs no
// retyping. Not a wire change. The setting lives in engine_settings.json, which
// the Share extension reads too. The reconnect to devices already trusted is
// not part of it and never stops.
extension SyncEngine {
    static let autoConnectSetting = "auto_connect"

    /// The passcode key to act on: nil while Auto connect is off.
    var activePassphraseKey: Data? { autoConnect ? passphraseKey : nil }

    /// The proof this device's beacons carry: nil while Auto connect is off.
    var activeProof: String? { autoConnect ? cachedProof : nil }

    /// The first run of a build with Auto connect (nothing saved): on exactly when a passcode is
    /// stored - read now, or stored but unreadable for the moment. When the
    /// store can't tell at all, off for now and not settled: nothing is saved,
    /// and the next start (or reload) asks again.
    static func firstRunAutoConnect(keyRead: Bool, presence: () -> SecretPresence) -> (on: Bool, settled: Bool) {
        if keyRead { return (true, true) }
        switch presence() {
        case .present: return (true, true)
        case .absent: return (false, true)
        case .unknown: return (false, false)
        }
    }

    /// Works out the first-run answer (see firstRunAutoConnect) from the
    /// passcode as just read.
    func settleAutoConnect() {
        let answer = Self.firstRunAutoConnect(keyRead: passphraseKey != nil) { secrets.presence(for: Self.passphraseSecretKey) }
        autoConnect = answer.on
        autoConnectSettled = answer.settled
    }

    /// Turns Auto connect on or off; the passcode stays either way. Turning it
    /// on with no passcode stored does nothing: the UI asks for one first.
    public func setAutoConnect(_ on: Bool) {
        queue.async { [self] in
            guard on != autoConnect, !on || passphraseKey != nil else { return }
            autoConnect = on
            autoConnectSettled = true
            saveSettings()
            log(on ? "auto connect on" : "auto connect off")
            schedulePublish()
            if on && running {
                beaconTick()
                udpSweep(force: true)
                tcpSweep(force: true, reason: "passcode")
            }
        }
    }
}
