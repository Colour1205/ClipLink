package io.uaena.cliplink.engine

/**
 * The Auto connect switch and the stored passcode, as one rule set. Plain code
 * so a JVM test can pin it.
 *
 * Auto connect on with a passcode stored is the passcode behaviour: beacons
 * carry a proof, the handshake carries one, and a device proving the same
 * passcode is trusted on its own. Off behaves exactly as if no passcode were
 * set, while the passcode stays stored, so turning it back on needs no
 * retyping. Reconnecting to devices that are already trusted is not part of
 * this: it always happens.
 */
object AutoConnect {
    /**
     * The switch's value: the stored one, or - the first time a build that
     * has the switch runs, when nothing is stored yet - on if a passcode is
     * stored (that device was already auto-connecting), else off.
     */
    fun resolve(stored: Boolean?, hasPassphrase: Boolean): Boolean = stored ?: hasPassphrase

    /**
     * The switch's value when the passcode key may be stored but not readable right now: a stored key
     * counts, readable or not, so a Keystore that refuses on the first run doesn't save the switch off.
     */
    fun resolve(stored: Boolean?, hasPassphrase: Boolean, hasStoredKey: Boolean): Boolean =
        resolve(stored, hasPassphrase || hasStoredKey)

    /** Whether the passcode is used at all: a proof sent, a proof checked, a device trusted by it. */
    fun usesPassphrase(autoConnect: Boolean, hasPassphrase: Boolean): Boolean = autoConnect && hasPassphrase
}
