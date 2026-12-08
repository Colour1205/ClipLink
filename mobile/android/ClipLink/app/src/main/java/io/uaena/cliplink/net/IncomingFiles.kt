package io.uaena.cliplink.net

import io.uaena.cliplink.core.toHex
import io.uaena.cliplink.store.FileStore
import java.io.RandomAccessFile
import java.security.MessageDigest

/**
 * The files arriving as file_chunk streams, keyed by hash exactly as the
 * stream spells it - SyncManager's bookkeeping, kept apart from sockets so it
 * can be tested off-device. [O] is whatever tells one sender from another.
 *
 * One sender per file: the first stream to start one owns it until it is
 * stored or abandoned, and every other sender's chunks for it are ignored.
 * Keyed by hash alone, two peers answering the same broadcast file_request
 * used to write their chunks into one file, which then failed its hash check.
 *
 * Calls for one sender must come one at a time, in the order its chunks
 * arrived - SyncManager handles each connection's messages on a single
 * coroutine for exactly that. Different senders' calls may overlap.
 *
 * A peer is trusted, not infallible, and what it sends lands on this phone's
 * disk, so what it may do is bounded: no file over the size its signed entry
 * says ([sizeHint]) - there is no fixed cap - nor one that would leave less
 * than [minFreeBytes] free ([freeBytes]), no more than [maxStreams] at once
 * ([maxStreamsPerOwner] from one sender), and a stream that stops getting
 * chunks is let go after [idleMs] - [pacedIdleMs] from a sender that paces
 * its stream with file_ack ([isPaced]) - instead of keeping its .tmp for ever
 * (see [dropStale]).
 */
