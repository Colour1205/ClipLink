package io.uaena.cliplink.engine

/**
 * Where an untrusted connection ended up when it asked to be paired. Decided
 * in one step under the engine's pairing lock, so that check and park can't
 * be split by another request or by the device turning hidden.
 */
internal enum class PairingPark {
    /** Now the pending request, with a prompt up. */
    Parked,

    /** Another request is already waiting for an answer. */
    Busy,

    /** Inbound, and this device turned hidden before it could be parked. */
    Hidden,
}
