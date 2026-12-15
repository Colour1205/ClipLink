package io.uaena.cliplink

import io.uaena.cliplink.engine.Discoverability
import io.uaena.cliplink.engine.StrangerVisibility
import io.uaena.cliplink.engine.hiddenBeaconTargets
import io.uaena.cliplink.store.TrustedDevice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Discoverability setting: what it reads as, who sees the device, and where a hidden one beacons. */
class DiscoverabilityTest {

    @Test
    fun nothingStoredReadsAsOn() {
        assertEquals(Discoverability.On, Discoverability.fromStored(null))
        assertEquals(Discoverability.On, Discoverability.fromStored("something newer"))
    }

    @Test
    fun eachStoredValueReadsBack() {
        Discoverability.entries.forEach { assertEquals(it, Discoverability.fromStored(it.stored)) }
    }

    @Test
    fun onIsAlwaysVisibleAndOffNever() {
        assertTrue(Discoverability.On.visibleToStrangers(pairingScreenShowing = false))
        assertTrue(Discoverability.On.visibleToStrangers(pairingScreenShowing = true))
        assertFalse(Discoverability.Off.visibleToStrangers(pairingScreenShowing = false))
        assertFalse(Discoverability.Off.visibleToStrangers(pairingScreenShowing = true))
    }

    @Test
    fun whenPairingIsVisibleOnlyWithThePairingScreenShowing() {
        assertTrue(Discoverability.WhenPairing.visibleToStrangers(pairingScreenShowing = true))
        assertFalse(Discoverability.WhenPairing.visibleToStrangers(pairingScreenShowing = false))
    }

    @Test
    fun nothingStoredStartsVisible() {
        assertTrue(StrangerVisibility(Discoverability.fromStored(null)).visibleToStrangers())
    }

    @Test
    fun aStoredOffIsHiddenFromTheStart() {
        // No setMode call: the first beacon tick must already see it hidden.
        assertFalse(StrangerVisibility(Discoverability.fromStored("off")).visibleToStrangers())
        assertFalse(StrangerVisibility(Discoverability.fromStored("when_pairing")).visibleToStrangers())
    }

    @Test
    fun switchingToOffTurnsHidden() {
        val visibility = StrangerVisibility(Discoverability.On)
        assertTrue(visibility.setMode(Discoverability.Off))
        assertFalse(visibility.visibleToStrangers())
        // Already hidden: nothing more turns hidden.
        assertFalse(visibility.setMode(Discoverability.WhenPairing))
    }

    @Test
    fun whenPairingFollowsThePairingScreen() {
        val visibility = StrangerVisibility(Discoverability.On)
        assertTrue(visibility.setMode(Discoverability.WhenPairing))
        assertFalse(visibility.setPairingScreenShowing(true))
        assertTrue(visibility.visibleToStrangers())
        assertTrue(visibility.setPairingScreenShowing(false))
        assertFalse(visibility.visibleToStrangers())
    }

    @Test
    fun thePairingScreenDoesNothingWhenOn() {
        val visibility = StrangerVisibility(Discoverability.On)
        assertFalse(visibility.setPairingScreenShowing(true))
        assertFalse(visibility.setPairingScreenShowing(false))
        assertTrue(visibility.visibleToStrangers())
    }

    @Test
    fun hiddenBeaconsGoToPairedDevicesOnly() {
        val trusted = listOf(
            TrustedDevice("own", "192.168.1.2"),
            TrustedDevice("a", "100.64.0.5"),
            TrustedDevice("b", "192.168.1.7"),
            TrustedDevice("blocked", "192.168.1.9"),
            TrustedDevice("named", "laptop.local"),
            TrustedDevice("none", null),
        )
        val heard = mapOf("a" to "192.168.1.4", "b" to "192.168.1.7", "none" to "192.168.1.8")
        val targets = hiddenBeaconTargets(trusted, "own", { it == "blocked" }) { heard[it] }
        // Where it was last heard first, then the saved address; each once; no host names.
        assertEquals(listOf("192.168.1.4", "100.64.0.5", "192.168.1.7", "192.168.1.8"), targets)
    }
}