internal class IncomingFiles<O : Any>(
    private val fileStore: FileStore,
    /** How big [hash]'s entry says the file is, when a stream of it starts; null if nothing says. */
    private val sizeHint: (String) -> Long? = { null },
    /** The bytes free on the disk the files are written to. */
    private val freeBytes: () -> Long = fileStore::freeBytes,
    private val minFreeBytes: Long = Limits.MIN_FREE_BYTES,
    private val maxStreams: Int = Limits.MAX_INCOMING_STREAMS,
    private val maxStreamsPerOwner: Int = Limits.MAX_INCOMING_STREAMS_PER_PEER,
    private val idleMs: Long = Limits.INCOMING_STREAM_IDLE_MS,
    /** Whether a sender paces its streams with file_ack: it stops for good once it has stopped for [pacedIdleMs]. */
    private val isPaced: (O) -> Boolean = { false },
    private val pacedIdleMs: Long = Limits.PACED_STREAM_IDLE_MS,
    private val clock: () -> Long = System::currentTimeMillis,
) {

    /** What one chunk came to. */
    sealed interface Result {
        /** Written; more to come. */
        data object Written : Result

        /** The last one: the file is complete, checked, and in the store. */
        data object Stored : Result

        /** The transfer is abandoned and its bytes gone - [reason] says why. */
        data class Failed(val reason: String) : Result

        /**
         * Not for writing: another sender has this file, it's already here,
         * this stream started before this device was listening for it, or
         * there are already as many streams as are allowed.
         */
        data object Ignored : Result

        /**
         * Refused: the disk hasn't room for it. Asking again now would only bring the same bytes to be
         * thrown away again - it waits for a later request (a device connecting), when there may be room.
         */
        data object NoRoom : Result

        /** The rest of a stream refused as [NoRoom]: nothing to do with it, nor at its end. */
        data object Discarded : Result
    }

    private class Transfer<T>(val owner: T, val file: RandomAccessFile, val expectedSize: Long?, now: Long) {
        var nextIndex = 0
        var received = 0L

        /**
         * SHA-256 of every byte written so far, in order. Checking the file
         * once the last chunk is in then needs no second pass over it - the
         * whole file read back from flash while this sender's other messages
         * wait. A stream that starts over gets a new Transfer, so a new digest.
         */
        val digest: MessageDigest = MessageDigest.getInstance("SHA-256")

        @Volatile
        var lastWriteAt = now
    }

    private val transfers = HashMap<String, Transfer<O>>()

    /** The streams refused as [Result.NoRoom] whose last chunk hasn't come yet: hash and sender. Under transfers' lock. */
    private val refused = HashSet<Pair<String, O>>()

    fun isReceiving(hash: String): Boolean = synchronized(transfers) { hash in transfers }

    fun receive(owner: O, chunk: FileChunkMessage, bytes: ByteArray): Result {
        val hash = chunk.fileHash
        // Only the lookup is locked. A transfer is only ever written by its
        // owner's calls, which never overlap; anyone else just sees it's taken.
        val transfer = synchronized(transfers) {
            val current = transfers[hash]
            if (current != null) {
                if (current.owner != owner) return Result.Ignored
                if (chunk.chunkIndex != current.nextIndex) {
                    drop(hash, current)
                    // Chunk 0 again is its sender starting over - after a
                    // stream of the same file that broke off, say - so start
                    // over with it. Never append to the old one's bytes.
                    if (chunk.chunkIndex != 0) return Result.Failed("file chunk out of order")
                }
            }
            transfers[hash] ?: run {
                if (hash to owner in refused) {
                    if (chunk.chunkIndex != 0) {
                        if (chunk.isLast) refused.remove(hash to owner)
                        return Result.Discarded
                    }
                    // Chunk 0 again: the sender starting over - weighed afresh.
                    refused.remove(hash to owner)
                }
                // A stream whose start this device missed can never hash
                // right, and a file already here needs nothing more.
                if (chunk.chunkIndex != 0 || fileStore.exists(hash)) return Result.Ignored
                if (transfers.size >= maxStreams || transfers.values.count { it.owner == owner } >= maxStreamsPerOwner) {
                    return Result.Ignored
                }
                val expected = sizeHint(hash)
                if (!roomFor(expected ?: 0L)) return refuse(hash, owner, chunk)
                start(hash, owner, expected) ?: return Result.Failed("couldn't create a file for an incoming transfer")
            }
        }

        transfer.received += bytes.size
        val expected = transfer.expectedSize
        if (expected != null && transfer.received > expected) {
            synchronized(transfers) { drop(hash, transfer) }
            return Result.Failed("file is bigger than its entry says")
        }
        // A size nobody stated was not checked at the start: the disk is, as the bytes come.
        if (expected == null && !roomFor(bytes.size.toLong())) {
            return synchronized(transfers) {
                drop(hash, transfer)
                refuse(hash, owner, chunk)
            }
        }
        try {
            transfer.file.write(bytes)
        } catch (e: Exception) {
            synchronized(transfers) { drop(hash, transfer) }
            return Result.Failed("failed writing file chunk ($e)")
        }
        // Only after the write succeeded: a failed one dropped the transfer
        // above, so the digest never covers bytes that aren't on disk.
        transfer.digest.update(bytes)
        transfer.lastWriteAt = clock()
        transfer.nextIndex++
        if (!chunk.isLast) return Result.Written

        runCatching { transfer.file.close() }
        val temp = fileStore.tempPath(hash)
        // A size the signed entry states is part of what the sender vouched
        // for: bytes that hash right but number otherwise are not its file.
        val sizeOk = transfer.expectedSize == null || transfer.received == transfer.expectedSize
        // The hash inside the SIGNED entry is what's trusted here, never
        // whatever bytes actually turned up - and the digest is of exactly the
        // bytes written to the temp file, in order. Still this sender's while
        // it's checked, so no other stream can start on the same temp file.
        val verified = sizeOk && transfer.digest.digest().toHex().equals(hash, ignoreCase = true)
        val stored = verified && temp.renameTo(fileStore.path(hash))
        synchronized(transfers) { transfers.remove(hash, transfer) }
        if (stored) return Result.Stored
        temp.delete()
        return Result.Failed(
            when {
                !sizeOk -> "file size doesn't match its entry"
                verified -> "couldn't store a received file"
                else -> "file transfer failed hash verification"
            },
        )
    }

    /**
     * Abandons every transfer [owner] was sending - its link is gone, and its
     * streams can't be resumed, only started over. Returns their hashes.
     */
    fun abandonAll(owner: O): List<String> = synchronized(transfers) {
        refused.removeAll { it.second == owner }
        val owned = transfers.filterValues { it.owner == owner }
        owned.forEach { (hash, transfer) -> drop(hash, transfer) }
        owned.keys.toList()
    }

    /**
     * Abandons the transfers that haven't written a chunk for [idleMs]: a
     * sender that started a file and never finished it - or a link that went
     * quiet without closing - would otherwise leave its .tmp, however big,
     * for as long as the app runs. A paced sender ([isPaced]) that stopped
     * for [pacedIdleMs] has given its stream up (no ack came for its 30 s),
     * and never sends the rest. Returns their hashes.
     */
    fun dropStale(): List<String> = synchronized(transfers) {
        val now = clock()
        val stale = transfers.filterValues { now - it.lastWriteAt > if (isPaced(it.owner)) pacedIdleMs else idleMs }
        stale.forEach { (hash, transfer) -> drop(hash, transfer) }
        stale.keys.toList()
    }

    /** Under the lock: [chunk]'s stream is refused for want of room - see [Result.NoRoom]. */
    private fun refuse(hash: String, owner: O, chunk: FileChunkMessage): Result {
        if (!chunk.isLast) refused.add(hash to owner)
        return Result.NoRoom
    }

    /** Whether [bytes] more still leave [minFreeBytes] free. */
    private fun roomFor(bytes: Long): Boolean {
        val free = runCatching(freeBytes).getOrDefault(Long.MAX_VALUE)
        return free - bytes >= minFreeBytes
    }

    /** Under the lock. */
    private fun start(hash: String, owner: O, expected: Long?): Transfer<O>? = try {
        val temp = fileStore.tempPath(hash)
        temp.parentFile?.mkdirs()
        temp.delete()
        Transfer(owner, RandomAccessFile(temp, "rw"), expected, clock()).also { transfers[hash] = it }
    } catch (e: Exception) {
        null
    }

    /**
     * Under the lock. The .tmp goes only if [transfer] was still the live one
     * for [hash]: a late drop (a write that failed after the transfer was
     * abandoned) must not delete the file of a newer stream that has since
     * taken the name.
     */
    private fun drop(hash: String, transfer: Transfer<O>) {
        val live = transfers.remove(hash, transfer)
        runCatching { transfer.file.close() }
        if (live) fileStore.tempPath(hash).delete()
    }
}
