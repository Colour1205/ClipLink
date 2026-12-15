package io.uaena.cliplink

import io.uaena.cliplink.engine.DeviceSources
import io.uaena.cliplink.engine.DeviceSources.ALL
import io.uaena.cliplink.engine.DeviceSources.Known
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The devices the Synced page can be narrowed to, and the narrowed list (HarmonyOS DeviceSources.test.ets). */
class DeviceSourcesTest {

    private data class Clip(val id: String, val deviceId: String)

    private fun paired(id: String, name: String? = null) = Known(id, name, trusted = true)

    private fun sources(items: List<Clip>, ownId: String, known: List<Known>) =
        DeviceSources.sources(items.map { it.deviceId }, ownId, known)

    @Test
    fun listsAllThenThisDeviceThenPairedAndListedDevices() {
        val items = listOf(Clip("a", "own"), Clip("b", "stranger"), Clip("c", "pc"))
        val result = sources(items, "own", listOf(paired("pc", "Desk PC"), paired("tab", "Tablet")))
        assertEquals(listOf(ALL, "own", "pc", "tab", "stranger"), result)
    }

    @Test
    fun leavesThisDeviceOutWhenItMadeNothing() {
        assertEquals(listOf(ALL, "pc"), sources(listOf(Clip("a", "pc")), "own", listOf(paired("pc"))))
    }

    @Test
    fun leavesAnUnpairedDeviceWithoutItemsOut() {
        val known = listOf(Known("gone", "Old", trusted = false), paired("pc"))
        assertEquals(listOf(ALL, "pc"), sources(emptyList(), "own", known))
    }

    @Test
    fun listsAnUnpairedDeviceThatMadeItemsAfterThePairedOnes() {
        val known = listOf(Known("near", "Aaa", trusted = false), paired("pc", "Zed"))
        assertEquals(listOf(ALL, "pc", "near"), sources(listOf(Clip("1", "near")), "own", known))
    }

    @Test
    fun ordersPairedByNameNamedFirstThenById() {
        val known = listOf(paired("z1"), paired("k2", "beta"), paired("k1", "Alpha"), paired("a9"))
        assertEquals(listOf(ALL, "k1", "k2", "a9", "z1"), sources(emptyList(), "own", known))
    }

    @Test
    fun keepsItsOrderWhateverOrderTheItemsArriveIn() {
        val known = listOf(paired("pc", "PC"), paired("phone", "Phone"))
        val first = sources(listOf(Clip("1", "phone"), Clip("2", "pc")), "own", known)
        val later = sources(listOf(Clip("2", "pc"), Clip("1", "phone")), "own", known)
        assertEquals(first, later)
    }

    @Test
    fun listsADeviceOnceWhenItIsBothPairedAndListed() {
        val items = listOf(Clip("1", "pc"), Clip("2", "pc"))
        assertEquals(listOf(ALL, "pc"), sources(items, "own", listOf(paired("pc"), paired("pc"))))
    }

    @Test
    fun aPairedRecordWinsOverAnUnpairedOneForTheSameDevice() {
        val known = listOf(Known("pc", null, trusted = false), paired("pc", "PC"), paired("aa", "Bb"))
        assertEquals(listOf(ALL, "aa", "pc"), sources(listOf(Clip("1", "pc")), "own", known))
    }

    @Test
    fun offersAChoiceOnlyWithTwoDevicesOrMore() {
        assertFalse(DeviceSources.offersChoice(listOf(ALL)))
        assertFalse(DeviceSources.offersChoice(listOf(ALL, "own")))
        assertTrue(DeviceSources.offersChoice(listOf(ALL, "own", "pc")))
    }

    @Test
    fun fallsBackToAllWhenTheDeviceIsNoLongerASource() {
        assertEquals("pc", DeviceSources.resolve("pc", listOf(ALL, "pc")))
        assertEquals(ALL, DeviceSources.resolve("pc", listOf(ALL, "own")))
        assertEquals(ALL, DeviceSources.resolve(ALL, listOf(ALL)))
    }

    @Test
    fun filtersByDeviceKeepingTheOrder() {
        val items = listOf(Clip("1", "pc"), Clip("2", "own"), Clip("3", "pc"))
        assertEquals(listOf("1", "3"), DeviceSources.filter(items, "pc") { it.deviceId }.map { it.id })
        assertSame(items, DeviceSources.filter(items, ALL) { it.deviceId })
    }
}
