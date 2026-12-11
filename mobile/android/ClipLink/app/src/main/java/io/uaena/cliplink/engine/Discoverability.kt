package io.uaena.cliplink.engine

/**
 * Who can find this device and ask to pair with it. Plain code so a JVM test
 * can pin it; the same rule as the Windows, HarmonyOS and iOS engines.
 *
 * Hidden only means hidden from strangers. Paired devices still find this one
 * (it keeps listening, answers their beacons and sends its beacon straight to
 * their saved addresses), and a pairing the user starts from here - Nearby,
 * a code, an address, a link - always goes out.
 */
enum class Discoverability(val stored: String) {
    On("on"),
    WhenPairing("when_pairing"),
    Off("off"),
    ;

    /**
     * Whether strangers can see this device right now. When pairing needs the
     * pairing screen open with the app in front: left open behind the home
     * screen it would go on taking requests nobody is there to see.
     */
    fun visibleToStrangers(pairingScreenShowing: Boolean): Boolean = when (this) {
        On -> true
        WhenPairing -> pairingScreenShowing
        Off -> false
    }

    companion object {
        /**
         * The stored value, or [On] when there is none: a device that updates
         * goes on being found exactly as before. Anything unknown (a newer
         * build's value) is [On] too, which is how that build was found until now.
         */
        fun fromStored(value: String?): Discoverability = entries.firstOrNull { it.stored == value } ?: On
    }
}
