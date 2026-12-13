import Foundation

/// Who an automatic dial goes on with, once the answerer has said who it is.
///
/// An automatic dial (reconnect, beacon, dial fallback, the first dial after Trust) is aimed at
/// one trusted device, at an address that may since have gone to another device (DHCP hands it
/// out again). Only a trusted answerer, or one proving our passcode, is gone on with. Anyone else
/// is dropped before this device sends its handshake, so it never sees a pairing request it did
/// not ask for. A pairing dial the user started does not use this gate.
/// The same rule is in every platform's engine: change them together.
enum AutoDialGate {
    static func admits(
        answerer id: String,
        expected: String?,
        ownId: String,
        connected: Set<String>,
        trusted: Set<String>,
        ignoreTieBreaker: Bool,
        provesPasscode: () -> Bool
    ) -> Bool {
        if id != expected {
            // Someone else answered: never a second link to a connected device, and
            // only a device this one is meant to dial anyway.
            if connected.contains(id) { return false }
            if !ignoreTieBreaker, !DeviceOrder.shouldDial(peerId: id, ownId: ownId) { return false }
        }
        return trusted.contains(id) || provesPasscode()
    }
}
