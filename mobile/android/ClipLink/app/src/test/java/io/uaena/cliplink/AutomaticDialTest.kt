package io.uaena.cliplink

import io.uaena.cliplink.core.Base64Codec
import io.uaena.cliplink.engine.DialAnswer
import io.uaena.cliplink.engine.DialOrigin
import io.uaena.cliplink.engine.judge
import io.uaena.cliplink.store.TrustedDevice
import io.uaena.cliplink.store.withoutAddress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.Base64

/**
 * A dial the app makes on its own, to a trusted device's cached address,
 * answered by whoever holds that address now: a stranger is closed without
 * a pairing request, and the address is no longer the trusted device's.
 */
class AutomaticDialTest {

    private val codec = object : Base64Codec {
        override fun encode(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
        override fun decodeOrNull(text: String?): ByteArray? =
            if (text.isNullOrEmpty()) null else Base64.getMimeDecoder().decode(text)
    }

    private val expected = Base64.getEncoder().encodeToString(ByteArray(40) { it.toByte() })
    private val other = Base64.getEncoder().encodeToString(ByteArray(40) { (it + 1).toByte() })

    @Test
    fun `a stranger answering an automatic dial is dropped`() {
        assertEquals(DialAnswer.Drop, DialOrigin.Automatic(expected).judge(other, answererTrusted = false, codec))
    }

    @Test
    fun `the device the automatic dial was for is kept`() {
        assertEquals(DialAnswer.Keep, DialOrigin.Automatic(expected).judge(expected, answererTrusted = true, codec))
    }

    @Test
    fun `the same key spelt differently is still the device dialled`() {
        val respelt = expected.substring(0, 10) + " " + expected.substring(10)
        assertEquals(DialAnswer.Keep, DialOrigin.Automatic(expected).judge(respelt, answererTrusted = false, codec))
    }

    @Test
    fun `another trusted device answering is kept as itself`() {
        assertEquals(DialAnswer.Keep, DialOrigin.Automatic(expected).judge(other, answererTrusted = true, codec))
    }

    @Test
    fun `a dial the user started keeps whoever answers`() {
        assertEquals(DialAnswer.Keep, DialOrigin.User.judge(other, answererTrusted = false, codec))
    }

    @Test
    fun `the stale address is forgotten, trust and name kept`() {
        val devices = listOf(TrustedDevice(expected, "192.168.1.184", "Laptop"), TrustedDevice(other, "192.168.1.9"))
        val updated = devices.withoutAddress(expected, "192.168.1.184")
        assertEquals(listOf(TrustedDevice(expected, null, "Laptop"), TrustedDevice(other, "192.168.1.9")), updated)
    }

    @Test
    fun `an address that has changed since the dial is left alone`() {
        val devices = listOf(TrustedDevice(expected, "100.64.0.2"))
        assertNull(devices.withoutAddress(expected, "192.168.1.184"))
        assertNull(devices.withoutAddress(other, "100.64.0.2"))
    }
}
