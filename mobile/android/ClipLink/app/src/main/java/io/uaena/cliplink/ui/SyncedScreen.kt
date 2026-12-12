package io.uaena.cliplink.ui

import android.content.ClipData
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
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
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.zIndex
import io.uaena.cliplink.core.ClipboardEntry
import io.uaena.cliplink.engine.SyncedItem
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.automirrored.outlined.OpenInNew
import io.uaena.cliplink.ui.icons.outlined.ContentCopy
import io.uaena.cliplink.ui.icons.outlined.DeleteOutline
import io.uaena.cliplink.ui.icons.outlined.GridView
import io.uaena.cliplink.ui.icons.outlined.Inbox
import io.uaena.cliplink.ui.icons.outlined.SaveAlt
import io.uaena.cliplink.ui.icons.outlined.Share
import io.uaena.cliplink.ui.icons.outlined.ViewAgenda
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

enum class SyncedLayout { List, Grid }

data class SyncedActions(
    val onCopy: (SyncedItem) -> Unit,
    val onShare: (SyncedItem) -> Unit,
    val onDelete: (SyncedItem) -> Unit,
    val onSyncClipboard: () -> Unit,
    val onPickFile: () -> Unit,
    /** A stack was opened: its group ends and its items become ordinary cards. */
    val onExpandGroup: (Long) -> Unit,
    /** A stack that was just opened was put back by the finger that opened it: it is a stack again. */
    val onCollapseGroup: (Long) -> Unit,
    /** Opens a file in the app the system picks for it. */
    val onOpenFile: (SyncedItem) -> Unit,
    /** Saves a copy of a file where the user picks. */
    val onSaveFile: (SyncedItem) -> Unit,
    /**
     * What a card dragged out of the app carries: its text, or its picture or
     * file. Null while there is nothing to give. BLOCKING (a file is copied):
     * called off the main thread.
     */
    val dragClipFor: (SyncedItem) -> ClipData?,
)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun SyncedScreen(
    /** Each with its unique list key (see [keyedItems]) - never `SyncedItem.id`, which two items can share. */
    items: List<KeyedItem>,
    /** What each known device calls itself, by device id; an id missing here (or mapped to null) shows its short id. */
    deviceNames: Map<String, String?>,
    connectedCount: Int,
    discovering: Boolean,
    contentPadding: PaddingValues,
    onOpen: (KeyedItem) -> Unit,
    actions: SyncedActions,
    layout: SyncedLayout,
    onLayoutChange: (SyncedLayout) -> Unit,
    modifier: Modifier = Modifier,
    /** The device filter under the header (see DeviceFilterChips); nothing when there is no choice to make. */
    deviceFilter: @Composable () -> Unit = {},
) {
    val context = LocalContext.current
    // Read from the system, not the engine: a denied local-network permission
    // raises no error anywhere, so the engine can only say "looking".
    val localNetworkOff = rememberLocalNetworkAccessOff()
    val compactHeight = LocalWindowLayout.current.compactHeight
    BoxWithConstraints(modifier.fillMaxSize()) {
        val widthDp = maxWidth.value
        // The header lines up with the list's cards, which a wide window centres.
        val side = if (layout == SyncedLayout.List) readableSidePaddingDp(widthDp).dp else LIST_SIDE_PADDING_DP.dp
        val header: @Composable () -> Unit = {
            SyncedHeader(
                connectedCount = connectedCount,
                discovering = discovering,
                localNetworkOff = localNetworkOff,
                onOpenSettings = { openAppSettings(context) },
                layout = layout,
                onLayoutChange = onLayoutChange,
                topPadding = if (compactHeight) 0.dp else contentPadding.calculateTopPadding(),
                sidePadding = side,
                compact = compactHeight,
            )
            Box(Modifier.padding(horizontal = side - LIST_SIDE_PADDING_DP.dp)) { deviceFilter() }
        }
        val body: @Composable () -> Unit = {
            SyncedItems(items, deviceNames, contentPadding, onOpen, actions, layout, widthDp)
        }
        if (compactHeight) {
            // A phone on its side: the header scrolls away with the cards, so
            // they get the screen. The status bar's room stays, so a card
            // never slides under the clock.
            CollapsingHeaderColumn(
                state = rememberCollapsingHeaderState(),
                header = header,
                modifier = Modifier
                    .fillMaxSize()
                    .padding(top = contentPadding.calculateTopPadding()),
            ) { body() }
        } else {
            Column(Modifier.fillMaxSize()) {
                header()
                body()
            }
        }

        PasteDock(
            onPaste = actions.onSyncClipboard,
            onPickFile = actions.onPickFile,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = contentPadding.calculateBottomPadding() + 12.dp),
        )
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun SyncedHeader(
    connectedCount: Int,
    discovering: Boolean,
    localNetworkOff: Boolean,
    onOpenSettings: () -> Unit,
    layout: SyncedLayout,
    onLayoutChange: (SyncedLayout) -> Unit,
    topPadding: Dp,
    sidePadding: Dp,
    /** One row, the title beside the controls, for a window too short for both stacked. */
    compact: Boolean,
) {
    val toggles: @Composable () -> Unit = { LayoutToggles(layout, onLayoutChange) }
    val status: @Composable () -> Unit = {
        StatusPill(connectedCount, discovering, localNetworkOff = localNetworkOff, onOpenSettings = onOpenSettings)
    }
    if (compact) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(start = sidePadding + 4.dp, end = sidePadding)
                .padding(top = topPadding + 4.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                "Synced",
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.Bold,
                color = MaterialTheme.colorScheme.onSurface,
            )
            Spacer(Modifier.width(16.dp))
            status()
            Spacer(Modifier.weight(1f))
            toggles()
        }
        return
    }
    Column(
        Modifier
            .fillMaxWidth()
            .padding(start = sidePadding + 4.dp, end = sidePadding)
            .padding(top = topPadding + 12.dp, bottom = 12.dp),
    ) {
        Text(
            "Synced",
            style = MaterialTheme.typography.displaySmall,
            fontWeight = FontWeight.Bold,
            color = MaterialTheme.colorScheme.onSurface,
        )
        Spacer(Modifier.height(12.dp))
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            status()
            toggles()
        }
    }
}

