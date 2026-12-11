package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import io.uaena.cliplink.engine.SyncedItem
import io.uaena.cliplink.engine.displayNameOf

/**
 * What every Synced card's footer holds after its type mark, laid into the
 * caller's row: the time, then the sender's name (its short id while none is
 * known) for an item from another device; a file's kind at the far end; then
 * [trailing] (a stack's count). The same line on every phone app. Only the
 * name gives way when the row is short, never the time, the kind or the count:
 * those are unweighted, so they are measured first.
 */
@Composable
internal fun RowScope.CardBylineParts(
    item: SyncedItem,
    senderName: String?,
    trailing: (@Composable () -> Unit)?,
) {
    Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
        Text(
            item.timeLabel,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
        )
        if (!item.isOwn) {
            Text(
                " · ${displayNameOf(item.entry.deviceId, senderName)}",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
        }
    }
    fileExtensionLabel(item.filePayload?.fileName)?.let { extension ->
        Text(
            extension,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
        )
    }
    trailing?.invoke()
}
