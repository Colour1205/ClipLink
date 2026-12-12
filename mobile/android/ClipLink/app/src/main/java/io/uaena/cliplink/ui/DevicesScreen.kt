package io.uaena.cliplink.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.uaena.cliplink.engine.DeviceRow
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.filled.Add
import io.uaena.cliplink.ui.icons.filled.Check
import io.uaena.cliplink.ui.icons.outlined.Block
import io.uaena.cliplink.ui.icons.outlined.DevicesOther
import io.uaena.cliplink.ui.icons.outlined.LinkOff
import io.uaena.cliplink.ui.icons.outlined.LockOpen
import io.uaena.cliplink.ui.icons.outlined.MoreVert

/** What a row says about its device, on the card and on the detail screen - one wording, so they cannot disagree. */
internal fun deviceStatusLabel(device: DeviceRow): String = when {
    device.blocked -> "Blocked"
    // We trust it and dialled it; it has not accepted yet, so nothing is exchanged.
    device.waiting -> "Waiting for approval"
    device.connected -> "Connected"
    // On the network but the link is not up yet - it is dialling us, or we are dialling it.
    device.trusted && device.online -> "Connecting…"
    // Not connected and not heard from: gone, not "waiting".
    device.trusted -> "Offline"
    else -> "Discovered"
}

/** A blocked device is dark gray in either theme, so it reads as switched off at a glance. */
internal val BlockedCardColor = Color(0xFF3A3A3E)
internal val BlockedAccentColor = Color(0xFF56565C)
internal val BlockedOnCardColor = Color(0xFFE3E3E8)
internal val BlockedMutedColor = Color(0xFFA9A9B2)

@Composable
fun DevicesScreen(
    devices: List<DeviceRow>,
    contentPadding: PaddingValues,
    onOpen: (DeviceRow) -> Unit,
    onTrust: (DeviceRow) -> Unit,
    onUntrust: (DeviceRow) -> Unit,
    onBlock: (DeviceRow) -> Unit,
    onUnblock: (DeviceRow) -> Unit,
    onAdd: () -> Unit,
    modifier: Modifier = Modifier,
) {
    // Held by id and looked up in the live list: a row is replaced whenever
    // anything about the device changes, and an id is what a Bundle can keep.
    var confirmingBlockId by rememberSaveable { mutableStateOf<String?>(null) }
    val confirmingBlock = confirmingBlockId?.let { id -> devices.firstOrNull { it.deviceId == id } }

    val compactHeight = LocalWindowLayout.current.compactHeight
    BoxWithConstraints(modifier.fillMaxSize()) {
        // The cards keep a readable width on a wide window, centred.
        val side = readableSidePaddingDp(maxWidth.value).dp
        if (devices.isEmpty()) {
            Column(Modifier.fillMaxSize()) {
                // The list's side padding, so the title lines up with the
                // other tabs' (and with this tab's once a device is listed).
                Box(Modifier.padding(horizontal = side)) {
                    DevicesTitle(contentPadding.calculateTopPadding(), compactHeight, onAdd)
                }
                EmptyState(
                    icon = Icons.Outlined.DevicesOther,
                    title = "No devices yet",
                    compact = LocalWindowLayout.current.compactHeight,
                )
                Box(Modifier.padding(horizontal = side)) { GetClipLinkRow() }
            }
        } else {
            LazyColumn(
                contentPadding = PaddingValues(
                    start = side,
                    end = side,
                    bottom = contentPadding.calculateBottomPadding() + 96.dp,
                ),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                item { DevicesTitle(contentPadding.calculateTopPadding(), compactHeight, onAdd) }
                items(devices, key = { it.deviceId }) { device ->
                    DeviceCard(
                        device = device,
                        onOpen = { onOpen(device) },
                        onTrust = { onTrust(device) },
                        onUntrust = { onUntrust(device) },
                        // Blocking a trusted device also removes it, so that one asks first.
                        onBlock = { if (device.trusted) confirmingBlockId = device.deviceId else onBlock(device) },
                        onUnblock = { onUnblock(device) },
                    )
                }
                item { GetClipLinkRow() }
            }
        }

        // On a short window Pair sits beside the title instead (see DevicesTitle), where it covers nothing.
        if (!compactHeight) ExtendedFloatingActionButton(
            onClick = onAdd,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(end = 20.dp)
                .padding(bottom = contentPadding.calculateBottomPadding() + 16.dp),
        ) {
            Icon(Icons.Filled.Add, contentDescription = null)
            Spacer(Modifier.width(10.dp))
            Text("Pair", fontWeight = FontWeight.SemiBold)
        }
    }

    confirmingBlock?.let { device ->
        BlockDeviceDialog(
            device = device,
            onConfirm = {
                confirmingBlockId = null
                onBlock(device)
            },
            onDismiss = { confirmingBlockId = null },
        )
    }
}

/**
 * Devices' title. On a short window (a phone on its side) with Pair at its
 * right end: there the floating Pair button would sit over the list's rows.
 */
