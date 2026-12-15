package io.uaena.cliplink.clipboard

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.uaena.cliplink.core.B64
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.core.ContentPrint
import io.uaena.cliplink.net.FilePayload
import io.uaena.cliplink.share.isShareableUri
import io.uaena.cliplink.store.FileNames
import io.uaena.cliplink.store.FileStore
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONObject

/** Something captured locally, on its way to becoming a signed entry. */
sealed interface Capture {
    data class Text(val text: String) : Capture
    data class Image(val pngBytes: ByteArray) : Capture {
        override fun equals(other: Any?) = this === other
        override fun hashCode() = System.identityHashCode(this)
    }

    /** A copied file, already in the FileStore under [hash]. */
    data class Payload(val fileName: String, val hash: String, val size: Long) : Capture

    /** A clip this app put there itself - already synced, so nothing to send. */
    data object Ours : Capture
}

/**
 * The system clipboard, in both directions.
 *
 * READING IS FOREGROUND-ONLY. Since Android 10 an app may only read the
 * clipboard while it holds focus or is the default IME - there is no
 * background watcher on this platform, and `addPrimaryClipChangedListener`
 * simply doesn't fire for other apps' copies. That is a platform constraint,
 * not a missing feature: the Windows daemon's silent background capture has
 * no Android equivalent. The app therefore offers two honest paths instead -
 * capture on foreground/paste, and a share-sheet target (see
 * ShareReceiverActivity) for pushing from any other app.
 *
 * WRITING is unrestricted, so received items land on the clipboard normally.
 */
class ClipboardBridge(private val context: Context, private val fileStore: FileStore) {

    private val manager =
        context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

    private val prefs = context.applicationContext
        .getSharedPreferences("cliplink_clipboard", Context.MODE_PRIVATE)

    /**
     * The prints (see [ContentPrint]) of what this device believes is on the
     * clipboard because of ClipLink: the last thing it wrote there, or the
     * last copy it captured and classified. The LastWrite record of
     * design/sync-dedupe-spec.md. Without it, applying a received entry
     * immediately looks like a fresh local copy and gets broadcast straight
     * back to the peer that sent it.
     *
     * Written only once the clipboard write has succeeded: set before it, as
     * the single hash this replaced was, a write that failed (a text too big
     * for a Binder transaction, a full disk) left the record naming what never
     * got there - and the user's earlier copy, still on the clipboard, synced
     * again as a duplicate on the next open.
     *
     * Persisted, because the clipboard outlives this process: after the OS
     * kills the app, the capture on the next launch would otherwise take the
     * item it last sent - one the user may have deleted from the history
     * since - for a fresh copy, and sync it all over again. An older build's
     * single hash is read as an `x:` print until the first write replaces it.
     */
    @Volatile
    var lastWrite: Set<String> = loadLastWrite()
        private set

    /**
     * Counts the changes of the clipboard this app knows of: its own writes,
     * the received items it has queued to go there (see [noteIncoming]), and
     * the local copies it captured: a file armed to go on the clipboard once
     * its bytes arrive is not put there if this moved meanwhile (see
     * SyncManager's pending files) - something newer is there by then.
     * Android has no system counter an app may read, so this stands in for
     * one. Memory only.
     */
    private val generationCounter = AtomicLong()
    val generation: Long get() = generationCounter.get()

    private fun loadLastWrite(): Set<String> {
        prefs.getString(LAST_WRITE_KEY, null)?.let { json ->
            val stored = runCatching {
                val array = JSONObject(json).getJSONArray("prints")
                (0 until array.length()).mapNotNullTo(LinkedHashSet()) { array.optString(it).takeIf(String::isNotEmpty) }
            }.getOrNull()
            if (stored != null) return stored
        }
        // Migration: the single hash builds before this one kept, as a legacy print.
        return prefs.getString(LAST_HASH_KEY, null)?.takeIf { it.isNotEmpty() }?.let { setOf(ContentPrint.legacy(it)) }
            ?: emptySet()
    }

