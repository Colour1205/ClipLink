package io.uaena.cliplink.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.engine.SyncedItem

/**
 * A Synced card's content in list view, the HarmonyOS list card's layout
 * (syncedItemCard in its Index.ets): a fixed square tile on the left, then two
 * lines of content and the byline. Every kind of item gets the same shape, so
 * every row is the same height whatever it holds - a picture is the tile,
 * cropped to it, never the card's whole width as in the grid, where a tall
 * photo could fill the screen.
 *
 * [fileThumbnail]: an image file's picture, once its bytes are here (see
 * [rememberFileThumbnail]).
 */
@Composable
internal fun ListCardBody(
    keyed: KeyedItem,
    style: TypeStyle,
    fileThumbnail: ImageBitmap?,
    senderName: String?,
    footerTrailing: (@Composable () -> Unit)?,
) {
    val item = keyed.item
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ListLeadingTile(keyed, style, fileThumbnail)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            ListCardLines(item, style)
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                CardBylineParts(item, senderName, footerTrailing)
            }
        }
    }
}

/**
 * The two lines beside the tile. Text gets both; a file gets its name on one
 * and its size (or that it is still on its way) on the other, so a file row is
 * no taller than a text row.
 */
@Composable
private fun ListCardLines(item: SyncedItem, style: TypeStyle) {
    val payload = item.filePayload
    when (item.type) {
        ClipboardEntry.TYPE_FILE -> {
            ListTitle(payload?.fileName ?: "File", maxLines = 1)
            Text(
                text = when {
                    !item.fileAvailable -> "Transferring…"
                    payload != null -> formatSize(payload.fileSize)
                    else -> ""
                },
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
        }
        // An inline picture has no name: the tile shows it, the line says what it is.
        ClipboardEntry.TYPE_IMAGE -> ListTitle(style.label, maxLines = LIST_TEXT_LINES)
        // Only what two lines can show: Text measures all it is given.
        else -> ListTitle(previewTextOf(item.preview, LIST_TEXT_LIMIT), maxLines = LIST_TEXT_LINES)
    }
}

@Composable
private fun ListTitle(text: String, maxLines: Int) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        fontWeight = FontWeight.Medium,
        color = MaterialTheme.colorScheme.onSurface,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
    )
}

/**
 * The row's square: the picture, cropped to fill it, for an image or an image
 * file whose picture is decoded; the type's glyph tile otherwise - also while
 * a picture is still decoding or failed to, so the row never changes size.
 * Decoded at [LIST_PICTURE_EDGE], the size the item's full view looks for
 * first in the cache, so opening it shows the picture at once.
 */
@Composable
private fun ListLeadingTile(keyed: KeyedItem, style: TypeStyle, fileThumbnail: ImageBitmap?) {
    val item = keyed.item
    val picture = when {
        item.type == ClipboardEntry.TYPE_IMAGE ->
            (rememberInlineImage(keyed.key, item.entry.content, LIST_PICTURE_EDGE) as? ImageState.Ready)?.bitmap
        else -> fileThumbnail
    }
    val shape = RoundedCornerShape(LIST_TILE_RADIUS)
    // What the tile says to talkback: the item's kind. Not for an inline
    // picture, whose line beside the tile already reads "Image".
    val description = if (item.type == ClipboardEntry.TYPE_IMAGE) null else style.label
    if (picture != null) {
        Image(
            bitmap = picture,
            contentDescription = description,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .size(LIST_TILE_SIZE)
                .clip(shape),
        )
    } else {
        Box(
            Modifier
                .size(LIST_TILE_SIZE)
                .background(style.container, shape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(style.icon, contentDescription = description, tint = style.onContainer)
        }
    }
}

/** The list row's tile: HarmonyOS' 44 vp chip, its corners a 3.2th of its side. */
private val LIST_TILE_SIZE = 44.dp
private val LIST_TILE_RADIUS = 14.dp

/** Lines of text a list row shows, as on HarmonyOS. */
private const val LIST_TEXT_LINES = 2

/** Plenty for two lines on the widest phone; anything past it is never drawn. */
private const val LIST_TEXT_LIMIT = 400
