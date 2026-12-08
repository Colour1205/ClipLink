package io.uaena.cliplink.net

/**
 * Everything a peer - or whoever can reach port 49000 - can make this app hold
 * in memory or on disk, and how much of it we agree to. All of these exist
 * because the app runs on a phone with a heap of a few hundred megabytes, and
 * the other end is a PC that may send, and a network that may carry, anything.
 */
object Limits {
    /** The handshake line before anything is trusted. The real one is under 1.5 KB. */
    const val MAX_HANDSHAKE_BYTES = 8 * 1024

    /** The whole handshake - connect to verdict - however slowly the peer sends it. */
    const val HANDSHAKE_DEADLINE_MS = 10_000L

    /**
     * Any line after the handshake: base64 of an encrypted envelope. A line
     * over this is read and dropped (and logged), not parsed. Sized for the
     * largest legitimate message - an inline image the clipboard bridge
     * allows (a 24 MiB PNG is 32 MiB of base64, a bit more once the entry and
     * the envelope have each escaped and wrapped it, and the line base64s it
     * once more) - while a 256 KB file chunk is a small fraction of it.
     */
    const val MAX_LINE_BYTES = 64 * 1024 * 1024

    /** An entry's content, in characters, over which the entry is dropped on arrival. */
    const val MAX_ENTRY_CONTENT_CHARS = 36 * 1024 * 1024

    /** An entry this big isn't repeated in a history_batch: it would be sent again on every connect. */
    const val MAX_RELAY_ENTRY_CHARS = 12 * 1024 * 1024

    /** What one history_batch carries, in characters of content, newest entries first. */
    const val MAX_BATCH_CHARS = 16 * 1024 * 1024

    /**
     * What the history keeps in memory and on disk, in characters of content - see HistoryStore. Sized so
     * that a full history of 100 items is not trimmed below 100 in normal use (it was 64M for 25), but never
     * more than a quarter of the heap: the whole history is held in memory, and an out-of-memory load
     * loses items for good.
     */
    val MAX_STORED_CHARS: Long = storedCharsFor(Runtime.getRuntime().maxMemory())

    /** The most the history is allowed to hold. */
    const val STORED_CHARS_CEILING = 256L * 1024 * 1024

    /** [MAX_STORED_CHARS] for a heap of [maxHeapBytes]: a quarter of it, up to [STORED_CHARS_CEILING]. */
    fun storedCharsFor(maxHeapBytes: Long): Long = minOf(STORED_CHARS_CEILING, maxHeapBytes / 4)

    /**
     * Free space an incoming file must leave on this device's disk, or its stream is refused. There is no
     * size cap on a file: the size its signed entry states, and this, bound what a peer can write here.
     */
    const val MIN_FREE_BYTES = 256L * 1024 * 1024

    /** file-ack: chunks a sender keeps sent and not yet acknowledged (2 MiB of file). */
    const val FILE_ACK_WINDOW = 8

    /** file-ack: a sender with chunks waiting gives the stream up after this long without an ack. */
    const val FILE_ACK_TIMEOUT_MS = 30_000L

    /** file-ack: a receiver gives up a paced stream that has brought nothing new for this long. */
    const val PACED_STREAM_IDLE_MS = 45_000L

    /** Files being received at once, from everyone, and from any one peer. */
    const val MAX_INCOMING_STREAMS = 8
    const val MAX_INCOMING_STREAMS_PER_PEER = 4

    /** A stream that has written nothing for this long is abandoned. */
    const val INCOMING_STREAM_IDLE_MS = 5 * 60_000L

    /** Messages one connection may have waiting for its handler; the read loop waits beyond that. */
    const val INBOX_CAPACITY = 2

    /**
     * A message, in characters, from which it counts as large: an inline
     * picture or a big history_batch, not text, a heartbeat or a 256 KB file
     * chunk (about 350 K characters once encoded). One large message at a
     * time is held on its way in, from all peers together, and one is
     * encrypted at a time on its way out - see SyncManager.registerConnection
     * and PeerConnection.send. Counting the inbox in messages alone let a
     * burst of 24 MiB pictures from several peers sit in memory at once.
     */
    const val LARGE_MESSAGE_CHARS = 2 * 1024 * 1024

    /** Sockets that have connected and not finished their handshake yet, all together. */
    const val MAX_PENDING_HANDSHAKES = 8
}
