package io.uaena.cliplink

import io.uaena.cliplink.net.AckWindow
import io.uaena.cliplink.net.FileAckMessage
import io.uaena.cliplink.net.FileChunkMessage
import io.uaena.cliplink.net.HandshakeMessage
import io.uaena.cliplink.net.Limits
import io.uaena.cliplink.net.Protocol
import io.uaena.cliplink.net.SyncManager
import io.uaena.cliplink.store.FileStore
import io.uaena.cliplink.store.HistoryStore
import io.uaena.cliplink.store.TrustCheck
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.net.FilePayload
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList

/**
 * file-ack flow control (docs/protocol.md "Flow control"): `Caps` in the handshake, an ack for every chunk
 * received when both sides named it, and a sender that keeps at most 8 chunks unacknowledged and gives a
 * stream up when no ack comes.
 */
class FileAckTest {

    @get:Rule
    val temp = TemporaryFolder()

    private lateinit var scope: CoroutineScope
    private lateinit var files: FileStore
    private lateinit var history: HistoryStore
    private lateinit var sync: SyncManager
    private val log = CopyOnWriteArrayList<String>()

    @Before
    fun setUp() {
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        files = FileStore(temp.newFolder("blobs"), temp.newFolder("shared"))
        history = HistoryStore(File(temp.root, "history.jsonl"), null, files, { false }, { })
        sync = newSync()
    }

    private fun newSync(freeBytes: () -> Long = { Long.MAX_VALUE }) = SyncManager(
        scope, history, TrustCheck { true }, files, { it },
        fileAckTimeoutMs = ACK_TIMEOUT_MS, codec = JvmBase64, freeBytes = freeBytes,
    ).also { it.onLog = { line -> log.add(line) } }

    @After
    fun tearDown() {
        scope.cancel()
    }

    private fun pacedLink() = V2Link("PEER", peerCaps = CURRENT_CAPS + Protocol.CAP_FILE_ACK).also(sync::registerConnection)

    private fun V2Link.chunks(): List<FileChunkMessage> =
        sentOfType(Protocol.TYPE_FILE_CHUNK).map { FileChunkMessage.parse(Wire.payload(it))!! }

    private fun V2Link.acks(): List<FileAckMessage> =
        sentOfType(Protocol.TYPE_FILE_ACK).map { FileAckMessage.parse(Wire.payload(it))!! }

    private fun ack(hash: String, index: Int) =
        Protocol.envelope(Protocol.TYPE_FILE_ACK, FileAckMessage(hash, index).toJson())

    /** A file of [chunks] whole chunks in the store; its hash. */
    private fun storedFile(chunks: Int): String {
        val bytes = ByteArray(chunks * SyncManager.CHUNK_SIZE) { (it % 251).toByte() }
        val hash = FileStore.hashOf(bytes)
        files.write(hash, bytes)
        return hash
    }

    // ---- the handshake ---------------------------------------------------------------------

    @Test
    fun `the handshake names file-ack, and a peer's caps are read as a set of text names`() {
        val mine = HandshakeMessage("e", "i", "s", null, caps = Protocol.CAPS.toSet())
        assertEquals(
            listOf("file-ack", "history-100", "big-files"),
            JSONObject(mine.toJson()).getJSONArray("Caps").let { a -> (0 until a.length()).map(a::getString) },
        )
        assertEquals(setOf("file-ack", "history-100", "big-files"), HandshakeMessage.parse(mine.toJson())!!.caps)

        val theirs = """{"EphemeralPublicKey":"e","IdentityPublicKey":"i","Signature":"s","Caps":["file-ack",7,null,"later"]}"""
        assertEquals(setOf("file-ack", "later"), HandshakeMessage.parse(theirs)!!.caps)
        // Missing, null or not a list: none, as from an older build.
        assertTrue(HandshakeMessage.parse("""{"EphemeralPublicKey":"e","IdentityPublicKey":"i","Signature":"s"}""")!!.caps.isEmpty())
        assertTrue(HandshakeMessage.parse("""{"EphemeralPublicKey":"e","IdentityPublicKey":"i","Signature":"s","Caps":"file-ack"}""")!!.caps.isEmpty())
        // Compared exactly.
        assertFalse(V2Link("P", peerCaps = setOf("File-Ack")).fileAck)
        assertTrue(V2Link("P", peerCaps = setOf("file-ack")).fileAck)
        assertFalse(V2Link("P").fileAck)
    }

