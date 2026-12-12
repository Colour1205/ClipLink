package io.uaena.cliplink.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.staggeredgrid.LazyVerticalStaggeredGrid
import androidx.compose.foundation.lazy.staggeredgrid.StaggeredGridCells
import androidx.compose.foundation.lazy.staggeredgrid.items
import androidx.compose.foundation.lazy.staggeredgrid.rememberLazyStaggeredGridState
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import io.uaena.cliplink.ui.icons.Icons
import io.uaena.cliplink.ui.icons.outlined.Inbox
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Synced's cards, as a list or a grid, under its header: or the empty state
 * when there are none. [widthDp] is the width the page has, which decides
 * how wide the list's cards get and how many columns the grid has.
 */
@Composable
internal fun SyncedItems(
    items: List<KeyedItem>,
    deviceNames: Map<String, String?>,
    contentPadding: PaddingValues,
    onOpen: (KeyedItem) -> Unit,
    actions: SyncedActions,
    layout: SyncedLayout,
    widthDp: Float,
) {
    if (items.isEmpty()) {
        if (LocalWindowLayout.current.compactHeight) {
            // A short window: in the middle of the room the paste pill leaves, not under it.
            Box(
                Modifier
                    .fillMaxSize()
                    .padding(bottom = contentPadding.calculateBottomPadding() + PASTE_DOCK_HEIGHT),
                contentAlignment = Alignment.Center,
            ) {
                EmptyState(icon = Icons.Outlined.Inbox, title = "Nothing synced yet", compact = true)
            }
        } else {
            EmptyState(
                icon = Icons.Outlined.Inbox,
                title = "Nothing synced yet",
            )
        }
        return
    }

    // Content padding, not Modifier.padding: the grid has to scroll
    // BEHIND the navigation bar and the floating toolbar rather than
    // stop short of them, while its first and last items still clear
    // both.
    //
    // The list is kept to a readable width, centred, by its side padding
    // (the whole width still scrolls); the grid adds columns instead.
    val side = if (layout == SyncedLayout.List) readableSidePaddingDp(widthDp).dp else LIST_SIDE_PADDING_DP.dp
    val listPadding = PaddingValues(
        start = side,
        end = side,
        top = 4.dp,
        bottom = contentPadding.calculateBottomPadding() + PASTE_DOCK_CLEARANCE,
    )
    val gridColumns = syncedGridColumns(widthDp, CARD_GAP.value, LocalWindowLayout.current.compactHeight)

    // Hoisted: transitionSpec is not a @Composable lambda, so the
    // motion scheme has to be read out here rather than inside it.
    val enterFade = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
    val exitFade = MaterialTheme.motionScheme.fastEffectsSpec<Float>()

    // A history batch is one stack, not a card per item (see SyncedRow).
    // What the user did to a stack last counts at once, before the
    // engine's own list says so.
    val opened = remember { mutableStateMapOf<Long, Boolean>() }
    val openedNow = opened.toMap()
    val rows = remember(items, openedNow) { buildRows(items, openedNow) }
    val reduceMotion = rememberReduceMotion()
    val haptics = LocalHapticFeedback.current
    // The stack opened last, while its cards slide out of it (or back in).
    val reveal = remember { StackReveal() }
    val revealScene = reveal.scene
    LaunchedEffect(revealScene, revealScene?.collapsing, revealScene?.held) {
        val scene = revealScene ?: return@LaunchedEffect
        // Kept while the finger that popped it is down: it can still put the cards back.
        if (scene.held && !scene.collapsing) return@LaunchedEffect
        // Long enough for the last card to have settled (or to have gone back).
        delay(if (scene.collapsing) REVEAL_COLLAPSE_KEEP_MS else REVEAL_KEEP_MS)
        if (reveal.scene === scene) reveal.scene = null
    }
    // The cards move to their new places with a spring: the one a
    // stack opens and closes with while it does, the one new cards
    // come in with otherwise. With reduced motion, short and plain.
    val placement: FiniteAnimationSpec<IntOffset> = when {
        reduceMotion -> tween(if (revealScene != null) 150 else 120, easing = EaseInOut)
        revealScene != null -> springMotion(0.4f, 0.85f, IntOffset.VisibilityThreshold)
        else -> springMotion(0.3f, 0.85f, IntOffset.VisibilityThreshold)
    }
    val listState = rememberLazyListState()
    val gridState = rememberLazyStaggeredGridState()
    // A card or a stack that arrives on top while the list is at the
    // very top is shown there, growing in, with the rest moving down
    // under it. The lazy list holds on to the card that was first (by
    // its key), which would leave the new one above the screen, unseen:
    // so it is asked, before it measures the change, to stay at the top.
    val topRow = remember { arrayOfNulls<String>(1) }
    val before = topRow[0]
    topRow[0] = rows.firstOrNull()?.key
    if (before != null && before != topRow[0] && rows.indexOfFirst { it.key == before } > 0) {
        Snapshot.withoutReadObservation {
            if (layout == SyncedLayout.List) {
                if (listState.firstVisibleItemIndex == 0 && listState.firstVisibleItemScrollOffset == 0) {
                    listState.requestScrollToItem(0)
                }
            } else if (gridState.firstVisibleItemIndex == 0 && gridState.firstVisibleItemScrollOffset == 0) {
                gridState.requestScrollToItem(0)
            }
        }
    }
    val generation = remember { intArrayOf(0) }
    val scope = rememberCoroutineScope()
    val closing = remember { arrayOfNulls<Job>(1) }
    val callbacks = remember(actions, haptics, reduceMotion) {
        StackCallbacks(
            // The user opened a stack: its items become ordinary cards
            // that start where its layers were and slide out to their
            // places, and it never stacks again (unless the finger that
            // opened it puts it back).
            onExpand = expand@{ stack, stretch, cardBottom, centerX, held ->
                haptics.performHapticFeedback(TAP_HAPTIC)
                // Popped out again before the cards put back were one
                // stack again: they stay rows, and slide out again
                // from wherever they had got to.
                val current = reveal.scene
                if (current != null && current.collapsing && current.groupId == stack.groupId && closing[0]?.isActive == true) {
                    closing[0]?.cancel()
                    current.collapsing = false
                    current.held = held
                    return@expand
                }
                reveal.scene = RevealScene(
                    generation = ++generation[0],
                    groupId = stack.groupId,
                    frontKey = stack.key,
                    stretch = stretch,
                    cardBottom = cardBottom,
                    frontCenterX = centerX,
                    slots = revealSlots(stack),
                    members = stack.members.mapTo(HashSet()) { it.key },
                    startedAtMs = System.currentTimeMillis(),
                ).also { it.held = held }
                opened[stack.groupId] = true
                actions.onExpandGroup(stack.groupId)
            },
            // The finger that opened it came back up before it was
            // lifted: the cards go back in, each sliding back to where
            // its layer was, and then they are one stack again (the
            // cards below moving up into the room they took). A row
            // a lazy list has let go of runs no animation, so the
            // cards stay rows until they are back. Only for the stack
            // just opened.
            onCollapse = { groupId ->
                val scene = reveal.scene
                if (scene != null && scene.groupId == groupId && !scene.collapsing) {
                    haptics.performHapticFeedback(TAP_HAPTIC)
                    scene.collapsing = true
                    closing[0] = scope.launch {
                        delay(if (reduceMotion) COLLAPSE_FADE_MS else COLLAPSE_SLIDE_MS)
                        opened[groupId] = false
                        actions.onCollapseGroup(groupId)
                    }
                }
            },
            onLetGo = { groupId ->
                reveal.scene?.takeIf { it.groupId == groupId }?.held = false
            },
        )
    }
    // The front card of an opening stack is drawn above the cards
    // coming out from under it (and going back in).
    fun rowModifier(row: SyncedRow, scene: RevealScene?): Modifier =
        Modifier.zIndex(if (scene?.frontKey == row.key) 1f else 0f)

    AnimatedContent(
        targetState = layout,
        transitionSpec = { fadeIn(enterFade) togetherWith fadeOut(exitFade) },
        label = "syncedLayout",
    ) { current ->
        when (current) {
            SyncedLayout.List -> LazyColumn(
                state = listState,
                contentPadding = listPadding,
                verticalArrangement = Arrangement.spacedBy(CARD_GAP),
                modifier = Modifier.fillMaxSize(),
            ) {
                items(rows, key = { it.key }) { row ->
                    SyncedRowContent(
                        row = row,
                        deviceNames = deviceNames,
                        onOpen = onOpen,
                        actions = actions,
                        compact = false,
                        reveal = reveal,
                        reduceMotion = reduceMotion,
                        callbacks = callbacks,
                        modifier = rowModifier(row, revealScene).animateItem(
                            fadeInSpec = null,
                            placementSpec = placement,
                            fadeOutSpec = null,
                        ),
                    )
                }
            }

            SyncedLayout.Grid -> LazyVerticalStaggeredGrid(
                columns = StaggeredGridCells.Fixed(gridColumns),
                state = gridState,
                contentPadding = listPadding,
                verticalItemSpacing = CARD_GAP,
                horizontalArrangement = Arrangement.spacedBy(CARD_GAP),
                modifier = Modifier.fillMaxSize(),
            ) {
                items(rows, key = { it.key }) { row ->
                    SyncedRowContent(
                        row = row,
                        deviceNames = deviceNames,
                        onOpen = onOpen,
                        actions = actions,
                        compact = true,
                        reveal = reveal,
                        reduceMotion = reduceMotion,
                        callbacks = callbacks,
                        modifier = rowModifier(row, revealScene).animateItem(
                            fadeInSpec = null,
                            placementSpec = placement,
                            fadeOutSpec = null,
                        ),
                    )
                }
            }
        }
    }
}

