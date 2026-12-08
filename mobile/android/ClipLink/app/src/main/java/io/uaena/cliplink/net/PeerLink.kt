package io.uaena.cliplink.net

import java.util.concurrent.atomic.AtomicLong

/**
 * What SyncManager needs from a connection: the live link to one peer, as
 * [PeerConnection] provides it. An interface so the message handling can be
 * tested with a fake - a real connection wants a socket and the Keystore.
 */
interface PeerLink {
    val peerDeviceId: String

    /** What the peer's handshake said it is called - null from builds that don't send one. */
    val peerName: String?

    val isClosed: Boolean

    /** The `Protocol` the peer's handshake said it speaks; 1 for a build that does not send one. */
    val peerProtocol: Int get() = 1

    /** What this link speaks: the lower of the two sides' versions, and never more than [Protocol.VERSION]. */
    val protocol: Int get() = minOf(Protocol.VERSION, peerProtocol)

    /** Whether the link speaks v2 (history_head with keys, history_request, delete) rather than the older head and batch. */
    val isV2: Boolean get() = protocol >= 2

    /** The `Caps` the peer's handshake named; none for a build that names none. */
    val peerCaps: Set<String> get() = emptySet()

    /**
     * Whether file streams on this link are paced by file_ack, both ways: this build always names it
     * (see [Protocol.CAPS]), so it is on exactly when the peer named it too.
     */
    val fileAck: Boolean get() = Protocol.CAP_FILE_ACK in peerCaps && Protocol.CAP_FILE_ACK in Protocol.CAPS

    /** Whether the peer keeps a 100-item history - see [Protocol.CAP_HISTORY_100]. */
    val history100: Boolean get() = Protocol.CAP_HISTORY_100 in peerCaps

    /** A v2 peer that keeps 25 items: its heads are cut to 25 keys, and to what is newer than it deleted. */
    val isLegacy25: Boolean get() = isV2 && !history100

    /** Whether the peer takes files over [LegacyPeers.MAX_FILE_BYTES] - see [Protocol.CAP_BIG_FILES]. */
    val bigFiles: Boolean get() = Protocol.CAP_BIG_FILES in peerCaps

    /** Whether a line has decrypted with the session key yet - see [PeerConnection.onSessionProven]. */
    val isSessionProven: Boolean

    /** Why the link ended, once it has: "IOException: Connection reset", "no data from the peer for 9s"... */
    val closeReason: String?

    /**
     * Called on the read loop for every decrypted message. It may suspend:
     * while it does, nothing more is read, so a handler that can't keep up
     * slows the peer down through TCP instead of piling messages up here.
     */
    var onMessage: (suspend (String) -> Unit)?

    /** Fires once, when the link ends for any reason. */
    var onDisconnected: (() -> Unit)?

    var onSessionProven: (() -> Unit)?

    /** Sends one message; throws if the link is dead. */
    suspend fun send(message: String)

    /** Starts reading and the heartbeat. */
    fun listen()

    /** Idempotent. [reason] is kept as [closeReason] if this is what ended the link. */
    fun close(reason: String = "closed locally")
}

/**
 * Whether a link has gone quiet, kept apart from the sockets so it is
 * testable with a fake clock.
 *
 * Silence is judged from the last time ANY bytes arrived, not the last
 * message handled: a peer streaming a big file is alive however long its
 * messages wait to be handled. And while the read loop is parked waiting for
 * the handler (see [PeerLink.onMessage]) it isn't reading at all, so silence
 * means nothing then - for a bounded while: [isDead]'s grace.
 */
internal class Liveness(private val clock: () -> Long = System::currentTimeMillis) {

    private val lastActivity = AtomicLong(clock())

    @Volatile
    private var blockedSince = 0L

    /** Bytes (or anything else proving the peer is there) just arrived. */
    fun heard() = lastActivity.set(clock())

    /** The read loop is about to wait for its handler. */
    fun readerBlocked() {
        blockedSince = clock()
    }

    /** The handler took the message: reading resumes, and silence is counted from now. */
    fun readerResumed() {
        blockedSince = 0L
        heard()
    }

    /** True when nothing has arrived for more than [timeoutMs] - not counting up to [graceMs] spent waiting on the handler. */
    fun isDead(timeoutMs: Long, graceMs: Long): Boolean {
        val now = clock()
        val blocked = blockedSince
        if (blocked != 0L && now - blocked <= graceMs) return false
        return now - lastActivity.get() > timeoutMs
    }
}