/** List or grid, as two toggle buttons side by side. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LayoutToggles(layout: SyncedLayout, onLayoutChange: (SyncedLayout) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        ToggleButton(
            checked = layout == SyncedLayout.List,
            onCheckedChange = { onLayoutChange(SyncedLayout.List) },
        ) {
            Icon(Icons.Outlined.ViewAgenda, contentDescription = "List view", modifier = Modifier.size(18.dp))
        }
        ToggleButton(
            checked = layout == SyncedLayout.Grid,
            onCheckedChange = { onLayoutChange(SyncedLayout.Grid) },
        ) {
            Icon(Icons.Outlined.GridView, contentDescription = "Grid view", modifier = Modifier.size(18.dp))
        }
    }
}

/** The tick a tap gives - a card, a menu item, a stack opening or closing. */
internal val TAP_HAPTIC = HapticFeedbackType.ContextClick

@Composable
internal fun SyncedCard(
    keyed: KeyedItem,
    senderName: String?,
    onOpen: (KeyedItem) -> Unit,
    actions: SyncedActions,
    compact: Boolean,
    modifier: Modifier = Modifier,
    /** The last thing in the footer row, after the file's kind, given its whole width: a stack's count. */
    footerTrailing: (@Composable () -> Unit)? = null,
) {
    val item = keyed.item
    // The picture of an image file (a photo sent from a phone), once its bytes
    // are here: such a card is an image card, footer included. Until then, and
    // for any other file, it is a file card.
    val thumbnail = if (item.type == ClipboardEntry.TYPE_FILE) {
        rememberFileThumbnail(item, if (compact) GRID_PICTURE_EDGE else LIST_PICTURE_EDGE)
    } else {
        null
    }
    val style = typeStyleOf(item, showsPicture = thumbnail != null)
    var confirmingDelete by remember { mutableStateOf(false) }

    val haptics = LocalHapticFeedback.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val currentItem by rememberUpdatedState(item)
    val currentKeyed by rememberUpdatedState(keyed)
    val currentOnOpen by rememberUpdatedState(onOpen)
    val currentActions by rememberUpdatedState(actions)

    // The press: a little smaller while a finger is on the card, back to size
    // when it lifts, moves away or the card's menu opens. Not changed by
    // reduced motion.
    var pressed by remember { mutableStateOf(false) }
    val pressScale by animateFloatAsState(
        if (pressed) CARD_PRESS_SCALE else 1f,
        springMotion(0.25f, 0.9f),
        label = "cardPress",
    )
    // The card as it looks, for the lifted picture of its menu, the one a
    // drag out of the app carries, and the one its zoom into the full view
    // starts as.
    val picture = rememberGraphicsLayer()
    val placed = remember { arrayOfNulls<LayoutCoordinates>(1) }
    val zoomSource = rememberZoomSource(itemZoomKey(keyed.key))
    val cardColor = MaterialTheme.colorScheme.surfaceContainerLow
    SideEffect {
        zoomSource?.layer = picture
        zoomSource?.color = cardColor
    }
    // The menu: open, or closing (its picture going back down) once `open` is false.
    var menu by remember { mutableStateOf<OpenMenu?>(null) }
    // What a drag out of the app would carry, got ready when the menu opens.
    val dragClip = remember { arrayOfNulls<Deferred<ClipData?>>(1) }
    // Counts long presses and drags out: a menu whose picture is ready only
    // after the card was dragged away does not open over the drag.
    val menuTurn = remember { intArrayOf(0) }

    fun tap() {
        haptics.performHapticFeedback(TAP_HAPTIC)
        currentOnOpen(currentKeyed)
    }

    fun openMenu() {
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        val target = currentItem
        dragClip[0] = scope.async(Dispatchers.IO) {
            try {
                currentActions.dragClipFor(target)
            } catch (e: Exception) {
                null
            } catch (e: OutOfMemoryError) {
                null
            }
        }
        val turn = ++menuTurn[0]
        scope.launch {
            val coords = placed[0]?.takeIf { it.isAttached } ?: return@launch
            val bounds = Rect(coords.positionOnScreen(), coords.size.toSize())
            val snapshot = try {
                picture.toImageBitmap()
            } catch (e: Exception) {
                return@launch
            }
            if (turn == menuTurn[0]) menu = OpenMenu(snapshot, bounds)
        }
    }

    fun dragOut(at: Offset) {
        // The menu goes and the card goes to the finger, carrying the item.
        menuTurn[0]++
        val shown = menu
        menu = null
        val pending = dragClip[0]
        scope.launch {
            val snapshot = shown?.snapshot ?: try {
                picture.toImageBitmap()
            } catch (e: Exception) {
                return@launch
            }
            val clip = pending?.let { withTimeoutOrNull(DRAG_CLIP_WAIT_MS) { it.await() } }
            startCardDrag(view, snapshot, at, clip)
        }
    }

    Surface(
        shape = RoundedCornerShape(CARD_RADIUS),
        color = cardColor,
        modifier = modifier
            .fillMaxWidth()
            // Tapped, the card zooms into the item's full view from here (see CardZoom).
            .onPlaced {
                placed[0] = it
                zoomSource?.coordinates = it
            }
            .graphicsLayer {
                scaleX = pressScale
                scaleY = pressScale
            }
            .pointerInput(Unit) {
                detectCardPress(
                    onPress = { pressed = it },
                    onTap = ::tap,
                    onLongPress = ::openMenu,
                    onDragOut = ::dragOut,
                )
            }
            // One node, as a clickable card was: what it shows is read with it.
            .semantics(mergeDescendants = true) {
                role = Role.Button
                onClick(label = "Open") {
                    tap()
                    true
                }
                onLongClick(label = "Actions") {
                    openMenu()
                    true
                }
            }
            .drawWithContent {
                picture.record { this@drawWithContent.drawContent() }
                drawLayer(picture)
            },
    ) {
        Box {
            if (compact) {
                Column(Modifier.padding(16.dp)) {
                    GridCardBody(keyed, style, thumbnail, senderName, footerTrailing, zoomSource)
                }
            } else {
                // HarmonyOS' list card padding: its rows are tighter than grid cards.
                Box(Modifier.padding(12.dp)) {
                    ListCardBody(keyed, style, thumbnail, senderName, footerTrailing)
                }
            }
        }
    }

    menu?.let { shown ->
        // Copy for text; Share for everything; Open and Save for a file; Delete last.
        fun act(action: () -> Unit): () -> Unit = {
            haptics.performHapticFeedback(TAP_HAPTIC)
            menu = shown.copy(open = false)
            action()
        }
        val items = buildList {
            if (item.type == ClipboardEntry.TYPE_TEXT) add(CardMenuItem("Copy", Icons.Outlined.ContentCopy, act { actions.onCopy(item) }))
            add(CardMenuItem("Share", Icons.Outlined.Share, act { actions.onShare(item) }))
            if (item.type == ClipboardEntry.TYPE_FILE) {
                add(CardMenuItem("Open", Icons.AutoMirrored.Outlined.OpenInNew, act { actions.onOpenFile(item) }))
                add(CardMenuItem("Save", Icons.Outlined.SaveAlt, act { actions.onSaveFile(item) }))
            }
            add(CardMenuItem("Delete", Icons.Outlined.DeleteOutline, act { confirmingDelete = true }))
        }
        CardMenu(
            snapshot = shown.snapshot,
            cardBounds = shown.bounds,
            items = items,
            open = shown.open,
            onClosed = { if (menu === shown || menu?.open == false) menu = null },
            onDismissRequest = { menu = menu?.copy(open = false) },
        )
    }

    if (confirmingDelete) {
        ConfirmDeleteItemDialog(
            onConfirm = {
                confirmingDelete = false
                actions.onDelete(item)
            },
            onDismiss = { confirmingDelete = false },
        )
    }
}