    private fun rememberWrite(prints: Set<String>) {
        lastWrite = prints
        val json = JSONObject().put("prints", JSONArray(prints.toList())).toString()
        prefs.edit().putString(LAST_WRITE_KEY, json).remove(LAST_HASH_KEY).apply()
    }

    /**
     * Records what a capture was classified as: [prints] are on the clipboard,
     * and everyone has them now (or had them already). A copy that went out
     * ([sent]) counts as a change of the clipboard - see [generation] - and
     * so does one found already synced that is not what this app last knew
     * was there (the newest entry copied again, say). The same clip found
     * again on the next open changed nothing: counted, it would keep a file
     * armed meanwhile off the clipboard for no reason.
     */
    fun noteCaptured(prints: Set<String>, sent: Boolean) {
        if (sent || !ContentPrint.matches(lastWrite, prints)) generationCounter.incrementAndGet()
        rememberWrite(prints)
    }

    /**
     * A received item is on its way to the clipboard (see ClipLinkEngine's
     * apply queue): counted now, in the order it arrived, not once the queue
     * gets to it. A file armed after it is newer, and an earlier item's write
     * landing meanwhile must not make it look stale. Its [apply] is then told
     * not to count it again.
     */
    fun noteIncoming() {
        generationCounter.incrementAndGet()
    }

    /**
     * Whether the clipboard still holds a clip this app wrote - a received
     * item it applied, or one copied from the history or the app's own
     * screens: they are all labelled [CLIP_LABEL]. Told without reading the
     * content, so it costs no "pasted from your clipboard" notice either.
     */
    fun holdsOwnWrite(): Boolean = try {
        manager.primaryClipDescription?.label?.toString() == CLIP_LABEL
    } catch (e: SecurityException) {
        false
    }

    /**
     * Puts [text] on the clipboard as this app's own clip: a device id copied
     * from a screen, a selection copied out of an item. Labelled and recorded
     * like an applied item, so it is never captured and synced back as a new
     * one. False when the clipboard refused it.
     */
    fun copyText(text: String): Boolean = try {
        manager.setPrimaryClip(ClipData.newPlainText(CLIP_LABEL, text))
        generationCounter.incrementAndGet()
        rememberWrite(setOf(ContentPrint.text(text)))
        true
    } catch (e: Exception) {
        false
    }

    /**
     * Null when the clipboard is empty, unreadable (backgrounded), or holds
     * nothing we handle. [known] says whether content is already synced, by
     * its prints and raw hashes (see [ContentPrint.matches]): a file or image
     * clip that has not changed since it was last read is recognised by it
     * without being read again, and comes back as [Capture.Ours]. Whether a
     * clip this app wrote should be read at all is the caller's to decide
     * first (see [holdsOwnWrite]).
     */
    fun capture(known: (prints: Set<String>, rawHashes: Set<String>) -> Boolean = { _, _ -> false }): Capture? {
        val description = try {
            manager.primaryClipDescription
        } catch (e: SecurityException) {
            null
        }

        val clip = try {
            manager.primaryClip
        } catch (e: SecurityException) {
            null
        } ?: return null
        if (clip.itemCount == 0) return null
        val item = clip.getItemAt(0)

        // URI first: a copied image or file also carries a coerced text
        // label, and taking the text would sync the label instead of the
        // thing the user actually copied.
        item.uri?.let { uri ->
            // The same clip as last time: another app's file left on the
            // clipboard is still there on every resume, and reading it means
            // streaming all of it into the store and hashing it, only for the
            // engine to find it already synced afterwards (see [lastWrite]) - so
            // it is recognised first, by what is cheap to compare.
            val identity = clipIdentity(uri, description)
            unchangedUriClip(identity, known)?.let { return it }
            readUri(uri)?.let {
                rememberUriClip(identity, it)
                return it
            }
            // Not one readUri reads. coerceToText would read a content URI's
            // stream whole instead, however big it is - so only the item's
            // own text, if it has any. Any other scheme it merely spells out.
            if (uri.scheme == ContentResolver.SCHEME_CONTENT) {
                return item.text?.toString()?.takeIf { it.isNotEmpty() }?.let { Capture.Text(it) }
            }
        }

        val text = item.coerceToText(context)?.toString()
        if (!text.isNullOrEmpty()) return Capture.Text(text)
        return null
    }

