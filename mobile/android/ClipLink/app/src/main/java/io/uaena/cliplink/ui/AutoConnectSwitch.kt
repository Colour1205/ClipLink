package io.uaena.cliplink.ui

/** What flipping the Auto connect switch does. */
enum class AutoConnectToggle {
    /** On, with a passcode to connect with. */
    Enable,

    /** On, but no passcode yet: the page's own field asks for one; nothing is stored until it is set. */
    AskPasscode,

    /** Off: stored off, and any passcode still being asked for is dropped. */
    Disable,
}

/**
 * The Auto connect page's switch, as HarmonyOS's AutoConnectPage has it. Plain
 * code so a JVM test can pin it.
 *
 * [asking]: the switch was turned on with no passcode, and the passcode field is
 * waiting for one. The switch reads on meanwhile, so the field has a reason to show.
 */
object AutoConnectSwitch {
    fun toggle(on: Boolean, hasPassphrase: Boolean): AutoConnectToggle = when {
        !on -> AutoConnectToggle.Disable
        hasPassphrase -> AutoConnectToggle.Enable
        else -> AutoConnectToggle.AskPasscode
    }

    /** The switch as shown: on with a passcode stored, or on while the first one is asked for. */
    fun shownOn(autoConnect: Boolean, hasPassphrase: Boolean, asking: Boolean): Boolean =
        (autoConnect && hasPassphrase) || asking

    /** The passcode section exists only for a switch that reads on: off, there is nothing to type. */
    fun showsPasscode(shownOn: Boolean): Boolean = shownOn

    /**
     * Whether the ask is still open. It closes once the engine reports Auto connect on with a passcode,
     * not on the Set tap: the key takes seconds to derive, and closing early would hide the field and
     * flick the switch off until it lands.
     */
    fun stillAsking(asking: Boolean, autoConnect: Boolean, hasPassphrase: Boolean): Boolean =
        asking && !(autoConnect && hasPassphrase)
}
