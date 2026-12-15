package io.uaena.cliplink

import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.net.FilePayload
import io.uaena.cliplink.net.LegacyPeers
import io.uaena.cliplink.net.Protocol
import io.uaena.cliplink.store.MemoryHistoryFloors
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What an older peer is offered, from its Caps: the 25-key head below its floor, and no file over 1 GiB. */
class LegacyPeersTest {

    private val legacy25 = V2Link("OLD", peerCaps = setOf(Protocol.CAP_FILE_ACK))
    private val current = V2Link("NEW")
    private val v1 = V2Link("V1", peerProtocol = 1, peerCaps = emptySet())

    private fun fileOf(size: Long, n: Int) = ClipboardEntry(
        FilePayload("f$n.bin", "a".repeat(63) + (n % 10), size).toJson(),
        ClipboardEntry.TYPE_FILE,
        "PEER",
        ts(n),
        "sig-file-$n",
    )

    private val entries = (1..40).map { entryOf("e$it", it) }

    @Test
    fun `caps say which peers keep 25 items and which take big files`() {
        assertTrue(legacy25.isLegacy25)
        assertFalse(legacy25.bigFiles)
        assertFalse(current.isLegacy25)
        assertTrue(current.bigFiles)
        // A v1 peer is not legacy-25: it keeps its own newest-25 batch path.
        assertFalse(v1.isLegacy25)
        assertFalse(v1.bigFiles)
    }

    @Test
    fun `a current peer gets the full head`() {
        val head = LegacyPeers.headFor(current, entries, listOf("x"), floor = ms(30))
        assertEquals(40, head.keys.size)
        assertEquals(listOf("x"), head.deleted)
    }

    @Test
    fun `a 25-item peer gets the newest 25 keys with their times`() {
        val head = LegacyPeers.headFor(legacy25, entries, emptyList(), floor = null)
        assertEquals((40 downTo 16).map { entryOf("e$it", it).dk }, head.keys)
        assertEquals((40 downTo 16).map(::ms), head.times)
    }

    @Test
    fun `a 25-item peer's head leaves out everything at or below its floor`() {
        val head = LegacyPeers.headFor(legacy25, entries, emptyList(), floor = ms(30))
        assertEquals((40 downTo 31).map { entryOf("e$it", it).dk }, head.keys)
        assertEquals((40 downTo 31).map(::ms), head.times)
    }

    @Test
    fun `the floor is the newest time among what was removed`() {
        assertEquals(ms(7), LegacyPeers.floorFor(listOf(entryOf("a", 3), entryOf("b", 7), entryOf("c", 5))))
        assertNull(LegacyPeers.floorFor(emptyList()))
    }

    @Test
    fun `a file over 1 GiB is offered only to a peer that takes big files`() {
        val big = fileOf(LegacyPeers.MAX_FILE_BYTES + 1, 1)
        val exact = fileOf(LegacyPeers.MAX_FILE_BYTES, 2)
        val text = entryOf("t", 3)
        assertTrue(LegacyPeers.isBigFile(big))
        assertFalse(LegacyPeers.isBigFile(exact))
        assertFalse(LegacyPeers.isBigFile(text))

        assertEquals(listOf(exact, text), LegacyPeers.offerableTo(listOf(big, exact, text), legacy25))
        assertEquals(listOf(exact, text), LegacyPeers.offerableTo(listOf(big, exact, text), v1))
        assertEquals(listOf(big, exact, text), LegacyPeers.offerableTo(listOf(big, exact, text), current))
        assertEquals(listOf(exact.dk, text.dk).reversed(), LegacyPeers.headFor(legacy25, listOf(big, exact, text), emptyList(), null).keys)
    }

    @Test
    fun `a stream over 1 GiB goes only to a peer that takes big files`() {
        assertTrue(LegacyPeers.mayStream(LegacyPeers.MAX_FILE_BYTES, legacy25))
        assertFalse(LegacyPeers.mayStream(LegacyPeers.MAX_FILE_BYTES + 1, legacy25))
        assertFalse(LegacyPeers.mayStream(LegacyPeers.MAX_FILE_BYTES + 1, v1))
        assertTrue(LegacyPeers.mayStream(LegacyPeers.MAX_FILE_BYTES + 1, current))
    }

    @Test
    fun `a floor only rises, and goes when dropped`() {
        val floors = MemoryHistoryFloors()
        assertNull(floors.floorOf("P"))
        floors.raise("P", 10)
        floors.raise("P", 5)
        assertEquals(10L, floors.floorOf("P"))
        floors.raise("P", 20)
        assertEquals(20L, floors.floorOf("P"))
        floors.drop("P")
        assertNull(floors.floorOf("P"))
    }
}