    @Test
    fun `an ack is read only with a valid hash and a whole index`() {
        val hash = "ab".repeat(32)
        assertEquals(FileAckMessage(hash, 7), FileAckMessage.parse("""{"FileHash":"$hash","ChunkIndex":7}"""))
        assertNull(FileAckMessage.parse("""{"FileHash":"nope","ChunkIndex":7}"""))
        assertNull(FileAckMessage.parse("""{"FileHash":"$hash","ChunkIndex":"7"}"""))
        assertNull(FileAckMessage.parse("""{"FileHash":"$hash","ChunkIndex":1.5}"""))
        assertNull(FileAckMessage.parse("""{"FileHash":"$hash"}"""))
    }

    // ---- the receiver ----------------------------------------------------------------------

    @Test
    fun `every chunk received from a paced sender is acked, written or ignored, with the hash as it came`() {
        val peer = pacedLink()
        val data = ByteArray(1000) { it.toByte() }
        val hash = FileStore.hashOf(data + data).uppercase()
        val chunk0 = FileChunkMessage(hash, 0, false, JvmBase64.encode(data))
        val chunk1 = FileChunkMessage(hash, 1, true, JvmBase64.encode(data))
        // A stream whose start this device never saw: ignored, and still acked.
        val stray = FileChunkMessage("cd".repeat(32), 5, false, JvmBase64.encode(data))
        runBlocking {
            peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, chunk0.toJson()))
            peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, stray.toJson()))
            peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, chunk1.toJson()))
        }
        eventually("three acks") { peer.acks().size == 3 }
        Thread.sleep(100)
        assertEquals(listOf(FileAckMessage(hash, 0), FileAckMessage("cd".repeat(32), 5), FileAckMessage(hash, 1)), peer.acks())
        eventually("stored") { files.exists(hash) }
    }

    @Test
    fun `a sender that did not name file-ack is never sent an ack`() {
        val peer = V2Link("PEER").also(sync::registerConnection)
        val data = ByteArray(10) { 1 }
        val chunk = FileChunkMessage(FileStore.hashOf(data), 0, true, JvmBase64.encode(data))
        runBlocking { peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, chunk.toJson())) }
        eventually("stored") { files.exists(chunk.fileHash) }
        Thread.sleep(100)
        assertTrue(peer.acks().isEmpty())
    }

    @Test
    fun `acks never hold up the handling of chunks while this device's own writes wait`() {
        val peer = pacedLink()
        val data = ByteArray(1000) { it.toByte() }
        val parts = 6
        val hash = FileStore.hashOf((0 until parts).fold(ByteArray(0)) { all, _ -> all + data })
        peer.holdSends = true
        runBlocking {
            // More chunks than the inbox holds: a handler stuck on writing an ack would stop the reading.
            withTimeout(3_000) {
                for (i in 0 until parts) {
                    peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, FileChunkMessage(hash, i, i == parts - 1, JvmBase64.encode(data)).toJson()))
                }
            }
        }
        eventually("stored while nothing could be written") { files.exists(hash) }
        assertTrue(peer.acks().isEmpty())
        peer.holdSends = false
        eventually("every ack, in order") { peer.acks().size == parts }
        assertEquals((0 until parts).toList(), peer.acks().map { it.chunkIndex })
    }

    @Test
    fun `a stream refused for want of room is acked through and not asked for again`() {
        sync = newSync(freeBytes = { 0L })
        val peer = pacedLink()
        val data = ByteArray(1000) { 3 }
        val hash = FileStore.hashOf(data + data)
        Thread.sleep(100) // the connect's own request for missing files is behind us
        val entry = ClipboardEntry(FilePayload("a.bin", hash, 2000).toJson(), ClipboardEntry.TYPE_FILE, "PEER", "2026-09-26T10:00:01.0000001Z", "sig")
        assertTrue(history.add(entry))
        val requestsBefore = peer.sentOfType(Protocol.TYPE_FILE_REQUEST).size
        runBlocking {
            peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, FileChunkMessage(hash, 0, false, JvmBase64.encode(data)).toJson()))
            peer.deliver(Protocol.envelope(Protocol.TYPE_FILE_CHUNK, FileChunkMessage(hash, 1, true, JvmBase64.encode(data)).toJson()))
        }
        eventually("both acked") { peer.acks().size == 2 }
        Thread.sleep(200)
        assertEquals(requestsBefore, peer.sentOfType(Protocol.TYPE_FILE_REQUEST).size)
        assertFalse(files.exists(hash))
        assertEquals(1, log.count { it.contains("not enough free space") })
    }

    // ---- the sender ------------------------------------------------------------------------

    @Test
    fun `a paced stream keeps at most 8 chunks unacknowledged and goes on as acks come`() {
        val hash = storedFile(12)
        val peer = pacedLink()
        val job = scope.launch { sync.streamFileToPeer(peer, files.path(hash), hash) }

        eventually("the first window") { peer.chunks().size == Limits.FILE_ACK_WINDOW }
        Thread.sleep(100)
        assertEquals(Limits.FILE_ACK_WINDOW, peer.chunks().size)

        // An ack counts for every chunk up to it: 0..2 done, so three more may go.
        runBlocking { peer.deliver(ack(hash, 2)) }
        eventually("three more") { peer.chunks().size == 11 }
        Thread.sleep(100)
        assertEquals(11, peer.chunks().size)

        // An ack for a chunk not sent yet changes nothing; an older one neither.
        runBlocking {
            peer.deliver(ack(hash, 11))
            peer.deliver(ack(hash, 1))
        }
        Thread.sleep(100)
        assertEquals(11, peer.chunks().size)

        // Hash in the other spelling: the same stream.
        runBlocking { peer.deliver(ack(hash.uppercase(), 3)) }
        eventually("all twelve") { peer.chunks().size == 12 }
        assertEquals((0 until 12).toList(), peer.chunks().map { it.chunkIndex })
        assertTrue(peer.chunks().last().isLast)

        // Still the stream's until everything is acknowledged.
        assertFalse(job.isCompleted)
        runBlocking { peer.deliver(ack(hash, 11)) }
        eventually("done") { job.isCompleted }
    }

    @Test
    fun `a paced stream with no ack for the timeout is given up, and the file may be sent again`() {
        val hash = storedFile(12)
        val peer = pacedLink()
        val started = System.currentTimeMillis()
        val job = scope.launch { sync.streamFileToPeer(peer, files.path(hash), hash) }
        eventually("given up") { job.isCompleted }
        // Let go when it is given up - not after waiting a second timeout for acks of a stream cut short.
        assertTrue(System.currentTimeMillis() - started < ACK_TIMEOUT_MS * 3 / 2)
        assertEquals(Limits.FILE_ACK_WINDOW, peer.chunks().size)
        assertTrue(log.any { it.contains("given up") })

        // A new stream starts again from chunk 0, with nothing unacknowledged.
        val again = scope.launch { sync.streamFileToPeer(peer, files.path(hash), hash) }
        eventually("a second window") { peer.chunks().size == 2 * Limits.FILE_ACK_WINDOW }
        assertEquals(0, peer.chunks()[Limits.FILE_ACK_WINDOW].chunkIndex)
        again.cancel()
    }

    @Test
    fun `an ack handled before the send of its chunk returns still counts, the last one included`() {
        val hash = storedFile(1)
        val peer = pacedLink()
        peer.afterSend = { message ->
            if (Wire.type(message) == Protocol.TYPE_FILE_CHUNK) {
                val chunk = FileChunkMessage.parse(Wire.payload(message))!!
                peer.deliver(ack(hash, chunk.chunkIndex))
                delay(200) // the ack is handled while the send has not returned yet
            }
        }
        val started = System.currentTimeMillis()
        val job = scope.launch { sync.streamFileToPeer(peer, files.path(hash), hash) }
        eventually("done") { job.isCompleted }
        assertTrue(System.currentTimeMillis() - started < ACK_TIMEOUT_MS * 3 / 4)
        assertTrue(log.none { it.contains("given up") })
    }

    @Test
    fun `a stream to an older peer is not paced`() {
        val hash = storedFile(12)
        val peer = V2Link("PEER").also(sync::registerConnection)
        runBlocking { sync.streamFileToPeer(peer, files.path(hash), hash) }
        assertEquals(12, peer.chunks().size)
        assertTrue(peer.acks().isEmpty())
    }

    // ---- the window on its own -------------------------------------------------------------

    @Test
    fun `the window counts the highest ack and waits for room`() = runBlocking {
        val window = AckWindow(window = 2, timeoutMs = 2_000)
        window.onSent(0)
        window.onSent(1)
        assertEquals(2, window.unacked)
        assertFalse(window.onAck(2)) // not sent
        assertTrue(window.onAck(0))
        assertFalse(window.onAck(0)) // not newer
        assertTrue(window.awaitRoom())
        window.onSent(2)
        val waiting = launch { assertTrue(window.awaitAll()) }
        assertTrue(window.onAck(2))
        waiting.join()
        assertEquals(0, window.unacked)
    }

    @Test
    fun `the window gives up after the timeout without an ack`() = runBlocking {
        val window = AckWindow(window = 1, timeoutMs = 50)
        window.onSent(0)
        assertFalse(window.awaitRoom())
    }

    companion object {
        private const val ACK_TIMEOUT_MS = 1_000L
    }
}
