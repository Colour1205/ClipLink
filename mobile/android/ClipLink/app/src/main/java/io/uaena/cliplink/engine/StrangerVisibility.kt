package io.uaena.cliplink.engine

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * The live answer to "can strangers see this device?": the Discoverability
 * setting together with whether the pairing screen is showing. Every gate -
 * the broadcast, the beacon replies, the handshake, the pairing prompt - asks
 * [visibleToStrangers] at the moment it decides, so a change takes effect on
 * the next beacon or connection with no restart.
 */
internal class StrangerVisibility {

    private val _mode = MutableStateFlow(Discoverability.On)
    val mode: StateFlow<Discoverability> = _mode.asStateFlow()

    /** The pairing screen is open and the app is in front - see MainActivity's onStart and onStop. */
    @Volatile
    private var pairingScreenShowing = false

    fun visibleToStrangers(): Boolean = _mode.value.visibleToStrangers(pairingScreenShowing)

    /** True when this change hid the device from strangers - a pending request then has to go. */
    @Synchronized
    fun setMode(mode: Discoverability): Boolean = turnsHidden { _mode.value = mode }

    /** As [setMode]. */
    @Synchronized
    fun setPairingScreenShowing(showing: Boolean): Boolean = turnsHidden { pairingScreenShowing = showing }

    private inline fun turnsHidden(change: () -> Unit): Boolean {
        val before = visibleToStrangers()
        change()
        return before && !visibleToStrangers()
    }
}
