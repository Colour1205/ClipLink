package io.uaena.cliplink.net

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The sender's side of file_ack flow control for one stream (docs/protocol.md "Flow control"): at most
 * [window] chunks sent and not yet acknowledged, and the stream given up once chunks wait and no ack has
 * come for [timeoutMs]. An ack counts for every chunk up to and including its index; one for a chunk not
 * sent yet, or an older one, changes nothing. A stream started again from chunk 0 gets a new window.
 */
internal class AckWindow(
    private val window: Int = Limits.FILE_ACK_WINDOW,
    private val timeoutMs: Long = Limits.FILE_ACK_TIMEOUT_MS,
) {
    /** The highest chunk index acknowledged, -1 for none. */
    private val acked = MutableStateFlow(-1)

    /** How many chunks have been sent: the next one's index. */
    @Volatile
    private var sent = 0

    /** Chunks sent and not acknowledged yet. */
    val unacked: Int get() = sent - 1 - acked.value

    /** Chunk [index] has gone out - they go out in order, from 0. */
    fun onSent(index: Int) {
        sent = maxOf(sent, index + 1)
    }

    /** The receiver is done with every chunk up to [index]. False when it changes nothing. */
    fun onAck(index: Int): Boolean {
        while (true) {
            val current = acked.value
            if (index <= current || index >= sent) return false
            if (acked.compareAndSet(current, index)) return true
        }
    }

    /** Waits until another chunk may go out. False when no ack came for [timeoutMs] meanwhile: give the stream up. */
    suspend fun awaitRoom(): Boolean = awaitUntil { unacked < window }

    /** Waits until every chunk sent is acknowledged. False when no ack came for [timeoutMs] meanwhile. */
    suspend fun awaitAll(): Boolean = awaitUntil { unacked <= 0 }

    /** Waits for [done], each ack restarting the clock: only [timeoutMs] without any ack gives up. */
    private suspend fun awaitUntil(done: () -> Boolean): Boolean {
        while (true) {
            // Read before the check: an ack landing in between then still ends the wait below.
            val before = acked.value
            if (done()) return true
            withTimeoutOrNull(timeoutMs) { acked.first { it > before } } ?: return false
        }
    }
}
