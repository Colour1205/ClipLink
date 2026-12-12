package io.uaena.cliplink.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.engine.SyncedItem
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Circle
import io.uaena.cliplink.ui.icons.filled.Close
import io.uaena.cliplink.ui.icons.outlined.DeleteOutline
import io.uaena.cliplink.ui.icons.outlined.Description
import io.uaena.cliplink.ui.icons.outlined.Devices
import io.uaena.cliplink.ui.icons.outlined.Image
import io.uaena.cliplink.ui.icons.outlined.Link
import io.uaena.cliplink.ui.icons.outlined.TextFields

/**
 * The visual identity of a content type: icon plus a container/on-container
 * pair. Expressive leans on saturated container roles to separate categories
 * instead of on outlines, so each type gets a genuinely different colour
 * rather than a different grey.
 */
data class TypeStyle(
    val icon: ImageVector,
    val label: String,
    val container: Color,
    val onContainer: Color,
)

/**
 * [showsPicture]: the item is a file whose picture the screen is showing (a
 * photo sent from a phone arrives as a file). It then wears the generic image
 * glyph like an inline image does - the photo is already on display, so a
 * file icon beside it would only say it again.
 */
@Composable
fun typeStyleOf(item: SyncedItem, showsPicture: Boolean = false): TypeStyle {
    val colors = MaterialTheme.colorScheme
    // Worked out once per entry, not on every recomposition: isLink trims a
    // copy of the whole content and runs a regex over it, and a copied file's
    // text is megabytes. The signature stands for the content (an entry can't
    // change under its signature), and is short to compare.
    val isLink = remember(item.entry.signature ?: item.entry.content) { item.isLink }
    return when {
        isLink -> TypeStyle(
            Icons.Outlined.Link,
            "Link",
            colors.tertiaryContainer,
            colors.onTertiaryContainer,
        )

        item.type == ClipboardEntry.TYPE_IMAGE || showsPicture -> TypeStyle(
            Icons.Outlined.Image,
            "Image",
            colors.secondaryContainer,
            colors.onSecondaryContainer,
        )

        item.type == ClipboardEntry.TYPE_FILE -> TypeStyle(
            Icons.Outlined.Description,
            "File",
            colors.surfaceContainerHighest,
            colors.onSurface,
        )

        else -> TypeStyle(
            Icons.Outlined.TextFields,
            "Text",
            colors.primaryContainer,
            colors.onPrimaryContainer,
        )
    }
}