    /**
     * A copied file or image - only ever another app's `content://` URI, by
     * the share sheet's rule (see [isShareableUri]): a `file://` one opens
     * with this app's own permissions, and whatever put
     * `file:///data/user/0/io.uaena.cliplink/shared_prefs/...` on the
     * clipboard would get this app's private files synced out.
     *
     * Never read whole: streamed into the FileStore, however big it is. Only an image small enough to travel inline is held in memory,
     * to become a PNG; a bigger one, or one that doesn't decode - an empty
     * file, an SVG - goes as the file it is. Every miss is null rather than a
     * crash: the on-open capture would otherwise crash the app on every open
     * for as long as that clip stayed on the clipboard.
     */
    private fun readUri(uri: Uri): Capture? {
        if (!isShareableUri(uri.scheme, uri.authority, fileProviderAuthority(context))) return null
        val resolver = context.contentResolver
        return try {
            val mime = resolver.getType(uri) ?: ""
            if (mime.startsWith("image/")) inlineImage(uri)?.let { return it }
            resolver.openInputStream(uri)?.use { store(uri, it) }
        } catch (e: Exception) {
            null
        } catch (e: OutOfMemoryError) {
            null
        }
    }

    /**
     * The PNG of a copied image small enough to travel inline, else null - and
     * then the image goes as the file it is. Null, rather than a failure, for
     * an image that is too big in bytes (judged by its declared size first, so
     * a huge one isn't read twice), too wide, not decodable, or that there is
     * no memory to decode: all four are files.
     */
    private fun inlineImage(uri: Uri): Capture.Image? = try {
        val declared = declaredSize(uri)
        if (declared > MAX_INLINE_IMAGE_BYTES) {
            null
        } else {
            context.contentResolver.openInputStream(uri)?.use { input ->
                val head = input.readAtMost(MAX_INLINE_IMAGE_BYTES + 1)
                if (head.size > MAX_INLINE_IMAGE_BYTES) null else toPng(head)?.let { Capture.Image(it) }
            }
        }
    } catch (e: Exception) {
        null
    } catch (e: OutOfMemoryError) {
        null
    }

    /** What the provider says the content is long, or -1 when it doesn't say. */
    private fun declaredSize(uri: Uri): Long = try {
        context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
    } catch (e: Exception) {
        -1L
    }

    // ---- recognising a clip that hasn't changed ---------------------------

    /**
     * What identifies a clip without reading it: its URI and when it was put
     * there. The timestamp is what tells "the same URI copied again" - which
     * may be a different file behind the same address - from the clip that
     * never moved.
     */
    private fun clipIdentity(uri: Uri, description: ClipDescription?): String =
        "$uri|${description?.timestamp ?: 0L}"

    /**
     * [Capture.Ours] - already synced - when [identity] is the clip captured
     * last time AND [known] still counts what it produced as synced: the
     * engine records a capture in [lastWrite] only once it has classified
     * it, so a capture it gave up on (still starting, say) is not recognised,
     * and a second tap tries again. Null when it has to be read. The memo
     * holds the raw hash, of a file or of a PNG: both prints are asked about,
     * as the same bytes are the same content either way.
     */
    private fun unchangedUriClip(identity: String, known: (Set<String>, Set<String>) -> Boolean): Capture? {
        val hash = prefs.getString(URI_CLIP_HASH_KEY, null)?.lowercase() ?: return null
        if (prefs.getString(URI_CLIP_KEY, null) != identity) return null
        return if (known(setOf("f:$hash", "i:$hash"), setOf(hash))) Capture.Ours else null
    }

    private fun rememberUriClip(identity: String, capture: Capture) {
        val hash = when (capture) {
            is Capture.Payload -> capture.hash
            is Capture.Image -> FileStore.hashOf(capture.pngBytes)
            else -> return
        }
        // Persisted: the clipboard outlives this process, and without it the
        // first resume after every restart read the same file in again.
        prefs.edit().putString(URI_CLIP_KEY, identity).putString(URI_CLIP_HASH_KEY, hash).apply()
    }