/** What the list keeps clear at its foot for the paste pill (its height, its gap, some air), so the last card can scroll out from under it. */
internal val PASTE_DOCK_CLEARANCE: Dp = 96.dp

/** The paste pill's own height and the gap under it. */
private val PASTE_DOCK_HEIGHT: Dp = 64.dp

/** How long the slide of an opened stack's cards is remembered, whether or not they were all on screen. */
private const val REVEAL_KEEP_MS = 1_800L

/** How long it is remembered once the cards went back into the stack: until they are gone. */
private const val REVEAL_COLLAPSE_KEEP_MS = 700L

/** How long the cards of a stack put back take to slide back to their layers (springMotion(0.4, 0.9) is about there)... */
private const val COLLAPSE_SLIDE_MS = 380L

/** ...or to fade out, with reduced motion. */
private const val COLLAPSE_FADE_MS = 150L


/**
 * One row of the list or grid: a card, or a stack standing for a history
 * batch - both in the stack's wrapper, so a row stays the same composition
 * when its stack opens under the finger.
 */
@Composable
private fun SyncedRowContent(
    row: SyncedRow,
    deviceNames: Map<String, String?>,
    onOpen: (KeyedItem) -> Unit,
    actions: SyncedActions,
    compact: Boolean,
    reveal: StackReveal,
    reduceMotion: Boolean,
    callbacks: StackCallbacks,
    modifier: Modifier = Modifier,
) {
    val front = when (row) {
        is SyncedRow.Single -> row.keyed
        is SyncedRow.Stack -> row.front
    }
    StackedCard(
        front = front,
        stack = row as? SyncedRow.Stack,
        senderName = deviceNames[front.item.entry.deviceId],
        onOpen = onOpen,
        actions = actions,
        compact = compact,
        reduceMotion = reduceMotion,
        reveal = reveal,
        callbacks = callbacks,
        modifier = modifier,
    )
}

