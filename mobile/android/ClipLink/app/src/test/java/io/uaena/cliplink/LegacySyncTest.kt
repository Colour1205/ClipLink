package io.uaena.cliplink

import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.net.FilePayload
import io.uaena.cliplink.net.LegacyPeers
import io.uaena.cliplink.net.Protocol
import io.uaena.cliplink.net.SyncHead
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * SyncManager with older peers, told apart by their handshake Caps: a 25-item peer's clear does not come
 * back from this device's 100 items, and a file over 1 GiB is never offered to a peer without big-files.
 */
class LegacySyncTest {

    @get:Rule
    val temp = TemporaryFolder()

    private lateinit var scope: CoroutineScope
    private lateinit var me: V2Peer

    @Before
    fun setUp() {
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        me = V2Peer("me", temp.root, scope)
    }

    @After
    fun tearDown() {
        scope.cancel()
    }

    private val legacyCaps = setOf(Protocol.CAP_FILE_ACK)

    private fun link(caps: Set<String>, id: String = "PEER"): V2Link {
        me.trusted.add("PEER")
        return V2Link(id, peerCaps = caps).also { me.connectTo(it) }
    }

    private fun headSentTo(link: V2Link): SyncHead {
        eventually("the head") { link.sentOfType(Protocol.TYPE_HISTORY_HEAD).isNotEmpty() }
        return SyncHead.parse(Wire.payload(link.sentOfType(Protocol.TYPE_HISTORY_HEAD).single()))!!
    }

    private val thirty = (1..30).map { entryOf("e$it", it) }

    private fun bigFile(n: Int) = ClipboardEntry(
        FilePayload("big.bin", "b".repeat(64), LegacyPeers.MAX_FILE_BYTES + 1).toJson(),
        ClipboardEntry.TYPE_FILE,
        "PEER",
        ts(n),
        "sig-big-$n",
    )

    @Test
    fun `a 25-item peer's clear sets a floor, and its next head offers nothing older`() {
        me.history.addAll(thirty)
        val old = link(legacyCaps)
        assertEquals((30 downTo 6).map { thirty[it - 1].dk }, headSentTo(old).keys)

        // It clears its 25: the 5 older ones stay here, and must not refill it.
        runBlocking { old.deliver(Wire.delete((6..30).map { thirty[it - 1].dk })) }
        // The floor is raised just after the entries go: wait for it, not for the history.
        eventually("the floor") { me.floors.floorOf("PEER") != null }
        assertEquals(5, me.history.all().size)
        assertEquals(ms(30), me.floors.floorOf("PEER"))

        old.close()
        val again = link(legacyCaps)
        assertTrue(headSentTo(again).keys.isEmpty())

        // Something new still goes.
        me.history.addAll(listOf(entryOf("new", 40)))
        again.close()
        val third = link(legacyCaps)
        assertEquals(listOf(entryOf("new", 40).dk), headSentTo(third).keys)
    }

    @Test
    fun `tombstones in a 25-item peer's head raise its floor too`() {
        me.history.addAll(thirty)
        val old = link(legacyCaps)
        runBlocking { old.deliver(Wire.head(emptyList(), emptyList(), listOf(thirty[19].dk, thirty[9].dk))) }
        eventually("the floor") { me.floors.floorOf("PEER") != null }
        assertEquals(28, me.history.all().size)
        assertEquals(ms(20), me.floors.floorOf("PEER"))
    }

    @Test
    fun `a peer with history-100 sets no floor and drops the one it had`() {
        me.history.addAll(thirty)
        me.floors.raise("PEER", ms(25))
        val current = link(CURRENT_CAPS)
        assertEquals(30, headSentTo(current).keys.size)
        assertNull(me.floors.floorOf("PEER"))

        runBlocking { current.deliver(Wire.delete(listOf(thirty[29].dk))) }
        eventually("one removed") { me.history.all().size == 29 }
        assertNull(me.floors.floorOf("PEER"))
    }

    @Test
    fun `a file over 1 GiB is left out of the head and answers to a peer without big-files`() {
        val big = bigFile(5)
        me.history.addAll(listOf(entryOf("a", 1), big))
        val old = link(setOf(Protocol.CAP_HISTORY_100))
        assertEquals(listOf(entryOf("a", 1).dk), headSentTo(old).keys)

        runBlocking { old.deliver(Wire.request(listOf(big.dk, entryOf("a", 1).dk))) }
        eventually("an answer") { old.sentOfType(Protocol.TYPE_HISTORY_BATCH).isNotEmpty() }
        assertEquals(listOf("a"), Wire.contentsOf(old.sentOfType(Protocol.TYPE_HISTORY_BATCH).single()))
    }

    @Test
    fun `a new file over 1 GiB goes live only to peers that take big files`() {
        val old = link(setOf(Protocol.CAP_HISTORY_100), id = "OLD")
        val current = link(CURRENT_CAPS, id = "NEW")
        headSentTo(old)
        headSentTo(current)

        runBlocking { me.sync.broadcastEntries(listOf(bigFile(9), entryOf("t", 10))) }
        eventually("the entries to the current peer") { current.sentOfType(Protocol.TYPE_ENTRY).size == 2 }
        Thread.sleep(200)
        assertEquals(1, old.sentOfType(Protocol.TYPE_ENTRY).size)
        assertEquals(1, old.sentOfType(Protocol.TYPE_ENTRY).count { it.contains("sig-t-10") })
    }
}
