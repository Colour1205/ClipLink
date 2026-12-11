package io.uaena.cliplink.ui

/**
 * What happened to the pairing screen. Restored is kept apart from Opened
 * because both make the screen visible, but only a real open is the user
 * asking for requests now - a rotation must not end every quiet time.
 */
enum class PairingScreenChange {
    /** The user navigated to it. */
    Opened,

    /** A fresh Activity (rotation, process recreation) brought it back up. */
    Restored,

    /** The user left it. */
    Closed;

    val showing: Boolean get() = this != Closed
}