/** The small pill that marks a card's content type. */
@Composable
fun TypeChip(style: TypeStyle, modifier: Modifier = Modifier, showLabel: Boolean = true) {
    Row(
        modifier = modifier
            .background(style.container, CircleShape)
            .padding(horizontal = if (showLabel) 10.dp else 6.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(
            style.icon,
            contentDescription = style.label,
            tint = style.onContainer,
            modifier = Modifier.size(14.dp),
        )
        if (showLabel) {
            Text(
                style.label,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.SemiBold,
                color = style.onContainer,
            )
        }
    }
}

/**
 * Live connection state. Animated rather than swapped so the transition
 * between connected and searching reads as one state changing, not two
 * different badges.
 */
@Composable
fun StatusPill(
    connectedCount: Int,
    discovering: Boolean,
    modifier: Modifier = Modifier,
    /**
     * The local-network permission is off (see [rememberLocalNetworkAccessOff]):
     * the pill says so - it would otherwise read "Looking for devices…"
     * for good, as a denial is silent - and a tap goes to [onOpenSettings].
     */
    localNetworkOff: Boolean = false,
    onOpenSettings: () -> Unit = {},
) {
    val colors = MaterialTheme.colorScheme
    val connected = connectedCount > 0
    val container by animateColorAsState(
        targetValue = when {
            localNetworkOff -> colors.errorContainer
            connected -> colors.tertiaryContainer
            discovering -> colors.surfaceContainerHigh
            else -> colors.errorContainer
        },
        animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(),
        label = "statusContainer",
    )
    val onContainer by animateColorAsState(
        targetValue = when {
            localNetworkOff -> colors.onErrorContainer
            connected -> colors.onTertiaryContainer
            discovering -> colors.onSurfaceVariant
            else -> colors.onErrorContainer
        },
        animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(),
        label = "statusContent",
    )

    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(container)
            .then(
                if (localNetworkOff) {
                    Modifier.clickable(onClickLabel = "Open app settings", role = Role.Button, onClick = onOpenSettings)
                } else {
                    Modifier
                },
            )
            .padding(horizontal = 12.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Icon(
            Icons.Filled.Circle,
            contentDescription = null,
            tint = onContainer,
            modifier = Modifier.size(8.dp),
        )
        Text(
            text = when {
                localNetworkOff -> "Local network access is off"
                connected -> "$connectedCount device${if (connectedCount == 1) "" else "s"} connected"
                discovering -> "Looking for devices…"
                else -> "Discovery off"
            },
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.Medium,
            color = onContainer,
            maxLines = 1,
        )
    }
}

/**
 * The icon every device card wears. Nothing on the wire says what kind of
 * device a peer is - the beacon and the handshake carry an id and a name, not a
 * type - so there is nothing to pick a phone or a computer from, and one
 * neutral "devices" icon is the honest answer. (This used to choose between
 * Smartphone and Computer by `deviceId.hashCode() % 2`: a coin flip per device
 * under a comment that claimed it was an educated guess, so a PC showed a phone
 * about half the time.)
 */
val DeviceIcon: ImageVector get() = Icons.Outlined.Devices

/** Shared empty state: a soft icon disc, a short title, and an optional one-line fix. */
@Composable
fun EmptyState(
    icon: ImageVector,
    title: String,
    modifier: Modifier = Modifier,
    body: String? = null,
    /** Less air above and below, for a window too short for the usual (a phone on its side). */
    compact: Boolean = false,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 32.dp, vertical = if (compact) 12.dp else 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .size(72.dp)
                .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(34.dp),
            )
        }
        Spacer(Modifier.height(16.dp))
        Text(
            title,
            fontSize = 20.sp,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.Center,
        )
        if (body != null) {
            Spacer(Modifier.height(8.dp))
            Text(
                body,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** A button's content: its icon, then a short label. */
@Composable
fun IconLabel(icon: ImageVector, label: String) {
    Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp))
    Spacer(Modifier.width(8.dp))
    Text(label)
}

/** A dialog's way out: Close icon + "Cancel". */
@Composable
fun CancelTextButton(onClick: () -> Unit) {
    TextButton(onClick = onClick) { IconLabel(Icons.Filled.Close, "Cancel") }
}

/** A dialog's destructive answer: its icon and a short verb, in red. */
@Composable
fun DestructiveTextButton(icon: ImageVector, text: String, onClick: () -> Unit) {
    TextButton(
        onClick = onClick,
        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
    ) {
        IconLabel(icon, text)
    }
}

/** A destructive confirmation: Cancel first, the red verb second; [message] may be left out. */
@Composable
fun ConfirmDialog(
    title: String,
    message: String?,
    confirmLabel: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    confirmIcon: ImageVector = Icons.Outlined.DeleteOutline,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = message?.let { { Text(it) } },
        confirmButton = { DestructiveTextButton(confirmIcon, confirmLabel, onConfirm) },
        dismissButton = { CancelTextButton(onDismiss) },
    )
}

/** Asks before one synced item is deleted - the delete has no undo, and it sticks. */
@Composable
fun ConfirmDeleteItemDialog(onConfirm: () -> Unit, onDismiss: () -> Unit) {
    ConfirmDialog("Delete this item?", DeleteWording.ITEM_BODY, "Delete", onConfirm, onDismiss)
}
