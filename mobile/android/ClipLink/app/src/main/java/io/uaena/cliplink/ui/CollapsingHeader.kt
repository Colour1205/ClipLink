package io.uaena.cliplink.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Constraints
import kotlin.math.roundToInt

/**
 * How far a header that scrolls away with its list has gone: 0 shown whole,
 * down to minus its height when gone. Scrolling the list up takes the header
 * away first; it comes back once the list is scrolled back to its top.
 */
@Stable
class CollapsingHeaderState {
    var height by mutableIntStateOf(0)
        internal set
    var offset by mutableFloatStateOf(0f)
        private set

    /** Moves the header by [delta] px within its range; returns how much of it was used. */
    fun consume(delta: Float): Float {
        val before = offset
        offset = collapsedOffset(offset, delta, height)
        return offset - before
    }

    val connection = object : NestedScrollConnection {
        // Up: the header goes before the list moves.
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset =
            if (available.y < 0f) Offset(0f, consume(available.y)) else Offset.Zero

        // Down: only what the list could not use (it is at its top) brings the header back.
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
            if (available.y > 0f) Offset(0f, consume(available.y)) else Offset.Zero
    }
}

/** The header's offset after a scroll of [delta]: never above its full height, never below it. */
fun collapsedOffset(offset: Float, delta: Float, height: Int): Float =
    (offset + delta).coerceIn(-height.toFloat(), 0f)

@Composable
fun rememberCollapsingHeaderState() = remember { CollapsingHeaderState() }

/**
 * [header] over [content], the header sliding up out of sight as [content]'s
 * list scrolls up, so a short window gives the list the room. The list gets
 * the room the header gives up (it is laid out taller), not a gap.
 */
@Composable
fun CollapsingHeaderColumn(
    state: CollapsingHeaderState,
    header: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(modifier.nestedScroll(state.connection)) {
        Column(
            Modifier
                .clipToBounds()
                .layout { measurable, constraints ->
                    val placeable = measurable.measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
                    state.height = placeable.height
                    val shift = state.offset.roundToInt().coerceAtLeast(-placeable.height)
                    layout(placeable.width, placeable.height + shift) { placeable.place(0, shift) }
                },
        ) { header() }
        content()
    }
}
