package io.uaena.cliplink.net

import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.core.DotNetTimestamp

/**
 * What an older peer is sent, decided from its handshake `Caps` - plain code, so a JVM test can pin it.
 *
 * A peer without [Protocol.CAP_BIG_FILES] is never offered a file over [MAX_FILE_BYTES]: builds before it
 * refused such a file at its first chunk and asked for it again and again. A v2 peer without
 * [Protocol.CAP_HISTORY_100] keeps 25 items: its head lists at most [LEGACY_HEAD_KEYS] keys, and none at or
 * below its floor - the newest time among what it deleted here - or the older items behind what it cleared
 * would fill its history again on the next connect.
 */
object LegacyPeers {
    /** The largest file a peer without [Protocol.CAP_BIG_FILES] takes: older builds accept exactly 1 GiB. */
    const val MAX_FILE_BYTES = 1L shl 30

    /** Keys in a head sent to a peer that keeps 25 items. */
    const val LEGACY_HEAD_KEYS = 25

    /** Whether [entry] is a file too big for a peer without [Protocol.CAP_BIG_FILES]. */
    fun isBigFile(entry: ClipboardEntry): Boolean =
        entry.type == ClipboardEntry.TYPE_FILE && (FilePayload.parse(entry.content)?.fileSize ?: 0L) > MAX_FILE_BYTES

    /** Whether [entry] may be offered to [conn] at all. */
    fun offerable(entry: ClipboardEntry, conn: PeerLink): Boolean = conn.bigFiles || !isBigFile(entry)

    /** Whether a file of [size] bytes may be streamed to [conn]. */
    fun mayStream(size: Long, conn: PeerLink): Boolean = conn.bigFiles || size <= MAX_FILE_BYTES

    /** [entries] without what [conn] must not be offered. */
    fun offerableTo(entries: List<ClipboardEntry>, conn: PeerLink): List<ClipboardEntry> =
        if (conn.bigFiles) entries else entries.filterNot(::isBigFile)

    /** The v2 head for [conn]: what it may be offered, cut for a 25-item peer below its [floor] and to 25 keys. */
    fun headFor(conn: PeerLink, entries: List<ClipboardEntry>, deleted: List<String>, floor: Long?): SyncHead {
        val offered = offerableTo(entries, conn)
        if (!conn.isLegacy25) return SyncHead.forHistory(offered, deleted)
        val above = if (floor == null) offered else offered.filter { timeOf(it) > floor }
        return SyncHead.forHistory(above, deleted, LEGACY_HEAD_KEYS)
    }

    /** The floor that deleting [removed] sets: the newest of their times, or null when none was removed. */
    fun floorFor(removed: List<ClipboardEntry>): Long? = removed.maxOfOrNull(::timeOf)

    private fun timeOf(entry: ClipboardEntry): Long = DotNetTimestamp.epochMillis(entry.timestamp) ?: 0L
}
