package io.uaena.cliplink.core

import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64

/**
 * The optional, unsigned `Batch` an entry carries when one user action sent it together with others
 * (several files shared at once): the same [id] on each, its place ([index], from 0) and how many there are
 * ([count]). A receiver then puts them on its clipboard in one write instead of one replacing the other.
 * Like `Name` it is outside the signature, the key and duplicate checks; builds that do not know it ignore it.
 * See docs/protocol.md "Items copied together", HarmonyOS EntryBatch.ets and Windows BatchTag.cs.
 */
data class EntryBatch(val id: String, val index: Int, val count: Int) {

    fun toJson(): JSONObject = JSONObject().apply {
        put("Id", id)
        put("Index", index)
        put("Count", count)
    }

    companion object {
        const val MIN_COUNT = 2

        /** The history cap: a group larger than this has only its last members tagged - see [tags]. */
        const val MAX_COUNT = 100
        const val MAX_ID_CHARS = 64
        private const val ID_BYTES = 16

        private val random = SecureRandom()

        /**
         * The batch as this device keeps it, or null for none and for anything out of bounds - not an object,
         * a field of the wrong type (text where a number goes, a fraction), an empty or overlong id, a count
         * outside [MIN_COUNT]..[MAX_COUNT] or an index outside the count. A peer's text is never trusted to be
         * well formed, and a bad hint never costs the entry itself.
         */
        fun parse(raw: Any?): EntryBatch? {
            val obj = raw as? JSONObject ?: return null
            val id = obj.opt("Id") as? String ?: return null
            val index = wholeNumber(obj.opt("Index")) ?: return null
            val count = wholeNumber(obj.opt("Count")) ?: return null
            if (id.isEmpty() || id.length > MAX_ID_CHARS) return null
            if (count < MIN_COUNT || count > MAX_COUNT || index < 0 || index >= count) return null
            return EntryBatch(id, index, count)
        }

        private fun wholeNumber(raw: Any?): Int? {
            val number = raw as? Number ?: return null
            val value = number.toDouble()
            if (value != Math.floor(value) || value < Int.MIN_VALUE || value > Int.MAX_VALUE) return null
            return value.toInt()
        }

        /**
         * One tag per item of an action that sends [count] entries, in the order they go out. Only the last
         * [kept] (at most [MAX_COUNT]) are tagged, all with [id]: a receiver keeps only its newest history
         * items, and a member it has trimmed can't go on its clipboard, so a count above that could never be
         * met. Nulls for the rest, and for all of them when fewer than [MIN_COUNT] would be tagged. The same
         * rule as HarmonyOS batchTags and Windows BatchTag.For.
         */
        fun tags(count: Int, id: String, kept: Int = MAX_COUNT): List<EntryBatch?> {
            val tags = MutableList<EntryBatch?>(maxOf(count, 0)) { null }
            val tagged = minOf(count, kept, MAX_COUNT)
            if (tagged < MIN_COUNT) return tags
            for (index in 0 until tagged) tags[count - tagged + index] = EntryBatch(id, index, tagged)
            return tags
        }

        /** A fresh group id: 16 random bytes as Base64, as the other platforms make it. */
        fun newId(): String = ByteArray(ID_BYTES).also(random::nextBytes).let { Base64.getEncoder().encodeToString(it) }
    }
}

/** [entries] tagged as one group (see [EntryBatch.tags]) with a fresh id; unchanged when fewer than two would be. */
fun tagAsBatch(entries: List<ClipboardEntry>, kept: Int, id: String = EntryBatch.newId()): List<ClipboardEntry> {
    val tags = EntryBatch.tags(entries.size, id, kept)
    return entries.mapIndexed { i, entry -> tags[i]?.let { entry.copy(batch = it) } ?: entry }
}
