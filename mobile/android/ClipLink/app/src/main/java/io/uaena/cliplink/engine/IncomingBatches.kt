package io.uaena.cliplink.engine

import io.uaena.cliplink.core.ClipboardEntry

/**
 * Received live entries that were copied together (see [io.uaena.cliplink.core.EntryBatch]), gathered so the
 * whole group goes on the clipboard in one write. Written one by one, every write replaced the last and only
 * one item was left - for files, the first whose bytes finished. The Android twin of Windows ReceivedBatches.
 *
 * A group is keyed by its maker and Id. It notes the clipboard's generation when its first member arrives:
 * if anything newer reaches the clipboard before the group is written - a copy made here, or another item
 * ClipLink puts there, another group included - the group is only stored. It is ready once all Count members
 * are here and every one's bytes are, or once no new member came for [quietMs] and the ones here have their
 * bytes; bytes are waited for at most [maxWaitMs] after the first member, then whatever has them goes on.
 * Members deleted meanwhile are left out. Only the decisions are made here; the engine writes the clipboard.
 * Thread-safe.
 */
class IncomingBatches(
    private val quietMs: Long = QUIET_MS,
    private val maxWaitMs: Long = MAX_WAIT_MS,
) {
    enum class Outcome { Apply, StoreOnly }

    /** A finished group: [members] in Index order, to put on the clipboard or only to keep. */
    class Decision(val outcome: Outcome, val id: String, val members: List<ClipboardEntry>)

    private class Open(val generation: Long, val armedAt: Long, val count: Int) {
        var lastMemberAt = armedAt
        val members = sortedMapOf<Int, ClipboardEntry>()
    }

    private val open = LinkedHashMap<Pair<String, String>, Open>()

    /** Finished groups, remembered so a member arriving late is only stored and never goes on by itself. */
    private val finished = LinkedHashSet<Pair<String, String>>()

    val isEmpty: Boolean @Synchronized get() = open.isEmpty()

    /**
     * A member arrived at [now], with the clipboard at [generation]. False when it is not one to wait for -
     * no batch, its group already finished, or an Index beyond the Count its group began with: keep it only.
     */
    @Synchronized
    fun add(entry: ClipboardEntry, now: Long, generation: Long): Boolean {
        val tag = entry.batch ?: return false
        val key = entry.deviceId to tag.id
        if (key in finished) return false
        val group = open.getOrPut(key) { Open(generation, now, tag.count) }
        // A different Count for the same Id is a broken sender: the first one counts.
        if (tag.index >= group.count) return false
        group.members.putIfAbsent(tag.index, entry)
        group.lastMemberAt = now
        return true
    }

    /**
     * The groups that are done at [now], each taken out once. [changedSince]: whether anything newer reached
     * the clipboard since a generation; [isKept]: whether a member is still in the history and not deleted;
     * [hasBytes]: whether a member's content is all here (a file's bytes in the FileStore).
     */
    @Synchronized
    fun decide(
        now: Long,
        changedSince: (Long) -> Boolean,
        isKept: (ClipboardEntry) -> Boolean,
        hasBytes: (ClipboardEntry) -> Boolean,
    ): List<Decision> {
        val done = ArrayList<Decision>()
        val iterator = open.entries.iterator()
        while (iterator.hasNext()) {
            val (key, group) = iterator.next()
            val decision = decideOne(key.second, group, now, changedSince, isKept, hasBytes) ?: continue
            iterator.remove()
            rememberFinished(key)
            done += decision
        }
        return done
    }

    private fun decideOne(
        id: String,
        group: Open,
        now: Long,
        changedSince: (Long) -> Boolean,
        isKept: (ClipboardEntry) -> Boolean,
        hasBytes: (ClipboardEntry) -> Boolean,
    ): Decision? {
        val kept = group.members.values.filter(isKept)
        if (kept.isEmpty() || changedSince(group.generation)) return Decision(Outcome.StoreOnly, id, kept)
        val ready = kept.filter(hasBytes)
        val closed = group.members.size == group.count || now - group.lastMemberAt >= quietMs
        val expired = now - group.armedAt > maxWaitMs
        if (!(closed && ready.size == kept.size) && !expired) return null
        return if (ready.isEmpty()) Decision(Outcome.StoreOnly, id, kept) else Decision(Outcome.Apply, id, ready)
    }

    private fun rememberFinished(key: Pair<String, String>) {
        finished.remove(key)
        finished.add(key)
        if (finished.size > MAX_FINISHED) finished.remove(finished.first())
    }

    companion object {
        /** A missing member is given up on once no other came for this long. */
        const val QUIET_MS = 10_000L

        /** Bytes still on their way after this long: the members that have theirs go on without the rest. */
        const val MAX_WAIT_MS = 10 * 60 * 1000L

        private const val MAX_FINISHED = 64
    }
}