/** A card's menu while it is shown: the picture it lifts, where the card is on the screen, and whether it is opening or closing. */
private data class OpenMenu(val snapshot: ImageBitmap, val bounds: Rect, val open: Boolean = true)

/** How long a drag out of the app waits for what it carries to be ready (a file being copied); after that it carries nothing. */
private const val DRAG_CLIP_WAIT_MS = 300L

/** A grid card's picture is at most this many times as tall as it is wide (see GridCardBody). */
internal const val MAX_PICTURE_HEIGHT_RATIO = 3f

/** A card picture's corners. */
internal val CARD_PICTURE_RADIUS = 16.dp

/** The longest side a card's picture is decoded to, in the grid and in the list. */
internal const val GRID_PICTURE_EDGE = 480
internal const val LIST_PICTURE_EDGE = 900

/**
 * What a file card's footer shows of [fileName]: its extension, upper-case
 * and without the dot ("PDF"). Null for no name, no extension, or one longer
 * than [MAX_EXTENSION_LABEL] or with anything but letters and digits in it
 * ("v1.2 beta") - that is more likely part of the name than a kind.
 */
internal fun fileExtensionLabel(fileName: String?): String? =
    fileName?.substringAfterLast('.', "")
        ?.takeIf { it.isNotEmpty() && it.length <= MAX_EXTENSION_LABEL && it.all(Char::isLetterOrDigit) }
        ?.uppercase()

private const val MAX_EXTENSION_LABEL = 8

fun formatSize(bytes: Long): String = when {
    bytes >= 1_073_741_824 -> "%.1f GB".format(bytes / 1_073_741_824.0)
    bytes >= 1_048_576 -> "%.1f MB".format(bytes / 1_048_576.0)
    bytes >= 1024 -> "%.0f KB".format(bytes / 1024.0)
    else -> "$bytes B"
}
