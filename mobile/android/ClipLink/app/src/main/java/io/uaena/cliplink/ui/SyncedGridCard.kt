package io.uaena.cliplink.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.engine.SyncedItem

/**
 * A Synced card's content in grid view: what it holds as big as the column
 * lets it be - a picture whole, up to twelve lines of text, a file's tile and
 * name - then the footer. A grid card is as tall as its content (the list's
 * rows are all one height instead, see [ListCardBody]).
 *
 * [thumbnail]: an image file's picture, once its bytes are here (see
 * [rememberFileThumbnail]). [zoomSource] is told about a picture, so it can
 * fly from the card into the full view.
 */
@Composable
internal fun GridCardBody(
    keyed: KeyedItem,
    style: TypeStyle,
    thumbnail: ImageBitmap?,
    senderName: String?,
    footerTrailing: (@Composable () -> Unit)?,
    zoomSource: ZoomSource?,
) {
    val item = keyed.item
    when {
        item.type == ClipboardEntry.TYPE_IMAGE -> ImagePreview(keyed.key, item, zoomSource)
        // The picture alone: its name is no part of the card, as an
        // inline image has none (talkback still reads it).
        thumbnail != null -> PreviewImage(thumbnail, item.filePayload?.fileName ?: "Synced image", zoomSource)
        item.type == ClipboardEntry.TYPE_FILE -> FileTile(item, style)
        else -> Text(
            // Only what the card can show: Text measures all it is
            // given, and a multi-megabyte copy is one entry.
            previewTextOf(item.preview, CARD_TEXT_LIMIT),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
            // Generous because a text card's whole job is showing the
            // text - clipping it to two lines to make room for a big
            // type icon wastes the card.
            maxLines = 12,
            overflow = TextOverflow.Ellipsis,
        )
    }

    Spacer(Modifier.height(14.dp))
    Row(
        // As tall as the chip makes it, with the chip or without.
        Modifier
            .fillMaxWidth()
            .heightIn(min = FOOTER_MIN_HEIGHT),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        // The chip drops its label and sits beside the timestamp instead of
        // taking a line of its own. A file card has none: its tile on top
        // already says what it is, and the two together looked cluttered.
        if (!(item.type == ClipboardEntry.TYPE_FILE && thumbnail == null)) {
            TypeChip(style, showLabel = false)
        }
        CardBylineParts(item, senderName, footerTrailing)
    }
}

@Composable
private fun ImagePreview(key: String, item: SyncedItem, zoomSource: ZoomSource?) {
    // Decoded off the main thread, and a failure remembered (see ImageCache).
    when (val image = rememberInlineImage(key, item.entry.content, GRID_PICTURE_EDGE)) {
        ImageState.Loading -> Box(
            Modifier
                .fillMaxWidth()
                .height(120.dp)
                .background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(16.dp)),
        )

        ImageState.Failed -> Text(
            "Can't open image",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        is ImageState.Ready -> PreviewImage(image.bitmap, "Synced image", zoomSource)
    }
}

/**
 * A card's picture: as wide as the card and as tall as the picture is, whole,
 * never cropped. One taller than [MAX_PICTURE_HEIGHT_RATIO] times its width
 * (a very long screenshot) gets a box of that height and is fitted into it.
 * Told to [zoomSource], so the picture can fly from here into the full view.
 */
@Composable
private fun PreviewImage(bitmap: ImageBitmap, contentDescription: String, zoomSource: ZoomSource?) {
    val ratio = (bitmap.width.toFloat() / bitmap.height.coerceAtLeast(1)).coerceAtLeast(1f / MAX_PICTURE_HEIGHT_RATIO)
    SideEffect { zoomSource?.picture = bitmap }
    DisposableEffect(zoomSource, bitmap) {
        onDispose { if (zoomSource?.picture === bitmap) zoomSource.picture = null }
    }
    Image(
        bitmap = bitmap,
        contentDescription = contentDescription,
        contentScale = ContentScale.Fit,
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(ratio)
            .clip(RoundedCornerShape(CARD_PICTURE_RADIUS))
            .onPlaced { zoomSource?.pictureCoordinates = it },
    )
}

/** A card footer's height: what its type chip makes it, so a footer without one is no shorter. */
private val FOOTER_MIN_HEIGHT = 24.dp

/**
 * A file with no picture to show, as its card in the grid: a tile saying it
 * is a file on top, then its whole name, extension and all, then its size.
 * The list's row puts the tile beside the name; a grid card is too narrow for
 * that to leave the name room.
 */
@Composable
private fun FileTile(item: SyncedItem, style: TypeStyle) {
    val payload = item.filePayload
    Column {
        Box(
            Modifier
                .size(36.dp)
                .background(style.container, RoundedCornerShape(11.dp)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(style.icon, contentDescription = null, tint = style.onContainer, modifier = Modifier.size(20.dp))
        }
        Spacer(Modifier.height(10.dp))
        Text(
            payload?.fileName ?: "File",
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = when {
                !item.fileAvailable -> "Transferring…"
                payload != null -> formatSize(payload.fileSize)
                else -> ""
            },
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
