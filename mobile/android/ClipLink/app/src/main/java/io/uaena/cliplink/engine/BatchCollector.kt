package io.uaena.cliplink.engine

import io.uaena.cliplink.core.ClipboardEntry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Drives [IncomingBatches] for the engine: collects the live members of groups copied together, looks again
 * every [tickMs] while any group is open (and whenever [check] is called - a file's bytes just arrived), and
 * hands each group that is ready to [onApply], in Index order, as one clipboard write. A group that something
 * newer overtook on the clipboard, or whose members are all gone, is only kept in the history.
 */
internal class BatchCollector(
    private val scope: CoroutineScope,
    /** The clipboard's generation now - see ClipboardBridge.generation. */
    private val generation: () -> Long,
    /** Whether a member is still in the history and not deleted. */
    private val isKept: (ClipboardEntry) -> Boolean,
    /** Whether a member's content is all here: a file's bytes in the FileStore. */
    private val hasBytes: (ClipboardEntry) -> Boolean,
    /** A ready group, to go on the clipboard in one write. */
    private val onApply: (List<ClipboardEntry>) -> Unit,
    private val batches: IncomingBatches = IncomingBatches(),
    private val tickMs: Long = TICK_MS,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val lock = Any()
    private var ticker: Job? = null

    /** A member arrived. False when it is not one to wait for (see [IncomingBatches.add]): keep it only. */
    fun add(entry: ClipboardEntry): Boolean {
        if (!batches.add(entry, clock(), generation())) return false
        check()
        synchronized(lock) {
            if (ticker == null) ticker = scope.launch { tick() }
        }
        return true
    }

    /** Hands on every group that is ready now. */
    fun check() {
        val now = clock()
        val current = generation()
        batches.decide(now, { since -> current != since }, isKept, hasBytes)
            .filter { it.outcome == IncomingBatches.Outcome.Apply }
            .forEach { onApply(it.members) }
    }

    private suspend fun tick() {
        while (true) {
            delay(tickMs)
            check()
            synchronized(lock) {
                if (batches.isEmpty) {
                    ticker = null
                    return
                }
            }
        }
    }

    companion object {
        const val TICK_MS = 1_000L
    }
}