    private fun store(uri: Uri, input: InputStream): Capture {
        val name = displayName(uri)
        val stored = fileStore.importStream(input) ?: throw IOException("couldn't store $name")
        return Capture.Payload(name, stored.hash, stored.size)
    }

    /** Up to [limit] bytes - fewer only at the end of the stream. */
    private fun InputStream.readAtMost(limit: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        while (out.size() < limit) {
            val read = read(buffer, 0, minOf(buffer.size, limit - out.size()))
            if (read < 0) break
            out.write(buffer, 0, read)
        }
        return out.toByteArray()
    }

    /**
     * The provider's name for [uri], made safe (see [FileNames.safe]) - it is
     * another app's claim, and it goes on the wire as the FileName.
     */
    private fun displayName(uri: Uri): String {
        runCatching {
            context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst()) {
                    cursor.getString(index)?.takeIf { it.isNotEmpty() }?.let { return FileNames.safe(it, "file") }
                }
            }
        }
        return FileNames.safe(uri.lastPathSegment, "file")
    }

    /**
     * Re-encodes to PNG. The other two platforms exchange images as base64
     * PNG regardless of what was copied, so a JPEG straight off the clipboard
     * would arrive as bytes the receiver labels PNG and can still decode - but
     * would then re-hash differently on every hop. Normalising here keeps the
     * echo-suppression hash stable across devices. Null when [bytes] don't
     * decode as an image at all, or make one too big to travel inline: over
     * [MAX_INLINE_IMAGE_EDGE] on a side - measured before anything is
     * decoded, as iOS limits it - or a PNG over [MAX_INLINE_IMAGE_BYTES]. Also
     * null when there is no memory for it (a 4096 px square is 64 MB decoded,
     * and the PNG is built beside it): the image then goes as a file instead
     * of the process going down.
     */
    private fun toPng(bytes: ByteArray): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        if (maxOf(bounds.outWidth, bounds.outHeight) > MAX_INLINE_IMAGE_EDGE) return null
        val bitmap = try {
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        } catch (e: OutOfMemoryError) {
            null
        } ?: return null
        try {
            val out = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) return null
            return out.toByteArray().takeIf { it.size <= MAX_INLINE_IMAGE_BYTES }
        } catch (e: OutOfMemoryError) {
            return null
        } finally {
            // Freed as soon as the PNG exists, not whenever the GC gets to it.
            bitmap.recycle()
        }
    }

    /**
     * Writes a received entry onto the system clipboard - or one from the
     * history, for a card's Copy. [lastWrite] names it only once the write
     * has succeeded; after a failure it stays as it was, naming what really
     * is on the clipboard as far as this app knows. BLOCKING: a file is
     * copied to a human-named file first (see [contentUriFor]). [counted]:
     * [noteIncoming] counted this write already, when it was queued.
     */
    fun apply(entry: ClipboardEntry, counted: Boolean = false): Boolean = applyAll(listOf(entry), counted)

    /**
     * Writes several received entries - a group copied together on another
     * device - onto the clipboard in ONE write, in the order given: one clip
     * with an item per entry (a text's text, a picture's or file's URI), so a
     * paste target that takes several gets every one, not only the last. A
     * member that can't be put there (an evicted blob, a bad picture) is left
     * out; false when none could, and the clipboard keeps what it had. Same
     * rules as [apply] otherwise.
     */
    fun applyAll(entries: List<ClipboardEntry>, counted: Boolean = false): Boolean {
        return try {
            val parts = entries.mapNotNull(::clipPartOf)
            if (parts.isEmpty()) return false
            val clip = ClipData(ClipDescription(CLIP_LABEL, parts.map { it.mimeType }.distinct().toTypedArray()), parts[0].item)
            parts.drop(1).forEach { clip.addItem(it.item) }
            manager.setPrimaryClip(clip)
            if (!counted) generationCounter.incrementAndGet()
            rememberWrite(parts.mapTo(LinkedHashSet()) { it.print })
            true
        } catch (e: Exception) {
            false
        } catch (e: OutOfMemoryError) {
            false // an image's base64 and bytes at once, for one
        }
    }

    /** One entry as a clip item: the item, its MIME type, and the print [lastWrite] records it by. */
    private class ClipPart(val item: ClipData.Item, val mimeType: String, val print: String)

    /** [entry] made ready for the clipboard, or null when it can't go there. BLOCKING, and it can throw. */
    private fun clipPartOf(entry: ClipboardEntry): ClipPart? = when (entry.type) {
        ClipboardEntry.TYPE_TEXT ->
            ClipPart(ClipData.Item(entry.content), ClipDescription.MIMETYPE_TEXT_PLAIN, ContentPrint.text(entry.content))

        ClipboardEntry.TYPE_IMAGE -> B64.decodeOrNull(entry.content)?.let { bytes ->
            val hash = FileStore.hashOf(bytes)
            // Images travel inline in the entry, but the clipboard
            // needs a URI - so the bytes get parked in the blob cache
            // purely to have something FileProvider can hand out.
            if (!fileStore.exists(hash)) fileStore.write(hash, bytes)
            ClipPart(ClipData.Item(contentUriFor(fileStore.path(hash), "$hash.png")), "image/png", ContentPrint.image(bytes))
        }

        ClipboardEntry.TYPE_FILE -> FilePayload.parse(entry.content)
            ?.takeIf { fileStore.exists(it.fileHash) }
            ?.let { payload ->
                ClipPart(
                    ClipData.Item(contentUriFor(fileStore.path(payload.fileHash), payload.fileName)),
                    guessMimeType(payload.fileName),
                    ContentPrint.file(payload.fileHash) ?: return@let null,
                )
            }

        else -> null
    }

    /**
     * Copies the blob to a human-named file first. A blob is stored under its
     * hash, and handing another app `a3f9…` as a filename is useless in a
     * share sheet or a Downloads folder.
     *
     * [displayName] is usually a peer's FileName, so it is only ever used
     * through [FileNames.safe]: a received ".." or "../../shared_prefs/x"
     * must name a file inside sharedDir, never sharedDir or its parents.
     *
     * One copy per blob (see [sharedCopyOf]); the length check only repairs a
     * copy that was cut short.
     *
     * BLOCKING, and it can fail: a blob can be many gigabytes, the disk can be
     * full, the blob can have been evicted meanwhile, and FileProvider throws
     * for a path it doesn't cover. Never call it on the main thread, and
     * expect an IOException or IllegalArgumentException (see [prepareShare]).
     */
    fun contentUriFor(sourceFile: File, displayName: String): Uri {
        val target = sharedCopyOf(fileStore.sharedDir, sourceFile, displayName)
        target.parentFile?.apply {
            if (isFile) delete() // an older build's copy, named like a hash
            mkdirs()
        }
        if (!target.exists() || target.length() != sourceFile.length()) {
            placeCopy(sourceFile, target)
        }
        // The folder's age is what [pruneSharedCopies] goes by: stamped on every
        // use, so a copy made long ago and handed out again now isn't pruned.
        target.parentFile?.setLastModified(System.currentTimeMillis())
        return FileProvider.getUriForFile(context, fileProviderAuthority(context), target)
    }

    /**
     * What a share of one history item hands to the share sheet - see
     * [prepareShare].
     */
    sealed interface SharePayload {
        data class Text(val text: String) : SharePayload
        data class Stream(val uri: Uri, val mimeType: String) : SharePayload

        /** Nothing to share; [message] says why, for a toast. */
        data class Unavailable(val message: String) : SharePayload
    }

    /**
     * Gets one history item ready for the share sheet. BLOCKING - for the IO
     * dispatcher: a file is copied into [FileStore.sharedDir] under its own
     * name (any size, hence the dispatcher), an image is decoded from
     * its base64 and parked in the store.
     *
     * NEVER THROWS. Sharing was unguarded while Copy never was: a full disk, a
     * blob evicted a moment ago, FileProvider rejecting a path or no memory for
     * a big image crashed the app. Each is an [SharePayload.Unavailable] with
     * a message instead. A text too long for an Intent extra (a ~1 MB Binder
     * limit shared by everything in flight - half a million characters threw
     * TransactionTooLargeException, wrapped as a RuntimeException) is shared
     * as a .txt file; nothing is cut off.
     */
    fun prepareShare(entry: ClipboardEntry): SharePayload = try {
        pruneSharedCopies()
        when (entry.type) {
            ClipboardEntry.TYPE_TEXT -> shareText(entry.content)

            ClipboardEntry.TYPE_IMAGE -> {
                val bytes = B64.decodeOrNull(entry.content)
                if (bytes == null) {
                    SharePayload.Unavailable("Couldn't read that image.")
                } else {
                    val hash = FileStore.hashOf(bytes)
                    if (!fileStore.exists(hash)) fileStore.write(hash, bytes)
                    SharePayload.Stream(contentUriFor(fileStore.path(hash), "$hash.png"), "image/png")
                }
            }

            ClipboardEntry.TYPE_FILE -> {
                val payload = FilePayload.parse(entry.content)
                when {
                    payload == null -> SharePayload.Unavailable("Couldn't read that file's details.")
                    !fileStore.exists(payload.fileHash) ->
                        SharePayload.Unavailable("That file hasn't finished transferring yet.")

                    else -> SharePayload.Stream(
                        contentUriFor(fileStore.path(payload.fileHash), payload.fileName),
                        guessMimeType(payload.fileName),
                    )
                }
            }

            else -> SharePayload.Unavailable("That kind of item can't be shared.")
        }
    } catch (e: OutOfMemoryError) {
        SharePayload.Unavailable("Not enough memory to share that item.")
    } catch (e: IOException) {
        SharePayload.Unavailable("Couldn't get that ready to share - is the phone's storage full?")
    } catch (e: Exception) {
        SharePayload.Unavailable("Couldn't get that ready to share.")
    }

    private fun shareText(text: String): SharePayload {
        if (text.length <= MAX_SHARE_TEXT_CHARS) return SharePayload.Text(text)
        val bytes = text.toByteArray(Charsets.UTF_8)
        val blob = fileStore.sharedDir.resolve(FileStore.hashOf(bytes)).apply { mkdirs() }
        val target = File(blob, "ClipLink text.txt")
        if (!target.exists() || target.length() != bytes.size.toLong()) {
            val temp = File.createTempFile("text_", ".part", blob)
            try {
                temp.writeBytes(bytes)
                target.delete()
                if (!temp.renameTo(target)) throw IOException("couldn't place the text file")
            } finally {
                temp.delete()
            }
        }
        blob.setLastModified(System.currentTimeMillis())
        return SharePayload.Stream(
            FileProvider.getUriForFile(context, fileProviderAuthority(context), target),
            "text/plain",
        )
    }

    /**
     * Deletes the human-named copies in [FileStore.sharedDir] that haven't
     * been handed out for a day. They were never deleted: each doubles a
     * blob's storage for good. A day is long enough for any app that was
     * given one to have read it; the clip this app put on the clipboard last
     * is spared, as it may be pasted much later. Blocking; never throws.
     */
    fun pruneSharedCopies(): Int = try {
        // A copy's folder is named by its blob's hash, which a print carries after its prefix.
        val keep = lastWrite.map { it.substringAfter(':') }
        pruneSharedDir(fileStore.sharedDir, System.currentTimeMillis(), SHARED_COPY_MAX_AGE_MS, keep)
    } catch (e: Exception) {
        0
    }

    companion object {
        /** What every clip this app writes is labelled - see [capture]. */
        const val CLIP_LABEL = "ClipLink"

        /** Where earlier builds kept their single hash - read once, for [lastWrite], and removed by its first write. */
        private const val LAST_HASH_KEY = "last_known_hash"

        /** [lastWrite], as `{"prints":[...]}`. */
        private const val LAST_WRITE_KEY = "last_write"

        /** The last foreign file/image clip captured (see [capture]), and the hash it produced. */
        private const val URI_CLIP_KEY = "last_uri_clip"
        private const val URI_CLIP_HASH_KEY = "last_uri_clip_hash"

        /**
         * The longest text put in an Intent extra when sharing. UTF-16 on the
         * wire, inside a Binder transaction whose ~1 MB budget everything in
         * flight shares - and the share sheet carries the intent twice.
         */
        internal const val MAX_SHARE_TEXT_CHARS = 50_000

        /** How long a human-named copy in the share folder is kept after it was last handed out. */
        internal const val SHARED_COPY_MAX_AGE_MS = 24L * 60 * 60 * 1000

        /**
         * The most a copied image may be to travel inline as a PNG, before and
         * after: 6 MB, which is 8 MB once base64-encoded - and that is encoded
         * again with the signature and the encryption around it, so the
         * sender holds several copies at once (it used to be iOS's 24 MB:
         * ~100 MB of buffers on a phone). A bigger image goes as the file it
         * is, which is streamed rather than held.
         */
        internal const val MAX_INLINE_IMAGE_BYTES = 6 * 1024 * 1024

        /** The longest side a copied image may have to be decoded and travel inline - iOS's limit. */
        private const val MAX_INLINE_IMAGE_EDGE = 4096

        /** The FileProvider's authority, as the manifest declares it: `${applicationId}.files`. */
        fun fileProviderAuthority(context: Context): String = "${context.packageName}.files"

        fun guessMimeType(fileName: String): String = when (fileName.substringAfterLast('.', "").lowercase()) {
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "gif" -> "image/gif"
            "webp" -> "image/webp"
            "pdf" -> "application/pdf"
            "txt", "md", "log" -> "text/plain"
            "json" -> "application/json"
            "zip" -> "application/zip"
            "mp4" -> "video/mp4"
            "mp3" -> "audio/mpeg"
            else -> "application/octet-stream"
        }
    }
}

