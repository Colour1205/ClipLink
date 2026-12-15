package io.uaena.cliplink

import io.uaena.cliplink.engine.DeviceRow
import io.uaena.cliplink.engine.listedDevices
import io.uaena.cliplink.engine.nearbyDevices
import org.junit.Assert.assertEquals
import org.junit.Test

/** The pairing page's Nearby list: online, not paired, not blocked. */
class NearbyDevicesTest {

    private fun row(id: String, trusted: Boolean = false, online: Boolean = true, blocked: Boolean = false) =
        DeviceRow(id, null, trusted, connected = false, addresses = emptyList(), lastSeenAtMs = null, online = online, blocked = blocked)

    @Test
    fun listsOnlyOnlineDevicesThatAreNeitherPairedNorBlocked() {
        val devices = listOf(
            row("near"),
            row("paired", trusted = true),
            row("quiet", online = false),
            row("blocked", blocked = true),
            row("other"),
        )
        assertEquals(listOf("near", "other"), nearbyDevices(devices).map { it.deviceId })
    }

    @Test
    fun devicesPageListsOnlyPairedOrBlockedDevices() {
        val devices = listOf(
            row("near"),
            row("paired", trusted = true),
            row("pairedAway", trusted = true, online = false),
            row("quiet", online = false),
            row("blocked", blocked = true),
        )
        assertEquals(listOf("paired", "pairedAway", "blocked"), listedDevices(devices).map { it.deviceId })
    }
}
