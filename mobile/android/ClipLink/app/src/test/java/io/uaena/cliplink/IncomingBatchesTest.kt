package io.uaena.cliplink

import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.core.EntryBatch
import io.uaena.cliplink.engine.BatchCollector
import io.uaena.cliplink.engine.IncomingBatches
import io.uaena.cliplink.engine.IncomingBatches.Outcome
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicLong

/** When a received group copied together goes on the clipboard in one write, and when it is only kept. */
class IncomingBatchesTest {

    private val quiet = 10_000L
    private val maxWait = 600_000L

    private fun member(id: String, index: Int, count: Int, type: String = "text", device: String = "dev") =
        ClipboardEntry("item $index", type, device, ts(index), "sig-$id-$index", EntryBatch(id, index, count))

    private fun IncomingBatches.decide(
        now: Long,
        changed: Boolean = false,
        kept: (ClipboardEntry) -> Boolean = { true },
        bytes: (ClipboardEntry) -> Boolean = { true },
    ) = decide(now, { changed }, kept, bytes)

    @Test
    fun `a complete group goes on at once in index order`() {
        val batches = IncomingBatches(quiet, maxWait)
        assertTrue(batches.add(member("a", 1, 2), 0, 5))
        assertTrue(batches.decide(0).isEmpty())
        assertTrue(batches.add(member("a", 0, 2), 10, 5))

        val decision = batches.decide(10).single()
        assertEquals(Outcome.Apply, decision.outcome)
        assertEquals(listOf(0, 1), decision.members.map { it.batch!!.index })
        assertTrue(batches.isEmpty)
    }

    @Test
    fun `a complete group waits for a file's bytes, at most the longest wait`() {
        val batches = IncomingBatches(quiet, maxWait)
        batches.add(member("a", 0, 2), 0, 1)
        batches.add(member("a", 1, 2, "file"), 0, 1)
        val onlyText = { e: ClipboardEntry -> e.type == "text" }

        assertTrue(batches.decide(quiet * 3, bytes = onlyText).isEmpty())
        val decision = batches.decide(maxWait + 1, bytes = onlyText).single()
        assertEquals(Outcome.Apply, decision.outcome)
        assertEquals("text", decision.members.single().type)
    }

    @Test
    fun `a missing member is given up on after 10 quiet seconds`() {
        val batches = IncomingBatches(quiet, maxWait)
        batches.add(member("a", 0, 3), 0, 1)
        batches.add(member("a", 2, 3), 1000, 1)
        assertTrue(batches.decide(1000 + quiet - 1).isEmpty())
        assertEquals(listOf(0, 2), batches.decide(1000 + quiet).single().members.map { it.batch!!.index })
    }

    @Test
    fun `something newer on the clipboard, or every member deleted, keeps it off - and late members too`() {
        val batches = IncomingBatches(quiet, maxWait)
        batches.add(member("a", 0, 2), 0, 1)
        assertEquals(Outcome.StoreOnly, batches.decide(1, changed = true).single().outcome)
        assertFalse(batches.add(member("a", 1, 2), 2, 1))

        batches.add(member("b", 0, 2), 0, 1)
        val gone = batches.decide(1, kept = { false }).single()
        assertEquals(Outcome.StoreOnly, gone.outcome)
        assertTrue(gone.members.isEmpty())
    }

    @Test
    fun `groups are told apart by their maker and id, and a broken count is not waited for`() {
        val batches = IncomingBatches(quiet, maxWait)
        batches.add(member("same", 0, 2, device = "one"), 0, 1)
        batches.add(member("same", 1, 2, device = "two"), 0, 1)
        assertTrue(batches.decide(1).isEmpty())
        // The first Count counts: an Index beyond it is only kept.
        assertFalse(batches.add(member("same", 2, 3, device = "one"), 1, 1))
        assertFalse(batches.add(ClipboardEntry("plain", "text", "one", ts(1), "s"), 1, 1))
        assertEquals(2, batches.decide(quiet + 1).size)
    }

    @Test
    fun `the collector hands a ready group on once, and looks again by itself while one is open`() {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val clock = AtomicLong(0)
        val applied = CopyOnWriteArrayList<List<ClipboardEntry>>()
        val collector = BatchCollector(
            scope, generation = { 7L }, isKept = { true }, hasBytes = { true }, onApply = { applied.add(it) },
            batches = IncomingBatches(quiet, maxWait), tickMs = 20, clock = clock::get,
        )
        try {
            assertTrue(collector.add(member("a", 0, 3)))
            assertTrue(collector.add(member("a", 1, 3)))
            assertTrue(applied.isEmpty())
            // The third never comes: the ticker finds the group quiet.
            clock.set(quiet)
            eventually("applied by the ticker") { applied.size == 1 }
            assertEquals(listOf(0, 1), applied.single().map { it.batch!!.index })
            assertFalse(collector.add(member("a", 2, 3)))
            Thread.sleep(100)
            assertEquals(1, applied.size)
        } finally {
            scope.cancel()
        }
    }
}