/**
 * Where [blob]'s human-named copy goes: `<sharedDir>/<its hash>/<safe name>`.
 * A folder per blob, so a later file with the same name - and maybe the same
 * length - gets a copy of its own rather than the earlier file's bytes.
 */
internal fun sharedCopyOf(sharedDir: File, blob: File, displayName: String): File =
    File(File(sharedDir, blob.name), FileNames.safe(displayName, "file"))

/**
 * Copies [source] to [target], never leaving a half-written [target] behind:
 * the copy is made beside it and renamed into place, so a disk that fills up
 * half way, or a process killed meanwhile, leaves nothing a share could hand
 * out. Throws IOException on a full disk or a vanished source. (A hard link
 * would save the copy, but this app's sandbox refused one when tried on an
 * emulator, so it isn't relied on.)
 */
internal fun placeCopy(source: File, target: File) {
    target.delete() // a copy that was cut short by an older build
    val temp = File.createTempFile("copy_", ".part", target.parentFile)
    try {
        source.inputStream().use { input -> temp.outputStream().use { output -> input.copyTo(output) } }
        if (!temp.renameTo(target)) throw IOException("couldn't place ${target.name}")
    } finally {
        temp.delete() // a no-op once renamed
    }
}

/**
 * Deletes what is directly under [sharedDir] - a folder per blob, or a stray
 * file - that was last modified [maxAgeMs] or more before [now], except the
 * ones named in [keep], in either case (a folder is named as its blob is, and
 * a hash may be spelt either way). Returns how many went.
 */
internal fun pruneSharedDir(sharedDir: File, now: Long, maxAgeMs: Long, keep: Collection<String>): Int {
    val entries = sharedDir.listFiles() ?: return 0
    val kept = keep.mapTo(HashSet()) { it.lowercase() }
    return entries.count { entry ->
        entry.name.lowercase() !in kept && now - entry.lastModified() >= maxAgeMs && entry.deleteRecursively()
    }
}