@Composable
private fun DevicesTitle(topPadding: Dp, compactHeight: Boolean, onAdd: () -> Unit) {
    if (!compactHeight) {
        ScreenTitle("Devices", topPadding)
        return
    }
    Row(Modifier.fillMaxWidth().padding(top = topPadding), verticalAlignment = Alignment.CenterVertically) {
        ScreenTitle("Devices", 0.dp)
        Spacer(Modifier.weight(1f))
        FilledTonalButton(onClick = onAdd, contentPadding = ButtonDefaults.ButtonWithIconContentPadding) {
            Icon(Icons.Filled.Add, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
            Spacer(Modifier.width(ButtonDefaults.IconSpacing))
            Text("Pair", fontWeight = FontWeight.SemiBold)
        }
    }
}

/**
 * A tab's title, at the top of its list (it scrolls away with it). On a short
 * window (a phone on its side) a headline, not a display title, so the list
 * keeps most of the screen.
 */
@Composable
fun ScreenTitle(text: String, topPadding: Dp) {
    val compact = LocalWindowLayout.current.compactHeight
    Text(
        text,
        style = if (compact) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.displaySmall,
        fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.onSurface,
        modifier = Modifier.padding(
            start = 4.dp,
            end = 16.dp,
            top = topPadding + if (compact) 8.dp else 12.dp,
            bottom = if (compact) 8.dp else 16.dp,
        ),
    )
}

/**
 * Asked before a trusted device is blocked, because that also removes it:
 * a blocked device cannot be paired with again until it is unblocked.
 */
@Composable
fun BlockDeviceDialog(device: DeviceRow, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Block ${device.title}?") },
        text = {
            Text(
                if (device.trusted) {
                    "It's removed and stays hidden until you unblock it."
                } else {
                    "It stays hidden and can't ask to pair until you unblock it."
                },
            )
        },
        confirmButton = { DestructiveTextButton(Icons.Outlined.Block, "Block", onConfirm) },
        dismissButton = { CancelTextButton(onDismiss) },
    )
}

/** The menu on a device card and on its detail screen: block it, or unblock it. */
@Composable
fun DeviceMenu(
    device: DeviceRow,
    onBlock: () -> Unit,
    onUnblock: () -> Unit,
    tint: Color = MaterialTheme.colorScheme.onSurfaceVariant,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Icon(Icons.Outlined.MoreVert, contentDescription = "More options", tint = tint)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (device.blocked) {
                DropdownMenuItem(
                    text = { Text("Unblock") },
                    leadingIcon = { Icon(Icons.Outlined.LockOpen, null) },
                    onClick = {
                        open = false
                        onUnblock()
                    },
                )
            } else {
                DropdownMenuItem(
                    text = { Text("Block") },
                    leadingIcon = { Icon(Icons.Outlined.Block, null) },
                    onClick = {
                        open = false
                        onBlock()
                    },
                )
            }
        }
    }
}

@Composable
private fun DeviceCard(
    device: DeviceRow,
    onOpen: () -> Unit,
    onTrust: () -> Unit,
    onUntrust: () -> Unit,
    onBlock: () -> Unit,
    onUnblock: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val blocked = device.blocked
    val accent = when {
        blocked -> BlockedAccentColor
        device.connected -> colors.tertiaryContainer
        device.trusted -> colors.primaryContainer
        else -> colors.surfaceContainerHighest
    }
    val onAccent = when {
        blocked -> BlockedOnCardColor
        device.connected -> colors.onTertiaryContainer
        device.trusted -> colors.onPrimaryContainer
        else -> colors.onSurfaceVariant
    }
    val primary = if (blocked) BlockedOnCardColor else colors.onSurface
    val secondary = if (blocked) BlockedMutedColor else colors.onSurfaceVariant
    val cardColor = if (blocked) BlockedCardColor else colors.surfaceContainerLow

    // Tapped, the card zooms into the device's full view from here, as a
    // Synced card does into an item's (see CardZoom): its place, and its
    // picture of itself, recorded as it draws.
    val zoomSource = rememberZoomSource(deviceZoomKey(device.deviceId))
    val picture = rememberGraphicsLayer()
    SideEffect {
        zoomSource?.layer = picture
        zoomSource?.color = cardColor
    }

    Surface(
        onClick = onOpen,
        shape = RoundedCornerShape(CARD_RADIUS),
        color = cardColor,
        modifier = Modifier
            .fillMaxWidth()
            .onPlaced { zoomSource?.coordinates = it }
            .drawWithContent {
                picture.record { this@drawWithContent.drawContent() }
                drawLayer(picture)
            },
    ) {
        Column(Modifier.padding(start = 16.dp, top = 16.dp, end = 6.dp, bottom = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier
                        .size(48.dp)
                        .background(accent, RoundedCornerShape(16.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        DeviceIcon,
                        contentDescription = null,
                        tint = onAccent,
                    )
                }
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        device.title,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = primary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    // One address, not the list: the one the live link is using.
                    // Every address the device can be reached at is on its
                    // detail screen, a tap away.
                    Text(
                        text = listOfNotNull(deviceStatusLabel(device), device.connectedAddress).joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall,
                        color = secondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                DeviceMenu(device, onBlock = onBlock, onUnblock = onUnblock, tint = secondary)
            }

            // Nothing to offer a blocked device here but the menu's Unblock.
            if (!blocked) {
                Spacer(Modifier.height(10.dp))
                Row(Modifier.padding(end = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (device.trusted) {
                        OutlinedButton(onClick = onUntrust) { IconLabel(Icons.Outlined.LinkOff, "Remove") }
                    } else {
                        FilledTonalButton(onClick = onTrust) { IconLabel(Icons.Filled.Check, "Trust") }
                    }
                }
            }
        }
    }
}
