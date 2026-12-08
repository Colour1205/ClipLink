package io.uaena.cliplink

import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.core.EntryBatch
import io.uaena.cliplink.core.tagAsBatch
import io.uaena.cliplink.store.FileStore
import io.uaena.cliplink.store.HistoryFile
import io.uaena.cliplink.store.HistoryStore
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.Base64

/** The optional, unsigned `Batch` of an entry (docs/protocol.md "Items copied together"): read, kept, sent. */
class EntryBatchTest {

    @get:Rule
    val temp = TemporaryFolder()

    private fun batchOf(json: String): EntryBatch? = EntryBatch.parse(JSONObject("""{"Batch":$json}""").opt("Batch"))

    @Test
    fun `a batch inside its bounds is read as it came`() {
        assertEquals(EntryBatch("q9V0", 0, 2), batchOf("""{"Id":"q9V0","Index":0,"Count":2}"""))
        assertEquals(EntryBatch("x", 99, 100), batchOf("""{"Id":"x","Index":99,"Count":100}"""))
        assertEquals(EntryBatch("i".repeat(64), 1, 3), batchOf("""{"Id":"${"i".repeat(64)}","Index":1,"Count":3}"""))
        // A whole number written with a fraction is still whole.
        assertEquals(EntryBatch("x", 1, 2), batchOf("""{"Id":"x","Index":1.0,"Count":2}"""))
    }

    @Test
    fun `a batch out of bounds or of the wrong shape is no batch`() {
        listOf(
            "\"text\"", "[]", "7", "null",
            """{"Index":0,"Count":2}""",
            """{"Id":"","Index":0,"Count":2}""",
            """{"Id":"${"i".repeat(65)}","Index":0,"Count":2}""",
            """{"Id":5,"Index":0,"Count":2}""",
            """{"Id":"x","Index":"0","Count":2}""",
            """{"Id":"x","Index":0,"Count":"2"}""",
            """{"Id":"x","Index":0.5,"Count":2}""",
            """{"Id":"x","Index":0,"Count":1}""",
            """{"Id":"x","Index":0,"Count":101}""",
            """{"Id":"x","Index":-1,"Count":2}""",
            """{"Id":"x","Index":2,"Count":2}""",
            """{"Id":"x","Count":2}""",
        ).forEach { assertNull(it, batchOf(it)) }
    }

    @Test
    fun `an entry keeps its batch through JSON, and a bad one costs only the batch`() {
        val tagged = ClipboardEntry("c", "file", "DEV", "2026-09-26T10:00:00.0000001Z", "sig", EntryBatch("id", 1, 2))
        val json = tagged.toJson()
        val written = json.getJSONObject("Batch")
        assertEquals(setOf("Id", "Index", "Count"), written.keys().asSequence().toSet())
        assertEquals(EntryBatch("id", 1, 2), EntryBatch.parse(written))
        assertEquals(tagged, ClipboardEntry.fromJson(JSONObject(json.toString())))

        // As Windows writes it.
        val windows = JSONObject(
            """{"Content":"c","Type":"text","DeviceId":"DEV","Timestamp":"t","Signature":"s","Name":null,""" +
                """"Batch":{"Id":"q9V0n1uZ3m0Q6cX2bS8kTw==","Index":0,"Count":2}}""",
        )
        assertEquals(EntryBatch("q9V0n1uZ3m0Q6cX2bS8kTw==", 0, 2), ClipboardEntry.fromJson(windows)!!.batch)

        val broken = JSONObject("""{"Content":"c","Type":"text","DeviceId":"DEV","Timestamp":"t","Signature":"s","Batch":{"Id":"x","Index":3,"Count":2}}""")
        val entry = ClipboardEntry.fromJson(broken)!!
        assertNull(entry.batch)
        assertEquals("c", entry.content)

        // No batch: nothing written, exactly what older builds send.
        assertFalse(tagged.copy(batch = null).toJson().has("Batch"))
    }

    @Test
    fun `the batch is not part of the key, the deletion key or duplicate checks`() {
        val plain = ClipboardEntry("c", "text", "DEV", "2026-09-26T10:00:00.0000001Z", "sig")
        val tagged = plain.copy(batch = EntryBatch("id", 0, 2))
        assertEquals(plain.key, tagged.key)
        assertEquals(plain.deletionKey, tagged.deletionKey)

        val files = FileStore(temp.newFolder("blobs"), temp.newFolder("shared"))
        val history = HistoryStore(File(temp.root, "h.jsonl"), null, files, { false }, { })
        assertTrue(history.add(tagged))
        assertFalse(history.add(plain)) // the same entry, kept once
        assertEquals(1, history.all().size)
    }

    @Test
    fun `the history file keeps the batch, for small and big entries alike`() {
        val files = FileStore(temp.newFolder("blobs"), temp.newFolder("shared"))
        val storage = File(temp.root, "h.jsonl")
        val small = ClipboardEntry("small", "text", "DEV", "2026-09-26T10:00:01.0000001Z", "s1", EntryBatch("id", 0, 2))
        val big = ClipboardEntry("b".repeat(300_000), "image", "DEV", "2026-09-26T10:00:02.0000001Z", "s2", EntryBatch("id", 1, 2))
        HistoryStore(storage, null, files, { false }, { }).addAll(listOf(small, big))

        val read = HistoryFile.read(storage).entries
        assertEquals(listOf(EntryBatch("id", 0, 2), EntryBatch("id", 1, 2)), read.map { it.batch })
    }

    @Test
    fun `a group is tagged only from two items, and only its last 100`() {
        assertEquals(listOf<EntryBatch?>(null), EntryBatch.tags(1, "id"))
        assertTrue(EntryBatch.tags(0, "id").isEmpty())
        assertEquals(listOf(EntryBatch("id", 0, 2), EntryBatch("id", 1, 2)), EntryBatch.tags(2, "id"))

        val many = EntryBatch.tags(130, "id")
        assertTrue(many.take(30).all { it == null })
        assertEquals((0 until 100).map { EntryBatch("id", it, 100) }, many.drop(30))

        // A smaller history: only its size is tagged. Fewer than two left: none.
        val kept = EntryBatch.tags(30, "id", kept = 25)
        assertTrue(kept.take(5).all { it == null })
        assertEquals(EntryBatch("id", 24, 25), kept.last())
        assertTrue(EntryBatch.tags(3, "id", kept = 1).all { it == null })
    }

    @Test
    fun `a share's entries are tagged in order with one fresh id of 16 random bytes`() {
        val entries = (1..3).map { ClipboardEntry("f$it", "file", "DEV", "2026-09-26T10:00:0$it.0000001Z", "s$it") }
        val tagged = tagAsBatch(entries, HistoryStore.MAX_ITEMS)
        val id = tagged.first().batch!!.id
        assertEquals(16, Base64.getDecoder().decode(id).size)
        assertEquals(listOf(0, 1, 2), tagged.map { it.batch!!.index })
        assertTrue(tagged.all { it.batch!!.id == id && it.batch!!.count == 3 })
        // Nothing else about them changes: the signature never covered the batch.
        assertEquals(entries, tagged.map { it.copy(batch = null) })
        assertTrue(tagAsBatch(entries.take(1), HistoryStore.MAX_ITEMS).single().batch == null)
        assertTrue(EntryBatch.newId() != EntryBatch.newId())
    }
}
